#if os(macOS) || os(Linux)
import Foundation
import SwiftTLA
import Testing

private let traceMarker = "SWIFTTLA-RECOVERED "

/// Only the recorded prefix crosses the process boundary. A second signal, a torn
/// predecessor or an unsupported binding cannot replace the original crash.
func recoveryTrace(location: CheckSite.Snapshot?, replaying: @Sendable (String) async -> ExitTest.Result?) async -> CheckReport.Trace? {
    guard let location, let source = location.source, let storage = location.storage,
          let path = try? DiscoveryReceipt.path(in: storage, source: source),
          let data = try? PropertyListEncoder().encode(path), data.count <= 64 * 1024,
          let child = await replaying(data.base64EncodedString()),
          case .exitCode(CheckChildExit.reported.rawValue) = child.exitStatus,
          let last = String(decoding: child.standardOutputContent, as: UTF8.self).split(separator: "\n").last,
          last.hasPrefix(traceMarker),
          let result = try? JSONDecoder().decode(CheckReport.Trace.self, from: Data(last.dropFirst(traceMarker.count).utf8)),
          result.steps.count == path.count else { return nil }
    return result
}

/// Reconstruct an already committed path in isolation. Never ask for the failing
/// operation, run a claim or select a branch by matching its destination.
@_documentation(visibility: internal)
public func _replayDiscovery<Machine: StateMachine>(
    _ receipt: String, for subject: Machine.Type, _ select: (Machine.Type, TLAStateProjection) throws -> Machine?
) -> Never {
    do {
        guard let data = Data(base64Encoded: receipt) else { finishChild(.failed) }
        let path = try PropertyListDecoder().decode([DiscoveryReceipt].self, from: data)
        guard let first = path.first, first.occurrence > 0, first.call == nil, first.choice == nil,
              let start = try first.start, let root = try select(subject, start),
              let settings = try first.configuration, try root._recordedConfiguration() == settings,
              try root.formalProjection(of: root.snapshot) == start else { finishChild(.failed) }
        var current = root
        var steps: [CheckReport.Step] = []
        var arrival: TurnReceipt?
        try current.replaySteps(configuration: root, count: path.count, hasCommand: { path[$0].call != nil },
            action: { source, index in
                guard let call = path[index].call else { return nil }
                guard let action = try source._recordedAction(call), try source.formalCall(for: action) == call else {
                    throw ExplorationError.configurationMismatch
                }
                return action
            }, applying: { source, action, index in
                guard let choice = path[index].choice else { throw ExplorationError.configurationMismatch }
                var next: Machine?
                try source.replayOccurrence(action, choice: choice, recording: true) { step in
                    guard next == nil else { throw ExplorationError.configurationMismatch }
                    next = step.successor
                    arrival = step.recordedReceipt()
                    return false
                }
                guard let next else { throw ExplorationError.configurationMismatch }
                source = next
            }, matches: { source, before, action, _ in
                let turn = try source._recordedTurn(action, from: before, to: source.snapshot, receipt: arrival)
                steps.append(try SearchTraces<Machine>.step(action, source.snapshot, describedBy: source, turn: turn, receipt: arrival))
                return true
            })
        let trace = CheckReport.Trace(steps: steps, cycleStart: nil, alwaysPossible: [], repeatedlyPossible: [])
        let payload = try JSONEncoder().encode(trace)
        writeUnbuffered("\n" + traceMarker + String(decoding: payload, as: UTF8.self) + "\n", to: STDOUT_FILENO)
        finishChild(.reported)
    } catch { finishChild(.failed) }
}
#endif
