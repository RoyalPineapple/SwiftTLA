@_spi(Checking) @testable import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing

struct TemporalEnginePolicyTests {
    private typealias Judge = SwiftTLAEngineModels.TemporalJudge
    private typealias Evidence = SwiftTLA.TemporalObservations

    @Test("A nested safety failure still wins when the preceding liveness claim lacks fairness")
    func preservesSafetyAfterMissingProof() throws {
        let adapter = TemporalGraphAdapter<Int, Int, Int>(states: [1, 2],
            transitions: [1: [.init(source: 1, action: 7, target: 2)]],
            fairness: [], matches: { $0 == $1 }, actionOrder: { $0 < $1 }, stateOrder: { $0 < $1 })
        let progress: TemporalCondition<@Sendable (Int, Int) throws -> Bool> = .eventually { _, _ in false }
        let answer = try adapter.analyze(.all([progress, .all([.always { $0 == $1 }])]),
            initialStates: [1], checkSafetyPrefixes: true, fairnessAvailable: false, renderScope: { String($0) })
        #expect(answer.status == .violated)
        #expect(answer.conjunct == 1)
        #expect(answer.safetyPrefix?.states == [1, 2])
        #expect(answer.safetyPrefix?.actions == [7])
        #expect(answer.witness == nil)
    }

