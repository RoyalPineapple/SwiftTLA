import SwiftTLA
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore

extension Gate.Result {
    /// The comparison driver supplies both the checked declaration and its generated
    /// machine. The ordinary source-only export remains the concrete reference.
    package func comparisonExport<Spec: SystemSpecification>(
        for machine: SystemMachine<Spec>.Type, checking selected: Set<SystemMachine<Spec>.Property>? = nil
    ) throws -> ExportedModule where Spec.Configuration == EmptyModelConfiguration {
        typealias M = SystemMachine<Spec>
        guard diagnostics.isEmpty, let root = M.declaration,
              let model = declarations.first(where: { $0.record.name == root.name && $0.record.digest == root.digest })?.model else {
            throw EvidenceFormatError.invalidField(record: Spec.name, field: "model declaration")
        }
        let selection = selected ?? Set(M.Property.allCases)
        let stateChecksOnly = selection == Set(M.invariantProperties + M.reachabilityProperties)
        guard model.settings.isEmpty, model.pools.isEmpty, model.refinements.isEmpty, model.symmetries.isEmpty,
              stateChecksOnly || model.temporals.isEmpty && selection == Set(M.Property.allCases) else { return try model.exported() }
        let request = CheckRequest<M>(model.name.swift, checking: selection, deadlock: nil,
            starts: { _ in .init(states: try M.initialMachines(), failures: []) })
        let initial = try request.initialMachines()
        guard let start = initial.first else { return try model.exported() }
        for type in start.comparisonTypes {
            guard let expected = type.declaration,
                  declarations.contains(where: { $0.record.name == expected.name && $0.record.digest == expected.digest }) else {
                throw EvidenceFormatError.invalidField(record: Spec.name, field: "member declaration")
            }
        }
        let plan = try request.linkedSearch(initial: initial, maximumStates: 1_000_000)
        var rows: [String: [LinkedEncoding.Row]] = [:]
        guard let tables = try? plan.comparisonRows() else { return try model.exported() }
        for (role, values) in tables {
            guard let field = model.fields.first(where: { $0.name.swift == "$" + role }),
                  case .record(let record) = field.type else { return try model.exported() }
            for (projection, block) in values {
                guard case .record(let parts) = LinkedEncoding.Scalar(.record(projection), as: .record(record)) else {
                    return try model.exported()
                }
                rows[role, default: []].append(.init(values: parts, block: block))
            }
        }
        return try model.exported(linked: LinkedEncoding(model: model, rows: rows, stateChecksOnly: stateChecksOnly))
    }
}

private extension LinkedEncoding.Scalar {
    init?(_ value: TLAValue, as type: ModelType) {
        switch (value, type) {
        case (.int(let number), .int): self = .int(number)
        case (.bool(let flag), .bool): self = .bool(flag)
        case (.record(let record), .record(let schema)):
            var parts: [Self] = []
            for field in schema.fields {
                guard let raw = record.value(named: field.name), let part = Self(raw, as: field.type) else { return nil }
                parts.append(part)
            }
            self = .record(parts)
        case (.tuple(let items), .array(let element)):
            let values = items.compactMap { Self($0, as: element) }
            guard values.count == items.count else { return nil }
            self = .sequence(values)
        case (.record(let message), .enumeration(let schema)):
            guard message.fields.count == 1, let tag = message.fields.first,
                  let item = schema.cases.first(where: { $0.name == tag.name }) else { return nil }
            let values: [TLAValue]
            switch tag.value {
            case .tuple(let arguments): values = arguments
            case .record(let payload): values = item.fields.compactMap { payload.value(named: $0.name) }
            default: return nil
            }
            let parts = zip(values, item.fields).compactMap { Self($0.0, as: $0.1.type) }
            guard values.count == item.fields.count, parts.count == values.count else { return nil }
            self = .message(tag.name, parts)
        default: return nil
        }
    }
}
