import SwiftTLA
import SwiftTLACheckedModel

/// A void procedure awaited at one site can expose its caller and parameters in
/// the native snapshot. Recover them only when the checked position determines
/// every saved value. A varying argument needs a richer frame.
struct ProcedureProjection: Sendable, Equatable {
    let idle: [String: TLAValue]
    let entered: [String: [String: TLAValue]]

    init?(process: Model.Process, controls: Set<String>, start: TLAStateProjection) throws {
        let stack = CompilerControlSymbol.stack.rawValue
        let pc = CompilerControlSymbol.programCounter.rawValue
        guard controls.contains(stack) else { return nil }
        let failure = EvidenceFormatError.invalidField(record: process.name.swift, field: "ambiguous procedure frame")
        guard let plan = process.plan, let entry = plan.entry,
              plan.turns[entry].frame == nil, controls.contains(pc) else { throw failure }
        let slots = controls.subtracting([pc, stack])
        let initial = Dictionary(uniqueKeysWithValues: start.entries.map { ($0.token.description, $0.value) })
        var defaults = initial.filter { slots.contains($0.key) || $0.key == stack }
        if process.family != nil {
            guard case .function(let members) = initial[pc] else { throw failure }
            defaults = try defaults.mapValues { value in
                guard case .function(let entries) = value, entries.keys == members.keys,
                      let first = entries.values.first, entries.values.allSatisfy({ $0 == first }) else { throw failure }
                return first
            }
        }
        guard defaults[stack] == .tuple([]) else { throw failure }
        let terminal = Model.Process.terminalLabel(CompilerControlSymbol.done.rawValue, among: process.positions.cases.dropLast().map(\.text))
        var active: [String: [String: TLAValue]] = [:]
        for (index, turn) in plan.turns.enumerated() {
            guard turn.frame != nil else { continue }
            guard let frames = plan.frames(at: index) else { throw failure }
            let step = process.positions.cases[index].text
            var values = defaults
            var records: [TLAValue] = []
            // A call saves its caller's parameter values. Install the outer
            // frames first, then expose the innermost record at the stack head.
            for frame in frames.reversed() {
                var saved = [
                    CompilerControlSymbol.procedure.rawValue: TLAValue.string(frame.procedure),
                    pc: .string(frame.resume.map { process.positions.cases[$0].text } ?? terminal)
                ]
                for (ordinal, argument) in frame.arguments.enumerated() {
                    let key = AlgorithmProcedureParameterModel.rootName(at: ordinal)
                    guard let original = defaults[key], let previous = values[key] else { throw failure }
                    saved[key] = previous
                    switch (argument.kind, original) {
                    case (.bool(let flag), .bool(false)): values[key] = .bool(flag)
                    case (.int(let number), .int(0)): values[key] = .int(number)
                    case (.string(let text), .string("")): values[key] = .string(text)
                    default: throw failure
                    }
                }
                records.append(.record(TLARecord(saved.map { .init($0.key, $0.value) })))
            }
            values[stack] = .tuple(Array(records.reversed()))
            active[step] = values
        }
        let parameterCount = plan.turns.compactMap { $0.frame?.arguments.count }.max() ?? 0
        guard !active.isEmpty, slots.count == parameterCount else { throw failure }
        idle = defaults
        entered = active
    }

    func values(at label: String) -> [String: TLAValue] { entered[label] ?? idle }

    func trace(at label: String) throws -> [String: Any] {
        func json(_ value: TLAValue) throws -> Any {
            switch value {
            case .int(let n): return n
            case .string(let text): return text
            case .bool(let flag): return flag
            case .tuple(let values): return try values.map(json)
            case .record(let record): return try Dictionary(uniqueKeysWithValues: record.fields.map { ($0.name, try json($0.value)) })
            default: throw EvidenceFormatError.invalidField(record: label, field: "procedure frame")
            }
        }
        return try values(at: label).mapValues(json)
    }
}
