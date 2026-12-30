#if os(macOS) || os(Linux)
import Foundation
import SwiftTLA
import Testing

private let traceMarker = "SWIFTTLA-RECOVERED "

/// Only the recorded prefix crosses the process boundary. A second signal, a torn
/// predecessor or an unsupported binding cannot replace the original crash.
func recoveryTrace(location: CheckSite.Snapshot?, replaying: @Sendable (String) async -> ExitTest.Result?) async
    -> (trace: CheckReport.Trace?, complete: Bool) {
    guard let location, let source = location.source, let storage = location.storage,
          let prefix = try? DiscoveryReceipt.path(in: storage, source: source), !prefix.receipts.isEmpty,
          let data = try? PropertyListEncoder().encode(prefix.receipts), data.count <= 64 * 1024,
          let child = await replaying(data.base64EncodedString()) else { return (nil, false) }
    var steps: [CheckReport.Step] = []
    let output = String(decoding: child.standardOutputContent, as: UTF8.self)
    for line in output.split(separator: "\n") where line.hasPrefix(traceMarker) {
        let marker = traceMarker + String(steps.count) + " "
        guard steps.count < prefix.receipts.count, line.hasPrefix(marker),
              let step = try? JSONDecoder().decode(CheckReport.Step.self, from: Data(line.dropFirst(marker.count).utf8))
        else { break }
        steps.append(step)
    }
    guard !steps.isEmpty else { return (nil, false) }
    let trace = CheckReport.Trace(steps: steps, cycleStart: nil, alwaysPossible: [], repeatedlyPossible: [])
    guard case .exitCode(CheckChildExit.reported.rawValue) = child.exitStatus else { return (trace, false) }
    return (trace, prefix.complete && steps.count == prefix.receipts.count)
}

/// Reconstruct an already committed path in isolation. Never ask for the failing
/// operation, run a claim or select a branch by matching its destination.
@_documentation(visibility: internal)
public func _replayDiscovery<Machine: StateMachine>(
    _ receipt: String, for subject: Machine.Type, _ select: (Machine.Type, TLAStateProjection, [String: Int]) throws -> Machine?
) -> Never {
    do {
        guard let data = Data(base64Encoded: receipt) else { finishChild(.failed) }
        let path = try PropertyListDecoder().decode([DiscoveryReceipt].self, from: data)
        guard let first = path.first, first.occurrence > 0, first.call == nil, first.choice == nil,
              let start = try first.start, let root = try select(subject, start, first.copies ?? [:]),
              root.copyBounds == (first.copies ?? [:]),
              let settings = try first.configuration, try root._recordedConfiguration() == settings,
              try root.formalProjection(of: root.snapshot) == start else { finishChild(.failed) }
        var current = root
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
            }, matches: { source, before, action, index in
                guard try index == 0 || path[index].matches(source, receipt: arrival) else { return false }
                let turn = try source._recordedTurn(action, from: before, to: source.snapshot, receipt: arrival)
                let step = try SearchTraces<Machine>.step(action, source.snapshot, describedBy: source, turn: turn, receipt: arrival)
                // Publish only a validated occurrence, before the next dispatch can trap.
                let payload = try JSONEncoder().encode(step)
                writeUnbuffered("\n" + traceMarker + String(index) + " " + String(decoding: payload, as: UTF8.self) + "\n",
                                to: STDOUT_FILENO)
                return true
            })
        finishChild(.reported)
    } catch { finishChild(.failed) }
}
#endif
