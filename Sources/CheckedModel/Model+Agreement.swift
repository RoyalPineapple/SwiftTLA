// The checks a `Model` passes before it exists: every ID points at a declaration of the type the
// reference claims, and every statement, start value, domain and claim has the type its place
// needs. These catch a mistake in the gate, never one of the author's.

extension Model {
    func checkAgreement() throws(Expr.Malformed) {
        for setting in settings {
            if let domain = setting.domain {
                try check(domain, parameters: [])
                try require(domain.type == .set(setting.type), "Wrong domain for \(setting.name.swift)")
                try require(domain.readFields.isEmpty && domain.calledHelpers.isEmpty
                    && domain.queriedActions.isEmpty && domain.queriedMembers.isEmpty,
                    "The domain of \(setting.name.swift) depends on a state or helper")
            }
            if let value = setting.value {
                try check(value, parameters: [])
                try require(value.type == setting.type, "\(setting.name.swift) is \(setting.type), given \(value.type)")
            }
        }
        for constant in constants {
            try check(constant.value, parameters: [])
        }
        for field in fields {
            try require(!field.type.hasNestedOptional, "\(field.name.swift): an optional of an optional is outside the subset")
            if let value = field.preferred {
                try check(value, parameters: [])
                try require(value.type == field.type, "Preferred value for \(field.name.swift) has the wrong type")
            }
            switch field.start {
            case .value(let value):
                try check(value, parameters: [])
                try require(value.type == field.type, "\(field.name.swift) is \(field.type) but starts as \(value.type)")
            case .anyOf(let choices):
                if field.type.hasMixedRecordDomain {
                    guard case .enumeration(let family) = field.type, family.isUnion,
                        case .setLiteral(let members) = choices.kind else {
                        throw Expr.Malformed(description: "OneOf records with matching keys need literal initial alternatives")
                    }
                    for member in members {
                        guard case .enumCase(_, let payload) = member.kind else {
                            throw Expr.Malformed(description: "Write each initial OneOf alternative as a case")
                        }
                        for part in payload { try check(part, parameters: []) }
                    }
                } else {
                    try check(choices, parameters: [])
                }
                try require(
                    choices.type.element == field.type, "\(field.name.swift) is \(field.type) but starts as any of \(choices.type)")
            }
        }
        for (index, helper) in helpers.enumerated() {
            try check(helper.value, parameters: helper.parameters.map(\.type))
            let cycle = helper.hasUnboundedCycle(at: index) { helpers.indices.contains($0) ? helpers[$0] : nil }
            try require(!cycle, "\(helper.name.swift) calls itself")
        }
        try require(nextFairness != .weakEach && nextFairness != .strongEach, "Next has no parameters")
        for group in fairnessGroups {
            try require(group.actions.allSatisfy(actions.indices.contains), "unknown action in fairness group")
            switch group.target {
            case .families, .excluding:
                try require(!group.actions.isEmpty, "empty fairness group")
            case .each(let parameter):
                try require(!group.actions.isEmpty && group.actions.allSatisfy { actions[$0].parameters.first?.type == parameter.type },
                    "each grouped action must accept the same first argument")
                if case .members(let values) = parameter.domain { try check(values, parameters: []) }
            case .projected(let parameter, let on, let preserving):
                try require(group.actions.count <= 1 && (on != nil || preserving != nil), "missing fairness projection")
                let parameters = parameter.map { [$0.type] } ?? []
                if let on { try check(on, parameters: parameters) }
                if let preserving {
                    try require(group.actions.isEmpty && !group.strong, "only weak fairness of Next can preserve a value")
                    try check(preserving, parameters: parameters)
                }
            }
        }
        for view in helpers where view.isStateView {
            try require(view.parameters.isEmpty, "A state view takes no parameters")
        }
        let queries = Self.helperQueries(helpers)
        try require(initialOrder(reads: helperReads, queries: queries) != nil,
            "A starting value can read earlier values, but cannot form a cycle or ask whether an action is enabled")
        for action in actions + memberOffers {
            if let projection = action.fairnessProjection {
                try require(action.fairness != .none, "A projection needs a fairness promise")
                try check(projection, parameters: [])
            }
            for (index, parameter) in action.parameters.enumerated() {
                switch parameter.domain {
                case .wholeType:
                    var finite = parameter.type == .bool
                    if case .enumeration(let type) = parameter.type { finite = !type.tagged }
                    if case .identifier(let model) = parameter.type { finite = pools.contains { $0.model == model } }
                    try require(finite, "\(parameter.name.swift): only bool, an enum and an id with a pool have a whole-type domain")
                case .sentByHolder:
                    try require(![.weakEach, .strongEach].contains(action.fairness),
                        "\(parameter.name.swift): a promise for each value needs the values")
                case .members(let members):
                    // A domain may read state and the parameters before it, not its own or later ones.
                    try check(members, parameters: action.parameters.prefix(index).map(\.type))
                    try require(
                        members.type.element == parameter.type,
                        "\(parameter.name.swift) is \(parameter.type) but ranges over \(members.type)")
                }
            }
            try check(action.body, parameters: action.parameters.map(\.type))
            if let result = action.result { try check(result, parameters: action.parameters.map(\.type)) }
        }
        try require(acyclicQueries(queries), "a cycle in enabledness queries")
        func stored(_ field: FieldID, at path: [Int], copy: Parameter? = nil) throws(Expr.Malformed) -> ModelType {
            try require(fields.indices.contains(field.index), "no field \(field.index)")
            var type = fields[field.index].type
            var address = copy
            for position in path {
                if let id = address, case .dictionary(let key, let value) = type, key == id.type {
                    type = value
                    address = nil
                }
                guard case .record(let declared) = type, declared.fields.indices.contains(position) else {
                    throw Expr.Malformed(description: "no property at \(path)")
                }
                type = declared.fields[position].type
            }
            try require(address == nil, "The process position needs a member dictionary")
            return type
        }
        for process in processes {
            let position = ModelType.enumeration(process.positions)
            let held = try stored(process.position, at: process.path, copy: process.copy)
            if let family = process.family {
                try require(held == .dictionary(family.type, position), "\(process.name.swift): a family keeps a position per member")
            } else {
                try require(held == position, "\(process.name.swift): the position field is \(held)")
            }
            try require(process.positions.cases.count == process.steps.count + 1, "\(process.name.swift): one case per step, and one for the end")
            try require(process.steps.allSatisfy(actions.indices.contains), "\(process.name.swift) names a step that is not an action")
            if let copy = process.copy {
                guard copy.domain == .wholeType, case .identifier(let model) = copy.type,
                    pools.contains(where: { $0.model == model })
                else { throw Expr.Malformed(description: "\(process.name.swift) needs a whole pool of member ids") }
                let parameters = [copy] + (process.family.map { [$0] } ?? [])
                for step in process.steps {
                    let actual = actions[step].parameters
                    try require(actual.map(\.type) == parameters.map(\.type) && actual.map(\.domain) == parameters.map(\.domain),
                        "\(process.name.swift) needs its member id before any family argument")
                }
            }
            try check(process.finished, parameters: [])
            try require(process.finished.type == .bool, "\(process.name.swift): finished is \(process.finished.type)")
        }
        for take in takes {
            var type: ModelType
            if let address = take.address {
                guard address.domain == .wholeType, case .identifier(let model) = address.type,
                    pools.contains(where: { $0.model == model })
                else {
                    throw Expr.Malformed(description: "\(take.name.swift) needs a queue keyed by \(address.type)")
                }
                // The copies are keyed where the path meets their dictionary: after it for a copy's own queue, inside
                // it for a queue in the copy's record.
                try require(fields.indices.contains(take.field.index), "no field \(take.field.index)")
                type = fields[take.field.index].type
                var keyed = false
                for position in take.path {
                    if !keyed, case .dictionary(let key, let value) = type, key == address.type {
                        type = value
                        keyed = true
                    }
                    guard case .record(let declared) = type, declared.fields.indices.contains(position) else {
                        throw Expr.Malformed(description: "no property at \(take.path)")
                    }
                    type = declared.fields[position].type
                }
                if !keyed {
                    guard case .dictionary(let key, let value) = type, key == address.type else {
                        throw Expr.Malformed(description: "\(take.name.swift) needs a queue keyed by \(address.type)")
                    }
                    type = value
                }
            } else {
                type = try stored(take.field, at: take.path)
            }
            guard case .array = type else {
                throw Expr.Malformed(description: "\(take.name.swift) takes from a \(type), which is no queue")
            }
            try check(take.body, parameters: take.address.map { [$0.type] } ?? [])
        }
        for symmetry in symmetries {
            try require((1...2).contains(symmetry.domains.count), "A symmetry has one or two domains")
            for domain in symmetry.domains {
                try check(domain, parameters: [])
                try require(Symmetry.accepts(domain, sole: symmetry.domains.count == 1),
                    "A symmetry requires fixed sets of primitive or model values or one complete enum domain")
            }
        }
        for refinement in refinements {
            let target = refinement.target
            try require(refinement.settings.count == target.settings.count, "\(refinement.name.swift) gives every setting of \(target.name.swift)")
            try require(refinement.fields.count == target.fields.count, "\(refinement.name.swift) gives every field of \(target.name.swift)")
            for (value, setting) in zip(refinement.settings, target.settings) {
                try check(value, parameters: [])
                try require(value.type.canProject(to: setting.type), "\(refinement.name.swift) gives \(setting.name.swift) a \(value.type)")
            }
            for (value, field) in zip(refinement.fields, target.fields) {
                try check(value, parameters: [])
                try require(value.type.canProject(to: field.type), "\(refinement.name.swift) gives \(field.name.swift) a \(value.type)")
            }
        }
        for temporal in temporals {
            for (index, parameter) in temporal.parameters.enumerated() {
                if case .members(let members) = parameter.domain {
                    try check(members, parameters: temporal.parameters.prefix(index).map(\.type))
                    try require(members.type.element == parameter.type, "\(parameter.name.swift) does not range over \(members.type)")
                }
            }
            func checkSteps(_ shape: Temporal.Shape) throws(Expr.Malformed) {
                switch shape {
                case .all(let children):
                    for child in children { try checkSteps(child) }
                case .conditional(_, let yes, let no):
                    try checkSteps(yes)
                    try checkSteps(no)
                case .alwaysStep(let selected, let before, let after, _):
                    try check(selected, parameters: temporal.parameters.map(\.type))
                    try require(before != after, "a step has two distinct bindings")
                    for id in [before, after] {
                        try require(locals.indices.contains(id.index), "no local \(id.index)")
                        try require(locals[id.index].type == selected.type, "a step binds two values of type \(selected.type)")
                    }
                default: break
                }
            }
            try checkSteps(temporal.shape)
            for condition in temporal.shape.conditions {
                try check(condition, parameters: temporal.parameters.map(\.type))
                try require(condition.type == .bool, "\(temporal.name.swift) holds \(condition.type), not bool")
            }
        }
        for claim in claims {
            try check(claim.condition, parameters: claim.role.readsMove ? fields.map(\.type) : [])
            try require(claim.condition.type == .bool, "\(claim.name.swift) is \(claim.condition.type), not bool")
        }
    }

