import SwiftTLACheckedModel

/// A model as a TLA+ module and the configuration that tells TLC what to check.
public struct ExportedModule: Sendable, Equatable {
    public let tla: String
    public let configuration: String
    /// The Swift name behind each TLA+ variable and action, as JSON: what a tool comparing
    /// TLC's states with the Swift checker's reads, so that names are decided here only.
    public let names: String
}

extension Model {
    /// Writes the model as TLA+. Every model the gate accepts can be written; a thrown
    /// `ExportDefect` is a defect in this package.
    public func exported() throws(ExportDefect) -> ExportedModule {
        let names = try Names(self)
        let translate = Translator(self, names)
        let sequencer = Sequencer(translate: translate)
        var declarations: [TLADeclaration] = []

        if !settings.isEmpty || !pools.isEmpty { declarations.append(.constants(names.settings + names.pools)) }
        if !fields.isEmpty { declarations.append(.variables(names.fields)) }
        let preludeAt = declarations.count
        var invariants: [TLAName] = []
        // What must hold of the settings for the constants and starting values to exist at all.
        var assumed: [TLA] = []
        for (index, constant) in constants.enumerated() {
            declarations.append(.define(names.constants[index], as: try translate.fixed(constant.value, &assumed)))
        }
        if fields.count > 1 {
            declarations.append(.define(names.variables, as: .tuple(names.fields.map { .name($0) })))
        }
        // A definition comes before its uses, so a helper is written after the helpers it calls.
        var written: Set<Int> = []
        func write(_ index: Int) throws(ExportDefect) {
            guard written.insert(index).inserted else { return }
            let helper = helpers[index]
            for called in helper.value.calledHelpers.sorted() { try write(called) }
            let parameters = names.helperParameters[index]
            let value = try translate.expression(helper.value, .init(parameters: parameters.map { .name($0) }))
            declarations.append(.define(names.helpers[index], parameters: parameters, as: value.tla))
            if let defined = value.defined {
                declarations.append(.define(names.helpersDefined[index], parameters: parameters, as: defined))
            }
            translate.helperTraps[index] = value.defined != nil
        }
        for index in helpers.indices { try write(index) }
        // With one variable, `vars` would only rename it.
        let variables = fields.count == 1 ? names.fields[0] : names.variables

        var starts: [TLA] = []
        for (index, field) in fields.enumerated() {
            switch field.start {
            case .value(let value):
                starts.append(.infix(.equal, .name(names.fields[index]), try translate.fixed(value, &assumed)))
            case .anyOf(let choices):
                let members = try translate.members(choices, .init())
                if let defined = members.defined { assumed.append(defined) }
                starts.append(.infix(.isIn, .name(names.fields[index]), members.tla))
            }
        }
        for condition in assumed { declarations.append(.assume(condition)) }
        declarations.append(.define(names.initial, as: .conjunction(starts)))

        var steps: [TLA] = []
        var fairness: [TLA] = []
        for (index, action) in actions.enumerated() {
            let parameters = names.parameters[index]
            let scope = Translator.Scope(parameters: parameters.map { .name($0) })
            let body = try sequencer.step(action.body, scope)
            declarations.append(.define(names.actions[index], parameters: parameters, as: formula(body.transition, names)))

            // Whoever calls the action picks each parameter; the checker tries every choice.
            // The step must run without a trap for every choice too.
            let call = TLA.call(names.actions[index], parameters.map { .name($0) })
            var step = call
            var domains: [TLA] = []
            var defined = body.defined
            for (position, parameter) in action.parameters.enumerated().reversed() {
                let domain: Translator.Translated
                switch parameter.domain {
                case .wholeType: domain = .init(tla: translate.values(of: parameter.type), defined: nil)
                case .members(let members):
                    domain = try translate.members(members, .init(parameters: parameters.prefix(position).map { .name($0) }))
                }
                domains.insert(domain.tla, at: 0)
                step = .quantified(.exists, parameters[position], in: domain.tla, step)
                defined = Defined.all([domain.defined, Defined.forEach(parameters[position], in: domain.tla, defined)])
            }
            if let defined {
                declarations.append(.define(names.actionsDefined[index], as: defined))
                invariants.append(names.actionsDefined[index])
            }
            steps.append(step)
            switch action.fairness {
            case .none: break
            case .weak: fairness.append(.fairness(.weak, variables, step))
            case .strong: fairness.append(.fairness(.strong, variables, step))
            case .weakEach, .strongEach:
                var each = TLA.fairness(action.fairness == .weakEach ? .weak : .strong, variables, call)
                for position in parameters.indices.reversed() { each = .quantified(.forAll, parameters[position], in: domains[position], each) }
                fairness.append(each)
            }
        }
        declarations.append(.define(names.next, as: .disjunction(steps)))

        let behaviour = [.name(names.initial), .prefix(.always, .stepOrStutter(.name(names.next), variables))] + fairness
        declarations.append(.define(names.specification, as: behaviour.dropFirst().reduce(behaviour[0]) { .infix(.and, $0, $1) }))

        var constraints: [TLAName] = []
        for (index, claim) in claims.enumerated() {
            let condition = try translate.expression(claim.condition, .init())
            if let defined = condition.defined {
                declarations.append(.define(names.claimsDefined[index], as: defined))
                // An assumption reads no state, so whether it can crash is asked once too.
                if claim.role == .assumption {
                    declarations.append(.assume(.name(names.claimsDefined[index])))
                } else {
                    invariants.append(names.claimsDefined[index])
                }
            }
            declarations.append(.define(names.claims[index], as: condition.tla))
            switch claim.role {
            case .assumption: declarations.append(.assume(.name(names.claims[index])))
            case .invariant: invariants.append(names.claims[index])
            case .constraint: constraints.append(names.claims[index])
            }
        }
        // A message its receiver cannot take would wait for good and hold back every message
        // behind it. The room check is left out of each take: a full queue waits, it does not refuse.
        var takers: [TLA] = []
        for (index, take) in takes.enumerated() {
            var queue = TLA.name(names.fields[take.field.index])
            var type = fields[take.field.index].type
            for position in take.path {
                guard case .record(let declared) = type else { throw ExportDefect("a take's path leaves the records") }
                queue = .field(queue, TLAName(declared.fields[position].name)!)
                type = declared.fields[position].type
            }
            // The same id must select both the queue and the receiver that can take its front.
            let domain: TLA? = take.address == nil ? nil : .prefix(.domain, queue)
            let parameters = domain == nil ? [] : [names.position]
            let arguments = parameters.map { TLA.name($0) }
            let body = try sequencer.step(take.body, .init(parameters: arguments))
            declarations.append(.define(names.takes[index], parameters: parameters, as: formula(body.transition, names)))
            if domain != nil { queue = .apply(queue, arguments) }
            let enabled = TLA.prefix(.enabled, .call(names.takes[index], arguments))
            let accepts = TLA.infix(.or, .infix(.equal, queue, .tuple([])), enabled)
            takers.append(domain.map { .quantified(.forAll, names.position, in: $0, accepts) } ?? accepts)
        }
        if !takers.isEmpty {
            declarations.append(.define(names.unaccepted, as: .conjunction(takers)))
            invariants.append(names.unaccepted)
        }
        for (index, temporal) in temporals.enumerated() {
            let parameters = names.temporalParameters[index]
            let scope = Translator.Scope(parameters: parameters.map { .name($0) })
            var parts: [Translator.Translated] = []
            for condition in temporal.shape.conditions { parts.append(try translate.expression(condition, scope)) }
            var formula: TLA =
                switch temporal.shape {
                case .always: .prefix(.always, parts[0].tla)
                case .eventually: .prefix(.eventually, parts[0].tla)
                case .alwaysEventually: .prefix(.always, .prefix(.eventually, parts[0].tla))
                case .eventuallyAlways: .prefix(.eventually, .prefix(.always, parts[0].tla))
                case .leadsTo: .infix(.leadsTo, parts[0].tla, parts[1].tla)
                }
            // Each condition is evaluated in every state, so it must run without a trap in every state.
            var defined = Defined.all(parts.map(\.defined))
            for (position, parameter) in temporal.parameters.enumerated().reversed() {
                let domain: Translator.Translated
                switch parameter.domain {
                case .wholeType: domain = .init(tla: translate.values(of: parameter.type), defined: nil)
                case .members(let members):
                    domain = try translate.members(members, .init(parameters: parameters.prefix(position).map { .name($0) }))
                }
                guard domain.defined == nil else { throw ExportDefect("a temporal claim's values that can trap are not written yet") }
                formula = .quantified(.forAll, parameters[position], in: domain.tla, formula)
                defined = Defined.forEach(parameters[position], in: domain.tla, defined)
            }
            if let defined {
                declarations.append(.define(names.temporalsDefined[index], as: defined))
                invariants.append(names.temporalsDefined[index])
            }
            declarations.append(.define(names.temporals[index], as: formula))
        }
        let typed = fields.enumerated().map { index, field in
            translate.belongs(.name(names.fields[index]), to: field.type)
        }
        declarations.append(.define(names.typeInvariant, as: .conjunction(typed)))

        declarations.insert(contentsOf: Prelude.closure(of: translate.prelude).map { $0.declaration(fresh: names.fresh) }, at: preludeAt)
        if translate.usesNone { declarations.insert(.constants([Prelude.none]), at: 0) }
        let extending = translate.modules.sorted().map { TLAName($0.rawValue)! }
        let module = TLAModule(name: names.module, extending: extending, declarations)
        var configuration = ["SPECIFICATION \(names.specification.text)"]
        if translate.usesNone { configuration.append("CONSTANT \(Prelude.none.text) = \(Prelude.none.text)") }
        // A setting with a value is fixed for this run of TLC. One without is left to whoever
        // runs TLC, and the configuration says so.
        for (index, setting) in settings.enumerated() {
            guard let value = setting.value else {
                configuration.append("\\* CONSTANT \(names.settings[index].text) = (give a value)")
                continue
            }
            guard value.isConfigurationValue else {
                throw ExportDefect("the value of `\(setting.name.swift)` cannot be written in a configuration file yet")
            }
            var traps: [TLA] = []
            let written = try translate.fixed(value, &traps)
            guard traps.isEmpty else { throw ExportDefect("the value given for `\(setting.name.swift)` can trap") }
            configuration.append("CONSTANT \(names.settings[index].text) = \(written.text)")
        }
        // A pool of ids is a set of model values, `{Light1, Light2}`: ids are equal or not, and nothing else.
        for (index, pool) in pools.enumerated() {
            guard pool.size != nil else {
                configuration.append("\\* CONSTANT \(names.pools[index].text) = (give a set of model values)")
                continue
            }
            configuration.append("CONSTANT \(names.pools[index].text) = {\(pool.ids.joined(separator: ", "))}")
        }
        configuration += (invariants + [names.typeInvariant]).map { "INVARIANT \($0.text)" }
        configuration += names.temporals.map { "PROPERTY \($0.text)" }
        configuration += constraints.map { "CONSTRAINT \($0.text)" }
        // An action that is not possible is a caller waiting, not a stuck machine.
        configuration.append("CHECK_DEADLOCK FALSE")
        func table(_ pairs: [(TLAName, Name)]) -> String {
            pairs.sorted { $0.0.text < $1.0.text }.map { "    \(quoted($0.0.text)): \(quoted($0.1.swift))" }.joined(separator: ",\n")
        }
        func quoted(_ text: String) -> String {
            "\"" + text.flatMap { $0 == "\"" || $0 == "\\" ? ["\\", $0] : [$0] } + "\""
        }
        let listing = """
            {
              "module": \(quoted(names.module.text)),
              "variables": {
            \(table(Array(zip(names.fields, fields.map(\.name)))))
              },
              "actions": {
            \(table(Array(zip(names.actions, actions.map(\.name)))))
              }
            }

            """
        return ExportedModule(tla: module.text, configuration: configuration.joined(separator: "\n") + "\n", names: listing)
    }

