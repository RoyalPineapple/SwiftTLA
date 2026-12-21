import SwiftTLA
import SwiftTLACheckedModel
import SwiftTLAExport

/// Compare the checked process position with the generated machine's program
/// counter. An endless, single-step process can have a constant position that
/// the machine need not store. Require that exact position on every TLC state.
package struct PositionProjection: Sendable, Equatable {
    let exported: String
    let native: String?
    let family: Bool
    let procedure: ProcedureProjection?
    let slots: [String: ProcessSlot]
    private let positions: [String: String]

    init?(model: Model, names: ExportedNames, nativeStart: (() throws -> TLAStateProjection?)?) throws {
        if model.processes.isEmpty { return nil }
        let failure = EvidenceFormatError.invalidField(record: model.name.swift, field: "ambiguous process position")
        guard model.processes.count == 1, let process = model.processes.first, process.path.isEmpty, let start = try nativeStart?(),
              let name = names.variables.first(where: { $0.value == model.fields[process.position.index].name.swift })?.key,
              let end = process.positions.cases.last else { throw failure }
        exported = name.text
        family = process.family != nil
        let fields = Set(start.entries.map { $0.token.description })
        var rest = Set(names.variables.keys.map(\.text)).subtracting([exported])
        var saved: [String: ProcessSlot] = [:]
        for local in process.plan?.locals ?? [] {
            let swift = model.fields[local.field.index].name.swift
            guard let field = names.variables.first(where: { $0.value == swift })?.key.text,
                  rest.remove(field) != nil, rest.insert(local.storageName).inserted else { throw failure }
            saved[field] = try ProcessSlot(local, names: names)
        }
        slots = saved
        let controls = fields.subtracting(rest)
        procedure = try ProcedureProjection(process: process, controls: controls, start: start)
        let counters = controls.subtracting(procedure.map { Set($0.idle.keys) } ?? [])
        guard fields.isSuperset(of: rest), counters.count <= 1 else { throw failure }
        native = counters.first
        let steps = process.positions.cases.dropLast().map(\.text)
        guard Set(steps + [end.text]).count == steps.count + 1,
              Set(steps).isSubset(of: names.actions.keys.map(\.text)) else { throw failure }
        var values = Dictionary(uniqueKeysWithValues: steps.map { ($0, $0) })
        if let native {
            let done = Model.Process.terminalLabel(CompilerControlSymbol.done.rawValue, among: steps)
            guard let key = TLAStateProjection.Token(validating: native),
                  let initial = start.value(for: key) else { throw failure }
            values[end.text] = done
            let expected = process.plan?.entry.map { steps[$0] } ?? done
            switch initial {
            case .string(let label) where !family && label == expected: break
            case .function(let entries) where family && entries.values.allSatisfy({ $0 == .string(expected) }): break
            default: throw failure
            }
        } else {
            guard process.plan?.canOmitPosition == true else { throw failure }
        }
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
