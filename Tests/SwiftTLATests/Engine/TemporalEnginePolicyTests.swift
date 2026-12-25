@_spi(Checking) @testable import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing

struct TemporalEnginePolicyTests {
    private typealias Policy = SwiftTLA.TemporalPolicy
    private typealias Evidence = SwiftTLA.TemporalEvidence

    @Test("The route and compound-child decisions agree with the temporal checking rules")
    func routesAndReductions() {
        for kind in Policy.Kind.allCases {
            for safety in [false, true] {
                for available in [false, true] {
                    let expected: Policy.Plan = switch kind {
                    case .conjunction: .conjunction
                    case .always where safety: .safetyPrefix
                    case _ where !available: .unavailable
                    case .always: .fairTransition
                    case .conditional: .conditional
                    default: .lasso
                    }
                    #expect(Policy.route(kind, safetyPrefixes: safety, fairnessAvailable: available) == expected)
                }
            }
        }
        for conditional in [false, true] {
            for previous in Policy.Status.allCases {
                for child in Policy.Status.allCases {
                    let expected: Policy.Selection
                    if conditional {
                        switch child {
                        case .violated, .unavailable: expected = .stop
                        case .satisfied: expected = .replace
                        case .vacuous where previous == .none: expected = .replace
                        default: expected = .keep
                        }
                    } else {
                        switch child {
                        case .violated: expected = .stop
                        case .unavailable: expected = .replace
                        case .vacuous where previous == .none: expected = .replace
                        default: expected = .keep
                        }
                    }
                    #expect(Policy.select(previous: previous, child: child, conditional: conditional) == expected)
                }
            }
        }
        #expect(Policy.lassoShape(.eventually) == .negativeThroughout)
        #expect(Policy.lassoShape(.alwaysEventually) == .negativeCycle)
        #expect(Policy.lassoShape(.eventuallyAlways) == .visitsNegative)
        #expect(Policy.lassoShape(.leadsTo) == .afterTrigger)
        #expect(Policy.lassoShape(.eventuallyIfEver) == .triggeredThroughout)
    }

