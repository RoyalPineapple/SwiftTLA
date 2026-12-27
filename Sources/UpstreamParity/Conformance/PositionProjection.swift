import SwiftTLA
import SwiftTLACheckedModel
import SwiftTLAExport

/// Compare each checked process position with the generated machine's program
/// counter. A single process's counter is `pc`. With several processes, each
/// process has its own counter, named like its position field. An endless,
/// single-step process can have a constant position that the machine need not
/// store. Require that exact position on every TLC state.
package struct PositionProjection: Sendable, Equatable {
    let processes: [Process]

    /// One process's position field in the export and its counter in the generated machine.
    struct Process: Sendable, Equatable {
        /// The process's formal name.
        let name: String
        let exported: String
        let native: String?
        let family: Bool
        /// A family's members: the domain of its counter in the generated machine's first state.
        let members: Set<TLAValue>?
        let procedure: ProcedureProjection?
        let slots: [String: ProcessSlot]
        fileprivate let positions: [String: String]
    }

    init?(model: CheckedModel, names: ExportedNames, nativeStart: (() throws -> TLAStateProjection?)?) throws {
        if model.processes.isEmpty { return nil }
        let failure = EvidenceFormatError.invalidField(record: model.name.swift, field: "ambiguous process position")
        guard let start = try nativeStart?() else { throw failure }
        // A held process keeps its position inside the member's exported record. Both graphs already
        // carry the full path, including any copy IDs, so compare those fields unchanged. Only counters
        // of the holder itself need a top-level rename or an omitted-position check.
        let roots = model.processes.filter { $0.path.isEmpty }
        for process in model.processes where !process.path.isEmpty {
            let field = model.fields[process.position.index]
            guard let label = names.variables.first(where: { $0.value == field.name.swift })?.key,
                  let token = TLAStateProjection.Token(validating: label.text),
                  let value = start.value(for: token),
                  Self.hasPosition(process, in: value, type: field.type, at: process.path[...]) else { throw failure }
        }
        if roots.isEmpty { return nil }
        let several = roots.count > 1
        let exported = try roots.map { process -> String in
            guard let name = names.variables.first(where: { $0.value == model.fields[process.position.index].name.swift })?.key
            else { throw failure }
            return name.text
        }
        let fields = Set(start.entries.map { $0.token.description })
        var rest = Set(names.variables.keys.map(\.text)).subtracting(exported)
        var saved: [[String: ProcessSlot]] = []
        for process in roots {
            var slots: [String: ProcessSlot] = [:]
            for local in process.plan?.locals ?? [] {
                let swift = model.fields[local.field.index].name.swift
                guard let field = names.variables.first(where: { $0.value == swift })?.key.text,
                      rest.remove(field) != nil, rest.insert(local.storageName).inserted else { throw failure }
                slots[field] = try ProcessSlot(local, names: names)
            }
            saved.append(slots)
        }
        guard fields.isSuperset(of: rest) else { throw failure }
        let controls = fields.subtracting(rest)
        if several {
            // Each counter is named like its position field. No other control field, such as a procedure stack, is read.
            guard controls.isSubset(of: exported) else { throw failure }
        }
        processes = try roots.indices.map { index in
            let process = roots[index]
            let procedure = several ? nil : try ProcedureProjection(process: process, controls: controls, start: start)
            let counters = several ? controls.intersection([exported[index]])
                : controls.subtracting(procedure.map { Set($0.idle.keys) } ?? [])
            guard counters.count <= 1 else { throw failure }
            return try Process(process, exported: exported[index], native: counters.first, procedure: procedure,
                slots: saved[index], names: names, start: start, failure: failure)
        }
    }

    /// Follow the gate's checked record offsets. A family stores one counter per process ID,
    /// while a member dictionary stores one whole record per copy ID.
    private static func hasPosition(_ process: CheckedModel.Process, in value: TLAValue, type: ModelType, at path: ArraySlice<Int>) -> Bool {
        if case .dictionary(_, let element) = type {
            let values: [TLAValue]
            switch value {
            case .function(let entries): values = Array(entries.values)
            case .tuple(let entries): values = entries
            default: return false
            }
            return values.allSatisfy { hasPosition(process, in: $0, type: element, at: path) }
        }
        guard let index = path.first else {
            guard case .string(let label) = value else { return false }
            return process.positions.cases.contains { $0.text == label }
        }
        guard case .record(let schema) = type, schema.fields.indices.contains(index),
              case .record(let fields) = value else { return false }
        let field = schema.fields[index]
        guard let member = fields.value(named: field.name) else { return false }
        return hasPosition(process, in: member, type: field.type, at: path.dropFirst())
    }

    /// Generated states keep each process's position under its exported name. Convert them to the generated machine's spelling.
    func restore(in state: inout [String: TLAValue]) throws {
        for process in processes { try process.restore(in: &state) }
    }

    func traceBindings(_ bindings: [String: Any], at index: Int) throws -> [String: Any] {
        try processes.reduce(bindings) { result, process in try process.traceBindings(result, at: index) }
    }

    /// Whether the generated machine stores a position, so its Terminating step is a labelled action.
    var storesPosition: Bool { processes.contains { $0.native != nil } }

    func slot(named field: String) -> ProcessSlot? {
        processes.lazy.compactMap { $0.slots[field] }.first
    }
}