    /// A statement reads only the locals bound before it on its own path: a `let` inside an arm of an `if` is gone
    /// after the `if`.
    private func check(_ body: [Stmt], parameters: [ModelType], bound: Set<Int> = []) throws(Expr.Malformed) {
        var bound = bound
        for statement in body {
            switch statement {
            case .when(let condition, _):
                try check(condition, parameters: parameters, bound: bound)
                try require(condition.type == .bool, "#when takes bool, not \(condition.type)")
            case .assertion(let condition, _):
                try check(condition, parameters: parameters, bound: bound)
                try require(condition.type == .bool, "assert takes bool, not \(condition.type)")
            case .assign(let id, let value, _):
                try check(value, parameters: parameters, bound: bound)
                try require(fields.indices.contains(id.index), "no field \(id.index)")
                let field = fields[id.index]
                try require(field.type == value.type, "\(field.name.swift) is \(field.type), assigned \(value.type)")
            case .send(let requirement, let message, _):
                try require(!requirement.isEmpty, "A linked send needs a requirement name")
                try check(message, parameters: parameters, bound: bound)
                guard case .enumeration(let inputs) = message.type, inputs.name.hasSuffix(".Input"), inputs.tagged,
                      inputs.tagField == nil, !inputs.isUnion, !inputs.cases.isEmpty else {
                    throw Expr.Malformed(description: "A linked send needs a checked input message")
                }
            case .pick(let id, let values, _):
                try check(values, parameters: parameters, bound: bound)
                try require(locals.indices.contains(id.index), "no local \(id.index)")
                try require(values.type.element == locals[id.index].type, "#oneOf needs a collection of the local's type")
                bound.insert(id.index)
            case .request(let id?, let values?, _):
                try check(values, parameters: parameters, bound: bound)
                try require(locals.indices.contains(id.index), "no local \(id.index)")
                try require(values.type.element == locals[id.index].type, "a request's replies have the local's type")
                bound.insert(id.index)
            case .request(nil, nil, _):
                break
            case .request:
                throw Expr.Malformed(description: "A request keeps its reply exactly when it has replies")
            case .local(let id, let value, _):
                try check(value, parameters: parameters, bound: bound)
                try require(locals.indices.contains(id.index), "no local \(id.index)")
                let local = locals[id.index]
                try require(local.type == value.type, "\(local.name.swift) is \(local.type), bound to \(value.type)")
                bound.insert(id.index)
            case .branch(let condition, let yes, let no, _):
                try check(condition, parameters: parameters, bound: bound)
                try require(condition.type == .bool, "if takes bool, not \(condition.type)")
                try check(yes, parameters: parameters, bound: bound)
                try check(no, parameters: parameters, bound: bound)
            case .untranslated(let rest):
                for read in rest.reads { try check(read, parameters: parameters, bound: bound) }
                for field in rest.writes { try require(fields.indices.contains(field), "no field \(field)") }
                try require(statement == body.last, "untranslated Swift ends its action")
            }
        }
    }