    @Test("Graph diagnostics and missing temporal proof preserve evidence precedence")
    func evidencePrecedence() {
        for complete in [false, true] {
            for initials in [false, true] {
                for topology in [false, true] {
                    for actions in [false, true] {
                        let expected: SwiftTLA.TemporalGraphFailure
                        if !complete { expected = .incomplete }
                        else if !initials { expected = .initials }
                        else if !topology { expected = .topology }
                        else if !actions { expected = .actions }
                        else { expected = .none }
                        #expect(SwiftTLA.TemporalOrder.graphFailure(complete: complete, initials: initials, topology: topology, actions: actions) == expected)
                    }
                }
            }
        }
        for traversal in [false, true] {
            for view in [false, true] {
                for fingerprint in [false, true] {
                    let miss: SwiftTLA.GoalAbsence = view ? .view : (traversal || fingerprint ? .traversal : .unreachable)
                    #expect(Evidence.missingGoal(traversal: traversal, view: view, fingerprint: fingerprint) == miss)
                    for boundary in [false, true] {
                        let request: SwiftTLA.TemporalRequest = switch (traversal, boundary) {
                        case (false, false): .evaluate
                        case (false, true): .safetyOnly
                        case (true, false): .unavailable
                        case (true, true): .preserveBoundary
                        }
                        #expect(Evidence.request(traversal: traversal, hasBoundary: boundary, leading: true) == request)
                        for positive in [false, true] {
                            for length in [0, 3, 5] {
                                let expected: SwiftTLA.TemporalDecision
                                if boundary && (length == 0 || length > 3) { expected = .retainBoundary }
                                else if positive && view { expected = .viewOmitted }
                                else if positive && fingerprint { expected = .fingerprintOmitted }
                                else { expected = .retainResult }
                                #expect(Evidence.decision(hasBoundary: boundary, boundaryLength: 3, leafDifference: 0,
                                    earlierFairFailure: false, hasRetainedSafety: length != 0,
                                    retainedLength: length, satisfiedOrVacuous: positive, view: view, fingerprint: fingerprint) == expected)
                            }
                        }
                    }
                }
            }
        }
    }

    @Test("The returning judge rejects a false pass, an empty violation and a malformed lasso")
    func rejectsFalseVerdicts() throws {
        let walk = SwiftTLAEngineModels.Trace(path: [1], loop: [1], edges: [0])
        let empty = SwiftTLAEngineModels.Trace(path: [], loop: [], edges: [])
        let truncated = SwiftTLAEngineModels.Trace(path: [1], loop: [1], edges: [])
        let initial = try Judge.Interleaving.makeMachine()._systemModel()
        func valid(_ status: SwiftTLAEngineModels.TemporalStatus, _ trace: SwiftTLAEngineModels.Trace) -> Bool {
            let result = SwiftTLAEngineModels.TemporalResult(status: status, trace: trace,
                conjunct: 0, fair: [], rejected: [], reportsFairness: true)
            // The evidence invariant is guarded by the returning phase.
            let judge = Judge(paths: initial.paths, loops: initial.loops, lassos: initial.lassos,
                phase: .returning, asking: initial.asking, cycleRegion: initial.cycleRegion,
                input: initial.input, formula: initial.formula, safety: initial.safety, available: initial.available,
                stack: initial.stack, cursor: initial.cursor, skipping: initial.skipping, returning: initial.returning,
                current: initial.current, roots: initial.roots, reachable: initial.reachable, node: initial.node,
                negative: initial.negative, triggers: initial.triggers, inhabited: initial.inhabited,
                fair: initial.fair, rejected: initial.rejected, offsets: initial.offsets, targets: initial.targets,
                takes: initial.takes, source: initial.source, edge: initial.edge, start: initial.start,
                suffix: initial.suffix, best: initial.best, result: result)
            return judge.verdictHasEvidence
        }
        #expect(valid(.violated, walk))
        #expect(valid(.satisfied, empty))
        #expect(!valid(.satisfied, walk))
        #expect(!valid(.vacuous, walk))
        #expect(!valid(.violated, empty))
        #expect(!valid(.violated, truncated))
    }

    @Test("The retained-graph model checks its claims and rejects a corrupted result")
    func checksPolicyClaims() throws {
        typealias Model = SwiftTLAEngineModels.TemporalObservationsSelfCheck
        let config = Model.Configuration(traversal: false, viewOmitted: true, fingerprintOmitted: true,
            hasBoundary: false, boundaryLength: 0, hasRetainedSafety: false, retainedLength: 0,
            satisfiedOrVacuous: true, requiresIdentity: true, identityAvailable: false)
        let report = try CheckRequest<Model>("evidence", configuration: config,
            checking: Set(Model.Property.allCases)).checkReport(maximumStates: 10)
        guard case .exhausted(let reached) = report.outcome else { Issue.record("\(report)"); return }
        #expect(reached.temporalResults[.terminates]?.status == .satisfied)
        var machine = try Model.makeMachine(configuration: config)
        try machine.step(.decide)
        let corrupted = machine.replacing(decision: .retainResult)
        #expect(try corrupted.violatedInvariants(checking: [.omittedSnapshotsWithholdProof], atLevel: 1) == [.omittedSnapshotsWithholdProof])
    }

    @Test("TLC agrees with the temporal judge and retained-graph evidence machine", .enabled(if: pinnedTLCIsInstalled))
    func checksPoliciesWithTLC() throws {
        typealias FormalEvidence = SwiftTLAEngineModels.TemporalObservationsSelfCheck
        // An always-enabled weak promise forces the goal. The terminal state may stutter.
        try compareTemporalJudgeWithTLC(id: "temporal-policy", configuration: .init(
            offsets: [0, 1, 1], targets: [2], labels: [1], strong: [false], takes: [true], enabled: [true, false],
            target: 2, expected: 1, expectedLoop: [], expectedEdges: []))
        let evidence = CheckRequest<FormalEvidence>("temporalEvidence", configuration: .init(traversal: false,
            viewOmitted: true, fingerprintOmitted: false, hasBoundary: true, boundaryLength: 3, leafDifference: 0,
                                    earlierFairFailure: false, hasRetainedSafety: true,
            retainedLength: 2, satisfiedOrVacuous: false, requiresIdentity: true, identityAvailable: true),
            checking: Set(FormalEvidence.Property.allCases), deadlock: nil)
        try compareEngineWithTLC(evidence, declaration: "SelfChecks/TemporalObservationsSelfCheck", id: "temporal-evidence",
            importing: ["TemporalObservations"])
    }
}

private extension SwiftTLAEngineModels.TemporalObservationsSelfCheck {
    func replacing(decision decisionValue: SwiftTLAEngineModels.TemporalDecision? = nil) -> Self {
        Self(traversal: traversal, viewOmitted: viewOmitted, fingerprintOmitted: fingerprintOmitted,
            hasBoundary: hasBoundary, boundaryLength: boundaryLength, hasRetainedSafety: hasRetainedSafety,
            retainedLength: retainedLength, satisfiedOrVacuous: satisfiedOrVacuous,
            requiresIdentity: requiresIdentity, identityAvailable: identityAvailable, missing: missing,
            request: request, decision: decisionValue ?? decision, validIdentity: validIdentity,
            finished: finished)
    }
}
