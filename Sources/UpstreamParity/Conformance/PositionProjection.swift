import SwiftTLA
import SwiftTLACheckedModel
import SwiftTLACompiler
import SwiftTLAExport

/// Compare the checked process position with the generated machine's program
/// counter. An endless, single-step process can have a constant position that
/// the machine need not store. Require that exact position on every TLC state.
package struct PositionProjection: Sendable, Equatable {
    let exported: String
    let native: String?
    let family: Bool
    private let positions: [String: String]

    init?(model: Model, names: ExportedNames, program: IRProgram?) throws {
        if model.processes.isEmpty { return nil }
        let failure = EvidenceFormatError.invalidField(record: model.name.swift, field: "ambiguous process position")
        guard model.processes.count == 1, let process = model.processes.first, process.path.isEmpty, let program,
              let name = names.variables.first(where: { $0.value == model.fields[process.position.index].name.swift })?.key,
              let end = process.positions.cases.last else { throw failure }
        exported = name.text
        family = process.family != nil
        let layout = program.layout
        let counters = layout.variables.filter { $0.declaration.origin == .programCounter }
        native = counters.first?.formalName
        let rest = Set(names.variables.keys.map(\.text)).subtracting([exported])
        guard counters.count <= 1, Set(layout.variables.filter { $0.declaration.origin != .programCounter }.map(\.formalName)) == rest,
              let terminating = names.terminating, program.behavior.actions.filter(\.isTermination).map(\.renderedName)
                == (native == nil ? [] : [terminating.text]) else { throw failure }
        let steps = process.positions.cases.dropLast().map(\.text)
        guard Set(steps + [end.text]).count == steps.count + 1 else { throw failure }
        var values = Dictionary(uniqueKeysWithValues: steps.map { ($0, $0) })
        if let native {
            guard !rest.contains(native), let done = layout.controlLocations.first(where: {
                if case .generated(_, CompilerControlSymbol.done.rawValue) = $0.owner { return true }
                return false
            }), !steps.contains(done.formalName),
            Set(layout.controlLocations.map(\.formalName)) == Set(names.actions.keys.map(\.text) + [done.formalName]) else { throw failure }
            // Independent actions share the state but can never be process positions.
            let sites = layout.controlLocations.filter {
                if case .generated = $0.owner { return false }
                return true
            }
            guard Set(sites.map(\.formalName)) == Set(steps) else { throw failure }
            values[end.text] = done.formalName
        } else {
            guard !family, steps.count == 1 else { throw failure }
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
        func restore(_ value: TLAValue) throws -> TLAValue {
            guard case .string(let name) = value, let match = positions.first(where: { $0.value == name }) else { throw failure }
            return .string(match.key)
        }
        if let native {
            guard let value = state.removeValue(forKey: native) else { throw failure }
            if family {
                guard case .function(let entries) = value else { throw failure }
                state[exported] = .function(try entries.mapValues(restore))
            } else {
                state[exported] = try restore(value)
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
        let mapped: Any
        if !family {
            mapped = try map(raw)
        } else if let sequence = raw as? [Any] {
            mapped = try sequence.map(map)
        } else if let keyed = raw as? [String: Any] {
            mapped = try keyed.mapValues(map)
        } else { throw TLCTraceError.invalidState(index) }
        if let native {
            guard result[native] == nil else { throw TLCTraceError.invalidState(index) }
            result[native] = mapped
        }
        return result
    }
}
