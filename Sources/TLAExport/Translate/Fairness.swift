import SwiftTLACheckedModel

extension Translator {
    struct Promise {
        let kind: TLA.FairnessKind
        let frame: TLA
        var step: TLA
        let bindings: [(TLAName, TLA)]
        /// `Translator.moves` for a promise over every variable: clearing the requests is no fair step.
        var moves: TLA?

        var formula: TLA {
            var rule = TLA.fairness(kind, frame: frame, moves.map { .infix(.and, step, $0) } ?? step)
            for (name, domain) in bindings.reversed() { rule = .quantified(.forAll, name, in: domain, rule) }
            return rule
        }
    }

    /// A process owes one turn at any eligible step. Keep the same copy and
    /// family member across all alternatives, even if a binder was renamed.
    private func obligations(_ promises: [Promise?], excluding excluded: Set<Int>) throws(ExportDefect) -> [TLA] {
        var active = promises
        for index in excluded { active[index] = nil }
        for process in model.processes {
            let retained = process.steps.filter { active[$0] != nil && !model.actions[$0].isServiceReply }
            guard let first = retained.first, var group = active[first] else { continue }
            let arguments = group.bindings.map { TLA.name($0.0) }
            for index in retained.dropFirst() {
                guard active[index]?.kind == group.kind, names.parameters[index].count == arguments.count else {
                    throw ExportDefect("Steps of \(process.name.swift) disagree on process fairness")
                }
                group.step = .infix(.or, group.step, .call(names.actions[index], arguments))
                active[index] = nil
            }
            active[first] = group
        }
        return active.compactMap { $0?.formula }
    }

    /// `step` taken only where it moves (`moves`), for a promise over every variable.
    func moving(_ step: TLA) -> TLA {
        moves(always: false).map { .infix(.and, step, $0) } ?? step
    }

    /// Profiles change only the fairness obligations. All profiles use the same Init and Next.
    func specifications(
        variables: TLAName, state: TLAName, steps: [TLA], promises: [Promise?],
        into declarations: inout [TLADeclaration], checks: inout ExportedConfiguration
    ) throws(ExportDefect) {
        var common: [TLA] = []
        if model.nextFairness != .none {
            common.append(.fairness(model.nextFairness == .strong ? .strong : .weak, variables, moving(.name(names.next))))
        }
        var profiles: [(TLAName, Set<Int>)] = []
        var each: [(Model.FairnessGroup, TLAName, Model.Parameter)] = []
        for (index, group) in model.fairnessGroups.enumerated() {
            let name = names.groups[index]
            switch group.target {
            case .families:
                declarations.append(.define(name, as: .disjunction(group.actions.map { steps[$0] })))
                common.append(.fairness(group.strong ? .strong : .weak, variables, moving(.name(name))))
            case .each(let parameter):
                each.append((group, name, parameter))
            case .projected(let parameter, let on, let preserving):
                let binder = parameter.map { _ in fresh("participant") }
                let scope = Scope(parameters: binder.map { [.name($0)] } ?? [])
                var frame = TLA.name(variables)
                var action = group.actions.first.map { steps[$0] } ?? .name(names.next)
                var conditions: [TLA?] = []
                if let on {
                    let projection = try expression(on, scope)
                    frame = projection.tla
                    conditions.append(projection.defined)
                }
                if on == nil { action = moving(action) }
                if let preserving {
                    let value = try expression(preserving, scope)
                    action = .infix(.and, action, .prefix(.unchanged, value.tla))
                    conditions.append(value.defined)
                }
                var rule = TLA.fairness(group.strong ? .strong : .weak, frame: frame, action)
                var safe = Defined.all(conditions)
                if let binder, let parameter {
                    let domain = try population(parameter, [])
                    rule = .quantified(.forAll, binder, in: domain.tla, rule)
                    safe = Defined.all([domain.defined, Defined.forEach(binder, in: domain.tla, safe)])
                }
                if let safe {
                    let check = fresh("FairnessDefined")
                    declarations.append(.define(check, as: safe))
                    checks.invariants.append(check)
                }
                declarations.append(.define(name, as: rule))
                common.append(.name(name))
            case .excluding:
                profiles.append((name, Set(group.actions)))
                checks.profiles.append(name)
            }
        }

        for (specification, excluded) in [(names.specification, Set<Int>())] + profiles {
            var fairness = try obligations(promises, excluding: excluded) + common
            for (group, name, parameter) in each {
                let retained = group.actions.filter { !excluded.contains($0) }
                guard !retained.isEmpty else { continue }
                let operatorName = excluded.isEmpty ? name : fresh("ProfileGroup")
                let binder = fresh("participant")
                var alternatives: [TLA] = []
                for action in retained { alternatives.append(try step(action, for: binder)) }
                declarations.append(.define(operatorName, parameters: [binder], as: .disjunction(alternatives)))
                let promise = TLA.fairness(group.strong ? .strong : .weak, variables, moving(.call(operatorName, [.name(binder)])))
                fairness.append(.quantified(.forAll, binder, in: try population(parameter, []).tla, promise))
            }
            let start = TLA.infix(.and, .name(names.initial), .prefix(.always, .stepOrStutter(.name(names.next), state)))
            declarations.append(.define(specification, as: fairness.reduce(start) { .infix(.and, $0, $1) }))
        }
    }

    /// The participant is fixed by the outer universal quantifier. Additional arguments
    /// are existentially chosen within the action and may depend on the participant.
    private func step(_ index: Int, for participant: TLAName) throws(ExportDefect) -> TLA {
        var arguments = names.parameters[index].map(TLA.name)
        arguments[0] = .name(participant)
        var step = TLA.call(names.actions[index], arguments)
        for position in arguments.indices.dropFirst().reversed() {
            let domain = try population(model.actions[index].parameters[position], Array(arguments.prefix(position)))
            step = .quantified(.exists, names.parameters[index][position], in: domain.tla, step)
        }
        return step
    }

    private func population(_ parameter: Model.Parameter, _ arguments: [TLA]) throws(ExportDefect) -> Translated {
        switch parameter.domain {
        case .wholeType: .init(tla: try values(of: parameter.type), defined: nil)
        case .members(let collection): try members(collection, .init(parameters: arguments))
        case .sentByHolder: throw ExportDefect("\(parameter.name.swift) has no values of its own: its holder sends them")
        }
    }
}
