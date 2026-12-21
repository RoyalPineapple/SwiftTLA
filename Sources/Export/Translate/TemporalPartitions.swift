import SwiftTLACheckedModel

extension ExportedConfiguration {
    /// Each branch restricts only the initial states. Both the specification
    /// and the safety-only run retain the original next-state relation.
    struct Partition: Equatable, Sendable {
        let specifications: [TLAName: TLAName]
        let initial: TLAName
        let property: TLAName
    }

    package func partitions(for name: TLAName, behavior: Behavior, view: TLAName?, profile: TLAName?) -> [String]? {
        guard let parts = temporalPartitions[name], !parts.isEmpty else { return nil }
        return parts.map { part in
            render(behavior, selected: [name], probes: [], deadlock: false, view: view, profile: profile, partition: part)
        }
    }
}

extension Translator {
    /// TLC's liveness checker needs the formula chosen at the start of the run.
    /// Split each configured member separately, including nested conditionals.
    func partition(
        _ temporal: Model.Temporal, name: TLAName, variables: TLAName, declarations: inout [TLADeclaration],
        checks: inout ExportedConfiguration
    ) throws(ExportDefect) {
        guard case .conditional = temporal.shape else { return }
        var bindings: [[TLA]] = [[]]
        for parameter in temporal.parameters {
            var values: [TLA] = []
            switch (parameter.domain, parameter.type) {
            case (.wholeType, .bool): values = [.bool(false), .bool(true)]
            case (.wholeType, .enumeration(let family)) where !family.tagged && !family.isUnion:
                values = family.cases.map { caseValue($0, of: family) }
            case (.members(let source), _):
                let domain: Expr?
                switch source.kind {
                case .setting(let id): domain = model.settings[id.index].value
                case .constant(let id): domain = model.constants[id.index].value
                default: domain = source
                }
                guard let domain, case .setLiteral(let members) = domain.kind else {
                    throw ExportDefect("Supply a finite set for the conditional temporal parameter \(parameter.name.swift).")
                }
                for member in members { values.append(try expression(member, .init()).tla) }
            default: throw ExportDefect("Cannot enumerate the conditional temporal parameter \(parameter.name.swift).")
            }
            bindings = bindings.flatMap { prefix in values.map { prefix + [$0] } }
        }
        for binding in bindings {
            let scope = Scope(parameters: binding)
            try branches(temporal.shape, in: scope, variables: variables, when: { $0 }) { condition, formula in
                let initial = fresh("obligationInit"), property = fresh("obligationProperty")
                var specifications: [TLAName: TLAName] = [:]
                for base in [names.specification] + checks.profiles {
                    let spec = fresh("obligationSpec")
                    specifications[base] = spec
                    declarations.append(.define(spec, as: .infix(.and, .name(base), condition)))
                }
                declarations.append(.define(initial, as: .infix(.and, .name(names.initial), condition)))
                declarations.append(.define(property, as: formula))
                checks.temporalPartitions[name, default: []].append(.init(specifications: specifications, initial: initial, property: property))
            }
        }
    }

    private func branches(
        _ shape: Model.Temporal.Shape, in scope: Scope, variables: TLAName,
        when path: (TLA) -> TLA, emit: (TLA, TLA) -> Void
    ) throws(ExportDefect) {
        if case .conditional(let condition, let yes, let no) = shape {
            let test = try expression(condition, scope).tla
            try branches(yes, in: scope, variables: variables, when: { path(.ifThenElse(test, $0, .bool(false))) }, emit: emit)
            try branches(no, in: scope, variables: variables, when: { path(.ifThenElse(test, .bool(false), $0)) }, emit: emit)
        } else {
            emit(path(.bool(true)), try temporal(shape, scope, variables: variables).formula)
        }
    }
}