    @Test("Graph diagnostics and missing temporal proof preserve evidence precedence")
    func evidencePrecedence() {
        for complete in [false, true] {
            for initials in [false, true] {
                for topology in [false, true] {
                    for actions in [false, true] {
                        let expected: Policy.GraphFailure
                        if !complete { expected = .incomplete }
                        else if !initials { expected = .initials }
                        else if !topology { expected = .topology }
                        else if !actions { expected = .actions }
                        else { expected = .none }
                        #expect(Policy.graphFailure(complete: complete, initials: initials, topology: topology, actions: actions) == expected)
                    }
                }
            }
        }
        for traversal in [false, true] {
            for view in [false, true] {
                for fingerprint in [false, true] {
                    let miss: Evidence.MissingGoal = view ? .view : (traversal || fingerprint ? .traversal : .unreachable)
                    #expect(Evidence.missingGoal(traversal: traversal, view: view, fingerprint: fingerprint) == miss)
                    for boundary in [false, true] {
                        let request: Evidence.Request = switch (traversal, boundary) {
                        case (false, false): .evaluate
                        case (false, true): .safetyOnly
                        case (true, false): .unavailable
                        case (true, true): .preserveBoundary
                        }
                        #expect(Evidence.request(traversal: traversal, hasBoundary: boundary) == request)
                        for positive in [false, true] {
                            for length in [0, 3, 5] {
                                let expected: Evidence.Decision
                                if boundary && (length == 0 || length > 3) { expected = .retainBoundary }
                                else if positive && view { expected = .viewOmitted }
                                else if positive && fingerprint { expected = .fingerprintOmitted }
                                else { expected = .retainResult }
                                #expect(Evidence.decision(hasBoundary: boundary, boundaryLength: 3, hasRetainedSafety: length != 0,
                                    retainedLength: length, satisfiedOrVacuous: positive, view: view, fingerprint: fingerprint) == expected)
                            }
                        }
                    }
                }
            }
        }
    }

    @Test("The model checks each kind's decisions against independent claims and rejects a corrupted result")
    func checksPolicyClaims() throws {
        for kind in Policy.Kind.allCases {
            let config = Policy.Configuration(kind: kind, safetyPrefixes: false, fairnessAvailable: false,
                complete: true, initialsValid: false, topologyValid: false, actionsValid: false,
                previous: .vacuous, child: .unavailable, hasBehavior: false, hasWitness: true,
                rootsExist: true, fairnessEmpty: false)
            let report = try CheckRequest<Policy.Machine>("policy", configuration: config,
                checking: Set(Policy.Machine.Property.allCases)).checkReport(maximumStates: 10)
            guard case .exhausted(let reached) = report.outcome else { Issue.record("\(report)"); continue }
            #expect(reached.temporalResults[.terminates]?.status == .satisfied)
            var machine = try Policy.Machine.makeMachine(configuration: config)
            try machine.step(.decide)
            var broken = machine.state
            broken.result = .satisfied
            let corrupted = Policy.Machine._machineForRefinement(broken, configuration: config)
            #expect(try corrupted.violatedInvariants(checking: [.concreteWitnessIsDecisive], atLevel: 1) == [.concreteWitnessIsDecisive])
        }
        let config = Evidence.Configuration(traversal: false, viewOmitted: true, fingerprintOmitted: true,
            hasBoundary: false, boundaryLength: 0, hasRetainedSafety: false, retainedLength: 0,
            satisfiedOrVacuous: true, requiresIdentity: true, identityAvailable: false)
        let report = try CheckRequest<Evidence.Machine>("evidence", configuration: config,
            checking: Set(Evidence.Machine.Property.allCases)).checkReport(maximumStates: 10)
        guard case .exhausted(let reached) = report.outcome else { Issue.record("\(report)"); return }
        #expect(reached.temporalResults[.terminates]?.status == .satisfied)
        var machine = try Evidence.Machine.makeMachine(configuration: config)
        try machine.step(.decide)
        var broken = machine.state
        broken.decision = .retainResult
        let corrupted = Evidence.Machine._machineForRefinement(broken, configuration: config)
        #expect(try corrupted.violatedInvariants(checking: [.omittedSnapshotsWithholdProof], atLevel: 1) == [.omittedSnapshotsWithholdProof])
    }

    @Test("TLC agrees with the temporal policy and retained-graph evidence machines", .enabled(if: pinnedTLCIsInstalled))
    func checksPoliciesWithTLC() throws {
        typealias FormalPolicy = SwiftTLAEngineModels.TemporalPolicy
        typealias FormalEvidence = SwiftTLAEngineModels.TemporalEvidence
        let policy = CheckRequest<FormalPolicy.Machine>("temporalPolicy", configuration: .init(
            kind: .leadsTo, safetyPrefixes: false, fairnessAvailable: true, complete: true,
            initialsValid: true, topologyValid: true, actionsValid: true, previous: .vacuous, child: .unavailable,
            hasBehavior: true, hasWitness: false, rootsExist: true, fairnessEmpty: false),
            checking: Set(FormalPolicy.Machine.Property.allCases), deadlock: nil)
        try compareEngineWithTLC(policy, declaration: "TemporalPolicy", id: "temporal-policy")
        let evidence = CheckRequest<FormalEvidence.Machine>("temporalEvidence", configuration: .init(traversal: false,
            viewOmitted: true, fingerprintOmitted: false, hasBoundary: true, boundaryLength: 3, hasRetainedSafety: true,
            retainedLength: 2, satisfiedOrVacuous: false, requiresIdentity: true, identityAvailable: true),
            checking: Set(FormalEvidence.Machine.Property.allCases), deadlock: nil)
        try compareEngineWithTLC(evidence, declaration: "TemporalEvidence", id: "temporal-evidence")
    }
}