extension PositionProjection {
    /// Where each process's position sits in upstream's one program counter: a family at its members, any other
    /// process at the id that `counter` gives it.
    func splitting(_ counter: PortCatalog.ProcessCounter) throws -> CanonicalBinaryState.CounterSplit {
        var ids = counter.ids
        var relabeled = counter.labels
        let targets = try processes.map { process -> CanonicalBinaryState.CounterSplit.Target in
            func failure(_ detail: String) -> EvidenceFormatError { .invalidField(record: process.name, field: detail) }
            guard let native = process.native else { throw failure("upstream program counter without a stored position") }
            let id = ids.removeValue(forKey: process.name)
            let labels = relabeled.removeValue(forKey: process.name) ?? [:]
            let steps = Set(process.positions.values)
            guard Set(labels.values).count == labels.count, Set(labels.values).isSubset(of: steps) else {
                throw failure("upstream labels must name distinct positions of the process")
            }
            let relabeling = Dictionary(uniqueKeysWithValues: labels.map { (TLAValue.string($0.key), TLAValue.string($0.value)) })
            if process.family {
                guard id == nil else { throw failure("a family's upstream ids are its members") }
                guard let members = process.members else { throw failure("family members") }
                return .init(process: process.name, native: native, members: .family(members), labels: relabeling)
            }
            guard let id else { throw failure("no upstream program counter id") }
            return .init(process: process.name, native: native, members: .single(id), labels: relabeling)
        }
        guard ids.isEmpty, relabeled.isEmpty else {
            throw EvidenceFormatError.invalidField(record: counter.field,
                field: "upstream program counter entry for unknown processes "
                    + Set(ids.keys).union(relabeled.keys).sorted().joined(separator: ", "))
        }
        return .init(field: counter.field, targets: targets)
    }
}