    /// `bound` holds the locals in scope where a statement reads `expression`; nil where no statement reads it.
    private func check(_ expression: Expr, parameters: [ModelType], bound: Set<Int>? = nil) throws(Expr.Malformed) {
        try require(!expression.type.hasNestedOptional, "an optional of an optional is outside the subset")
        try require(!expression.type.hasMixedRecordDomain, "OneOf records with matching keys are supported only in literal initial alternatives")
        switch expression.kind {
        case .bool, .int, .string, .keyValue, .none, .allCases:
            break
        case .mapped(let variable, let keys, let value), .dictionaryFrom(let variable, let keys, let value):
            try check(keys, parameters: parameters, bound: bound)
            try check(value, parameters: parameters, bound: bound.map { $0.union([variable.index]) })
            let declared = locals.indices.contains(variable.index) ? locals[variable.index].type : nil
            try require(declared == keys.type.element, "bound variable \(variable.index) does not match \(keys.type)")
        case .enumCase(_, let elements), .setLiteral(let elements), .arrayLiteral(let elements),
             .record(let elements), .dictionaryLiteral(let elements):
            for element in elements { try check(element, parameters: parameters, bound: bound) }
        case .isCase(let base, _), .caseField(let base, _, _), .recordField(let base, _):
            try check(base, parameters: parameters, bound: bound)
        case .recordWith(let base, _, let value):
            try check(base, parameters: parameters, bound: bound)
            try check(value, parameters: parameters, bound: bound)
        case .field(let id):
            let declared = fields.indices.contains(id.index) ? fields[id.index].type : nil
            try require(declared == expression.type, "field \(id.index) is not \(expression.type)")
        case .constant(let id):
            let declared = constants.indices.contains(id.index) ? constants[id.index].type : nil
            try require(declared == expression.type, "constant \(id.index) is not \(expression.type)")
        case .setting(let id):
            let declared = settings.indices.contains(id.index) ? settings[id.index].type : nil
            try require(declared == expression.type, "setting \(id.index) is not \(expression.type)")
        case .parameter(let id):
            let declared = parameters.indices.contains(id.index) ? parameters[id.index] : nil
            try require(declared == expression.type, "parameter \(id.index) is not \(expression.type) here")
        case .local(let id):
            let declared = locals.indices.contains(id.index) ? locals[id.index].type : nil
            try require(declared == expression.type, "local \(id.index) is not \(expression.type)")
            try require(bound?.contains(id.index) ?? true, "local \(id.index) is read outside its scope")
        case .enabled(let id, let arguments):
            for argument in arguments { try check(argument, parameters: parameters, bound: bound) }
            try require(expression.type == .bool, "enabledness must be Boolean")
            try require(actions.indices.contains(id.index), "no action \(id.index)")
            let action = actions[id.index]
            try require(action.parameters.map(\.type) == arguments.map(\.type), "\(action.name.swift) does not take these arguments")
        case .memberEnabled(let id, let arguments):
            for argument in arguments { try check(argument, parameters: parameters, bound: bound) }
            try require(expression.type == .bool, "member enabledness must be Boolean")
            try require(memberOffers.indices.contains(id.index), "no member offer \(id.index)")
            let offer = memberOffers[id.index]
            try require(offer.parameters.map(\.type) == arguments.map(\.type), "\(offer.name.swift) does not take these arguments")
        case .call(let id, let arguments):
            for argument in arguments { try check(argument, parameters: parameters, bound: bound) }
            try require(helpers.indices.contains(id.index), "no helper \(id.index)")
            let helper = helpers[id.index]
            try require(helper.parameters.map(\.type) == arguments.map(\.type), "\(helper.name.swift) does not take these arguments")
            try require(helper.value.type == expression.type, "\(helper.name.swift) is not \(expression.type)")
        case .apply(_, let operands):
            for operand in operands { try check(operand, parameters: parameters, bound: bound) }
        case .conditional(let condition, let yes, let no):
            try check(condition, parameters: parameters, bound: bound)
            try check(yes, parameters: parameters, bound: bound)
            try check(no, parameters: parameters, bound: bound)
        case .binding(let variable, let value, let body):
            try check(value, parameters: parameters, bound: bound)
            try check(body, parameters: parameters, bound: bound.map { $0.union([variable.index]) })
            let declared = locals.indices.contains(variable.index) ? locals[variable.index].type : nil
            try require(declared == value.type, "local \(variable.index) is not \(value.type)")
        case .quantified(_, let variable, let collection, let body):
            try check(collection, parameters: parameters, bound: bound)
            try check(body, parameters: parameters, bound: bound.map { $0.union([variable.index]) })
            let declared = locals.indices.contains(variable.index) ? locals[variable.index].type : nil
            try require(declared == collection.type.element, "bound variable \(variable.index) does not match \(collection.type)")
        }
    }

