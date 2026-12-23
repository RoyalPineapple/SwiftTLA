import SwiftTLA
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore

/// The module the comparison writer wrote, and why it is the concrete export when it is.
package struct ComparisonExport: Sendable {
    package let module: ExportedModule
    /// Why the module is the concrete export, or nil when it encodes the linked tables.
    package let concreteReason: String?
}

extension Gate.Result {
    /// The comparison driver supplies both the checked declaration and its generated machine. The module encodes the
    /// linked tables when the selection and the model allow it, and is otherwise the concrete export, with the reason.
    package func comparisonExport<Spec: SystemSpecification>(
        for machine: SystemMachine<Spec>.Type, checking selected: Set<SystemMachine<Spec>.Property>? = nil
    ) throws -> ComparisonExport where Spec.Configuration == EmptyModelConfiguration {
        typealias M = SystemMachine<Spec>
        guard diagnostics.isEmpty, let root = M.declaration,
              let model = declarations.first(where: { $0.record.name == root.name && $0.record.digest == root.digest })?.model else {
            throw EvidenceFormatError.invalidField(record: Spec.name, field: "model declaration")
        }
        func concrete(_ reason: String) throws -> ComparisonExport {
            ComparisonExport(module: try model.exported(), concreteReason: reason)
        }
        let selection = selected ?? Set(M.Property.allCases)
        let stateChecksOnly = selection == Set(M.invariantProperties + M.reachabilityProperties)
        if !model.settings.isEmpty { return try concrete("settings") }
        if !model.pools.isEmpty { return try concrete("pools") }
        if !model.refinements.isEmpty { return try concrete("refinements") }
        if !model.symmetries.isEmpty { return try concrete("symmetries") }
        if !stateChecksOnly, !model.temporals.isEmpty || selection != Set(M.Property.allCases) {
            return try concrete("checks other than the state checks")
        }
        let request = CheckRequest<M>(model.name.swift, checking: selection, deadlock: nil,
            starts: { _ in .init(states: try M.initialMachines(), failures: []) })
        let initial = try request.initialMachines()
        guard let start = initial.first else { return try concrete("no initial state") }
        for type in start.comparisonTypes {
            guard let expected = type.declaration,
                  memberRecords.contains(where: { $0.name == expected.name && $0.digest == expected.digest }) else {
                throw EvidenceFormatError.invalidField(record: Spec.name, field: "member declaration")
            }
        }
        let plan = try request.linkedSearch(initial: initial, maximumStates: defaultCheckStateLimit)
        // A class that leaves out a member's silent steps is not a renaming of the member's states TLC can follow.
        if plan.hidesSteps { return try concrete("a member's silent steps") }
        let rows = try LinkedEncoding.comparisonRows(plan.comparisonRows(), of: model)
        if rows.isEmpty { return try concrete("no linked table") }
        guard let encoding = LinkedEncoding(model: model, rows: rows, stateChecksOnly: stateChecksOnly) else {
            throw EvidenceFormatError.invalidField(record: model.name.swift, field: "linked table")
        }
        return ComparisonExport(module: try model.exported(linked: encoding), concreteReason: nil)
    }
}

extension LinkedEncoding {
    /// The rows of each linked role's table, in the checked schema of the role's field. A role without a checked record
    /// field, or a projection that does not convert to it, is an error: the export would not describe the native graph.
    /// The conversion drops native fields outside the schema, which is sound only while each schema row keeps one class.
    package static func comparisonRows(
        _ tables: [(role: String, values: [(TLARecord, Int)])], of model: Model
    ) throws -> [String: [Row]] {
        var rows: [String: [Row]] = [:]
        for (role, values) in tables {
            let refusal = EvidenceFormatError.invalidField(record: model.name.swift, field: "$" + role)
            guard let field = model.fields.first(where: { $0.name.swift == "$" + role }),
                  case .record(let record) = field.type else { throw refusal }
            var classes: [[Scalar]: Int] = [:]
            for (projection, block) in values {
                guard case .record(let parts) = Scalar(.record(projection), as: .record(record)),
                      classes.updateValue(block, forKey: parts).map({ $0 == block }) ?? true else { throw refusal }
                rows[role, default: []].append(.init(values: parts, block: block))
            }
        }
        return rows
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