extension PositionProjection.Process {
    fileprivate init(_ process: CheckedModel.Process, exported: String, native: String?, procedure: ProcedureProjection?,
                     slots: [String: ProcessSlot], names: ExportedNames, start: TLAStateProjection,
                     failure: EvidenceFormatError) throws {
        guard let end = process.positions.cases.last else { throw failure }
        name = process.name.tla ?? process.name.swift
        self.exported = exported
        self.native = native
        self.procedure = procedure
        self.slots = slots
        family = process.family != nil
        let steps = process.positions.cases.dropLast().map(\.text)
        guard Set(steps + [end.text]).count == steps.count + 1,
              Set(steps).isSubset(of: names.actions.keys.map(\.text)) else { throw failure }
        var values = Dictionary(uniqueKeysWithValues: steps.map { ($0, $0) })
        var domain: Set<TLAValue>?
        if let native {
            let done = CheckedModel.Process.finished
            guard let key = TLAStateProjection.Token(validating: native),
                  let initial = start.value(for: key) else { throw failure }
            values[end.text] = done
            let expected = process.plan?.entry.map { steps[$0] } ?? done
            switch initial {
            case .string(let label) where !family && label == expected: break
            case .function(let entries) where family && entries.values.allSatisfy({ $0 == .string(expected) }):
                domain = Set(entries.keys)
            default: throw failure
            }
        } else {
            guard process.plan?.canOmitPosition == true else { throw failure }
        }
        members = domain
        positions = values
    }

    func position(_ value: String) throws -> String {
        guard let result = positions[value] else {
            throw EvidenceFormatError.invalidField(record: exported, field: "unknown process position")
        }
        return result
    }

    /// Public sends start from the generated machine's projection. Convert its
    /// control location back to the checked spelling, including an elided loop.
    func restore(in state: inout [String: TLAValue]) throws {
        let failure = EvidenceFormatError.invalidField(record: exported, field: "public action position")
        for (field, slot) in slots {
            guard let value = state.removeValue(forKey: slot.native), state[field] == nil else { throw failure }
            state[field] = try slot.restore(value, family: family)
        }
        if let native {
            guard let value = state.removeValue(forKey: native) else { throw failure }
            func map(_ transform: (String) throws -> TLAValue) throws -> TLAValue {
                func one(_ input: TLAValue) throws -> TLAValue {
                    guard case .string(let label) = input else { throw failure }
                    return try transform(label)
                }
                if !family { return try one(value) }
                guard case .function(let entries) = value else { throw failure }
                return .function(try entries.mapValues(one))
            }
            if let procedure {
                for field in procedure.idle.keys {
                    let expected = try map { label in
                        guard let saved = procedure.values(at: label)[field] else { throw failure }
                        return saved
                    }
                    guard state.removeValue(forKey: field) == expected else { throw failure }
                }
            }
            state[exported] = try map { label in
                guard let match = positions.first(where: { $0.value == label }) else { throw failure }
                return .string(match.key)
            }
        } else {
            guard positions.count == 1, let step = positions.keys.first, state[exported] == nil else { throw failure }
            state[exported] = .string(step)
        }
    }

    func traceBindings(_ bindings: [String: Any], at index: Int) throws -> [String: Any] {
        var result = bindings
        guard let raw = result.removeValue(forKey: exported) else { throw TLCTraceError.invalidState(index) }
        func map(_ value: Any) throws -> String {
            guard let text = value as? String, let mapped = try? position(text) else { throw TLCTraceError.invalidState(index) }
            return mapped
        }
        for (field, slot) in slots {
            guard let value = result.removeValue(forKey: field), result[slot.native] == nil else { throw TLCTraceError.invalidState(index) }
            result[slot.native] = try slot.trace(value, family: family, at: index)
        }
        func project(_ transform: (String) throws -> Any) throws -> Any {
            if !family { return try transform(map(raw)) }
            if let sequence = raw as? [Any] { return try sequence.map { try transform(map($0)) } }
            if let keyed = raw as? [String: Any] { return try keyed.mapValues { try transform(map($0)) } }
            throw TLCTraceError.invalidState(index)
        }
        if let procedure {
            for field in procedure.idle.keys {
                guard result[field] == nil else { throw TLCTraceError.invalidState(index) }
                result[field] = try project { label in
                    guard let value = try procedure.trace(at: label)[field] else { throw TLCTraceError.invalidState(index) }
                    return value
                }
            }
        }
        let mapped = try project { $0 }
        if let native {
            guard result[native] == nil else { throw TLCTraceError.invalidState(index) }
            result[native] = mapped
        }
        return result
    }
}