    private func require(_ holds: Bool, _ message: @autoclosure () -> String) throws(Expr.Malformed) {
        if !holds { throw Expr.Malformed(description: message()) }
    }
}

extension Expr {
    /// The parts this expression is built from, one level down.
    public var children: [Expr] {
        switch kind {
        case .bool, .int, .string, .keyValue, .none, .allCases, .field, .constant, .setting, .parameter, .local: []
        case .enumCase(_, let parts), .setLiteral(let parts), .arrayLiteral(let parts),
             .apply(_, let parts), .call(_, let parts), .enabled(_, let parts), .memberEnabled(_, let parts), .record(let parts): parts
        case .dictionaryLiteral(let parts): parts
        case .dictionaryFrom(_, let keys, let value), .mapped(_, let keys, let value): [keys, value]
        case .binding(_, let value, let body): [value, body]
        case .isCase(let base, _), .caseField(let base, _, _), .recordField(let base, _): [base]
        case .recordWith(let base, _, let value): [base, value]
        case .conditional(let condition, let yes, let no): [condition, yes, no]
        case .quantified(_, _, let collection, let body): [collection, body]
        }
    }

    /// The helpers this expression calls itself, by position.
    public var calledHelpers: Set<Int> {
        var result = Set(children.flatMap(\.calledHelpers))
        if case .call(let id, _) = kind { result.insert(id.index) }
        return result
    }

