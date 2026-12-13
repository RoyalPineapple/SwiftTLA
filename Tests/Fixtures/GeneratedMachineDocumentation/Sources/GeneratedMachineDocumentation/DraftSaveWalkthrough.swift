import SwiftTLA

public enum DraftSaveWalkthrough {
    public static func run(repaired: Bool) throws -> String {
        let start = try DraftSave.Machine.makeMachine(configuration: .init(acknowledgeEveryEdit: !repaired))
        let report = try start.checkReport(properties: [.truthfulBadge], checkDeadlock: false, maximumStates: 2_048)
        let scope = report.coverage.oneLineSummary
        if !repaired, case .counterexample(let witness) = report.outcome {
            let replay = try witness.replay(from: start)
            let steps = describe(witness.transitions.compactMap(\.action))
            return "\(scope)\n\(steps)\nPublic replay reached revision \(replay.machine.state.revision)"
                + " with saved revision \(replay.machine.state.savedRevision)."
        }
        if repaired, case .exhausted = report.outcome,
           report.coverage.searchIdentity == .fullSnapshot,
           report.coverage.propertyResults[.truthfulBadge]?.observed == .satisfied {
            var editor = start
            let steps: [DraftSave.Action] = [.edit, .save, .edit, .acknowledged(request: 1)]
            for step in steps {
                try editor.send(step)
            }
            if !editor.state.looksSaved {
                return "\(scope)\n\(describe(steps))\nThe old acknowledgment leaves the newer edit unsaved."
            }
        }
        return "\(scope)\nThe expected outcome was unavailable."
    }

    private static func describe(_ actions: [DraftSave.Action]) -> String {
        actions.map { String(describing: $0) }.joined(separator: " → ")
    }
}
