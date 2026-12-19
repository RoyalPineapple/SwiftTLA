// The checks a `Model` passes before it exists: every ID points at a declaration of the type the
// reference claims, and every statement, start value, domain and claim has the type its place
// needs. These catch a mistake in the gate, never one of the author's.

extension Model {
    func checkAgreement() throws(Expr.Malformed) {
        for constant in constants {
            try check(constant.value, parameters: [])
        }
        for field in fields {
            try require(!field.type.hasNestedOptional, "\(field.name.swift): an optional of an optional is outside the subset")
            switch field.start {
            case .value(let value):
                try check(value, parameters: [])
                try require(value.type == field.type, "\(field.name.swift) is \(field.type) but starts as \(value.type)")
            case .anyOf(let choices):
                try check(choices, parameters: [])
                try require(
                    choices.type.element == field.type, "\(field.name.swift) is \(field.type) but starts as any of \(choices.type)")
            }
        }
        for action in actions {
            for (index, parameter) in action.parameters.enumerated() {
                switch parameter.domain {
                case .wholeType:
                    var finite = parameter.type == .bool
                    if case .enumeration = parameter.type { finite = true }
                    try require(finite, "\(parameter.name.swift): only bool and an enum have a whole-type domain")
                case .members(let members):
                    // A domain may read state and the parameters before it, not its own or later ones.
                    try check(members, parameters: Array(action.parameters.prefix(index)))
                    try require(
                        members.type.element == parameter.type,
                        "\(parameter.name.swift) is \(parameter.type) but ranges over \(members.type)")
                }
            }
            try check(action.body, parameters: action.parameters)
        }
        for claim in claims {
            try check(claim.condition, parameters: [])
            try require(claim.condition.type == .bool, "\(claim.name.swift) is \(claim.condition.type), not bool")
        }
    }

    private func check(_ body: [Stmt], parameters: [Parameter]) throws(Expr.Malformed) {
        for statement in body {
            switch statement {
            case .when(let condition, _):
                try check(condition, parameters: parameters)
                try require(condition.type == .bool, "#when takes bool, not \(condition.type)")
            case .assign(let id, let value, _):
                try check(value, parameters: parameters)
                try require(fields.indices.contains(id.index), "no field \(id.index)")
                let field = fields[id.index]
                try require(field.type == value.type, "\(field.name.swift) is \(field.type), assigned \(value.type)")
            case .local(let id, let value, _):
                try check(value, parameters: parameters)
                try require(locals.indices.contains(id.index), "no local \(id.index)")
                let local = locals[id.index]
                try require(local.type == value.type, "\(local.name.swift) is \(local.type), bound to \(value.type)")
            case .branch(let condition, let yes, let no, _):
                try check(condition, parameters: parameters)
                try require(condition.type == .bool, "if takes bool, not \(condition.type)")
                try check(yes, parameters: parameters)
                try check(no, parameters: parameters)
            }
        }
    }

    private func check(_ expression: Expr, parameters: [Parameter]) throws(Expr.Malformed) {
        try require(!expression.type.hasNestedOptional, "an optional of an optional is outside the subset")
        switch expression.kind {
        case .bool, .int, .string, .none, .enumCase, .allCases:
            break
        case .setLiteral(let elements), .arrayLiteral(let elements):
            for element in elements { try check(element, parameters: parameters) }
        case .field(let id):
            let declared = fields.indices.contains(id.index) ? fields[id.index].type : nil
            try require(declared == expression.type, "field \(id.index) is not \(expression.type)")
        case .constant(let id):
            let declared = constants.indices.contains(id.index) ? constants[id.index].type : nil
            try require(declared == expression.type, "constant \(id.index) is not \(expression.type)")
        case .parameter(let id):
            let declared = parameters.indices.contains(id.index) ? parameters[id.index].type : nil
            try require(declared == expression.type, "parameter \(id.index) is not \(expression.type) here")
        case .local(let id):
            let declared = locals.indices.contains(id.index) ? locals[id.index].type : nil
            try require(declared == expression.type, "local \(id.index) is not \(expression.type)")
        case .apply(_, let operands):
            for operand in operands { try check(operand, parameters: parameters) }
        case .conditional(let condition, let yes, let no):
            try check(condition, parameters: parameters)
            try check(yes, parameters: parameters)
            try check(no, parameters: parameters)
        case .quantified(_, let variable, let collection, let body):
            try check(collection, parameters: parameters)
            try check(body, parameters: parameters)
            let declared = locals.indices.contains(variable.index) ? locals[variable.index].type : nil
            try require(declared == collection.type.element, "bound variable \(variable.index) does not match \(collection.type)")
        }
    }

    private func require(_ holds: Bool, _ message: @autoclosure () -> String) throws(Expr.Malformed) {
        if !holds { throw Expr.Malformed(description: message()) }
    }
}