    /// Whether the value needs nothing from its model: no state, constant, setting, parameter or helper. Such a
    /// value means the same in any model that copies it.
    package var standsAlone: Bool {
        switch kind {
        case .field, .constant, .setting, .parameter, .call, .enabled, .memberEnabled: false
        default: children.allSatisfy(\.standsAlone)
        }
    }

    /// The fields this expression reads itself, by position, not counting what a helper it calls reads.
    public var readFields: Set<Int> {
        var result = Set(children.flatMap(\.readFields))
        if case .field(let id) = kind { result.insert(id.index) }
        return result
    }
}

extension Model.Symmetry {
    /// Permutations over primitive settings are ordinary operators. Only permutations
    /// of model values may be selected to reduce the state graph.
    package static func accepts(_ domain: Expr, sole: Bool) -> Bool {
        switch (domain.kind, domain.type) {
        case (.setting, .set(.int)), (.setting, .set(.string)), (.setting, .set(.bool)):
            return true
        case (.setting, .set(.enumeration(let family))):
            return family.cases.contains(where: \.isModelValue)
        case (.apply(.arrayElements, let parts), .set(.enumeration(let family))) where sole:
            guard parts.count == 1, case .allCases = parts[0].kind else { return false }
            return !family.tagged
        default:
            return false
        }
    }
}
