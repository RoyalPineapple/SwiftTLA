#if compiler(>=6.2)
@_spi(NativeCheckConcurrency) import SwiftTLA
#else
import SwiftTLA
#endif

public enum DraftSaveWalkthrough {
    private static let properties: Set<DraftSave.Machine.Property> = [.truthfulBadge]
    private static let maximumStates = 2_048

    public static func run(repaired: Bool) throws -> String {
        try Task.checkCancellation()
        let start = try makeStart(repaired: repaired)
        let report = try start.checkReport(properties: properties, checkDeadlock: false, maximumStates: maximumStates)
        return try render(report, from: start, repaired: repaired)
    }

    #if compiler(>=6.2)
    @concurrent public static func runAsync(repaired: Bool) async throws -> String {
        try Task.checkCancellation()
        let start = try makeStart(repaired: repaired)
        let report = try await start.checkReportAsync(properties: properties, checkDeadlock: false, maximumStates: maximumStates)
        let output = try render(report, from: start, repaired: repaired)
        try Task.checkCancellation()
        return output
    }
    #endif

    private static func makeStart(repaired: Bool) throws -> DraftSave.Machine {
        try DraftSave.Machine.makeMachine(configuration: .init(acknowledgeEveryEdit: !repaired))
    }

    private static func render(_ report: CheckReport<DraftSave.Machine>, from start: DraftSave.Machine,
                               repaired: Bool) throws -> String {
        try Task.checkCancellation()
        let scope = report.coverage.oneLineSummary
        if !repaired, case .counterexample(let witness) = report.outcome {
            let replay = try witness.replay(from: start)
            guard let evidence = replay.publicSendEvidence else {
                return "\(scope)\nPublic replay evidence was unavailable."
            }
            let steps = describe(witness.transitions.compactMap(\.action))
            return "\(scope)\n\(steps)\nPublic replay reached revision \(evidence.machine.state.revision)"
                + " with saved revision \(evidence.machine.state.savedRevision)."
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