    /// One formula for a step: its guards, the new value of each assigned field, and the rest
    /// unchanged.
    ///
    /// The outermost list is bulleted, one conjunct per line. The arms of an `IF` are written on
    /// one line with `/\\`: a bulleted list inside another is placed by column, and laying that
    /// out is the formatter's job, which this path does not use yet.
    private func formula(_ transition: Transition, _ names: Names, bulleted: Bool = true) -> TLA {
        var conjuncts: [TLA] = []
        var current = transition
        while case .guarded(let condition, let rest) = current {
            conjuncts.append(condition)
            current = rest
        }
        switch current {
        case .guarded:
            break
        case .bind(let name, let value, let rest):
            conjuncts.append(.letIn(name, value, formula(rest, names, bulleted: false)))
        case .branch(let condition, let yes, let no):
            conjuncts.append(.ifThenElse(condition, formula(yes, names, bulleted: false), formula(no, names, bulleted: false)))
        case .update(let assigned):
            for index in fields.indices {
                if let value = assigned[index] { conjuncts.append(.infix(.equal, .prime(.name(names.fields[index])), value)) }
            }
            let untouched = fields.indices.filter { assigned[$0] == nil }.map { TLA.name(names.fields[$0]) }
            if !untouched.isEmpty {
                conjuncts.append(.prefix(.unchanged, untouched.count == 1 ? untouched[0] : .tuple(untouched)))
            }
        }
        if bulleted { return .conjunction(conjuncts) }
        guard let first = conjuncts.first else { return .bool(true) }
        return conjuncts.dropFirst().reduce(first) { .infix(.and, $0, $1) }
    }
}

extension Expr {
    /// What a TLC configuration file can hold: numbers, strings, booleans and sets of them.
    var isConfigurationValue: Bool {
        switch kind {
        case .bool, .int, .string: true
        case .enumCase:
            if case .enumeration(let declared) = type { !declared.tagged } else { false }
        case .setLiteral(let elements): elements.allSatisfy(\.isConfigurationValue)
        case .apply(.intNegate, let operands): operands[0].isConfigurationValue
        default: false
        }
    }
}
