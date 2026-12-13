import SwiftTLA

public enum DraftSaveWalkthrough {
    public static func run(repaired: Bool) throws -> String {
        let start = try DraftSave.Machine.makeMachine(configuration: .init(acknowledgeEveryEdit: !repaired))
        let report = try start.checkReport(properties: [.truthfulBadge], checkDeadlock: false, maximumStates: 2_048)
        let scope = report.coverage.oneLineSummary
        if !repaired, case .counterexample(let witness) = report.outcome {
            let replay = try witness.replay(from: start)
            let steps = witness.trace.compactMap(\.action).map { String(describing: $0) }.joined(separator: " → ")
            return "\(scope)\n\(steps)\nPublic replay reached revision \(replay.machine.state.revision)"
                + " with saved revision \(replay.machine.state.savedRevision)."
        }
        if repaired, case .exhausted = report.outcome,
           report.coverage.searchIdentity == .fullSnapshot,
           report.coverage.propertyResults[.truthfulBadge]?.observed == .satisfied {
            var editor = start
            for step in [DraftSave.Action.edit, .save, .edit, .acknowledged(request: 1)] {
                try editor.send(step)
            }
            if !editor.state.looksSaved { return "\(scope)\nThe old acknowledgment leaves the newer edit unsaved." }
        }
        return "\(scope)\nThe expected outcome was unavailable."
    }
}
