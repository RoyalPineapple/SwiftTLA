@testable import SwiftTLA
import Testing

struct AdmissionPolicyModelTests {
    @Test("The engine preserves distinct view and exact-state admission paths and checks the first decisive result")
    func matchesOriginalAdmissionRules() throws {
        let flags = [false, true]
        for view in flags {
            for permitted in flags {
                #expect(AdmissionPolicy.successorBeforeIdentity(permitted: permitted, view: view)
                    == (!permitted ? .actionBoundary : view ? .stateConstraint : .lookup))
                for admitted in flags {
                    for known in flags {
                        #expect(AdmissionPolicy.identityBeforeInitialClaims(view: view) == view)
                        #expect(AdmissionPolicy.initialClaimsRequired(view: view, admitted: admitted, known: known)
                            == (!view || !admitted || !known))
                        #expect(AdmissionPolicy.canAdmitIdentity(admitted: admitted, known: known) == (admitted && !known))
                        for collision in flags {
                            let expected: AdmissionPolicy.AfterIdentity
                            if known && (!collision || view) {
                                expected = collision ? .probeAndRetain : .retain
                            } else { expected = .inspect }
                            #expect(AdmissionPolicy.successorAfterIdentity(view: view, known: known, collision: collision) == expected)
                            var claims: [AdmissionPolicy.Claim] = [.reachability, .invariant]
                            if !admitted || !permitted || collision { claims.append(.temporal) }
                            #expect(AdmissionPolicy.exhaustiveClaims(excluded: !admitted || !permitted, collision: collision) == claims)
                        }
                    }
                }
            }
        }
        for failed in flags {
            for reached in flags {
                for stopOnViolation in flags {
                    for stopOnReachability in flags {
                        let expected: AdmissionPolicy.Finding
                        if failed && stopOnViolation { expected = .violation }
                        else if reached && stopOnReachability { expected = .reachability }
                        else { expected = .keepGoing }
                        #expect(AdmissionPolicy.decisiveFinding(failed: failed, reached: reached,
                            stopOnViolation: stopOnViolation, stopOnReachability: stopOnReachability) == expected)
                    }
                }
            }
            for permitted in flags {
                #expect(AdmissionPolicy.sampledAfterClaims(failed: failed, permitted: permitted)
                    == (failed ? .violation : permitted ? .stateConstraint : .actionBoundary))
            }
        }
        #expect(AdmissionPolicy.sampledClaims() == [.invariant, .temporal])
    }

    @Test("Fingerprints require an unrestricted generated identity on a 64-bit platform")
    func identityModeIsCompatible() {
        for view in [false, true] {
            for generated in [false, true] {
                for word64 in [false, true] {
                    for requestedExact in [false, true] {
                        #expect(AdmissionPolicy.usesFingerprint(view: view, generated: generated, word64: word64,
                            requestedExact: requestedExact) == (!view && generated && word64 && !requestedExact))
                    }
                }
            }
        }
    }

    @Test("Concrete candidate decisions maintain their model claims and terminate", arguments: [false, true])
    func checksCandidateDecisions(view: Bool) throws {
        let config = AdmissionPolicy.Configuration(usesView: view, actionPermitted: view, stateAdmitted: view,
            knownIdentity: view, redirected: view, failed: true, reached: true, stopOnViolation: true,
            stopOnReachability: true, generated: true, word64: true, requestedExact: false)
        let report = try AdmissionPolicy.Machine.ValidationScenario.run("admission", configuration: config,
            checking: Set(AdmissionPolicy.Machine.Property.allCases), deadlock: nil).checkReport(maximumStates: 20)
        guard case .exhausted(let graph) = report.outcome else { Issue.record("Admission verification failed: \(report)"); return }
        #expect(graph.temporalResults[.terminates]?.status == .satisfied)
    }

    @Test("The model claims reject changed decision precedence and a missing concrete view probe")
    func rejectsCorruptedCandidateDecision() throws {
        let config = AdmissionPolicy.Configuration(usesView: true, actionPermitted: true, stateAdmitted: true,
            knownIdentity: true, redirected: true, failed: true, reached: true, stopOnViolation: true,
            stopOnReachability: true, generated: true, word64: true, requestedExact: false)
        var model = try AdmissionPolicy.Machine.makeMachine(configuration: config)
        try model.step(.decide)
        var wrongFinding = model.state
        wrongFinding.finding = .reachability
        let finding = AdmissionPolicy.Machine._machineForRefinement(wrongFinding, configuration: config)
        #expect(try finding.violatedInvariants(checking: [.violationPrecedesReachability], atLevel: 1) == [.violationPrecedesReachability])
        var wrongRedirect = model.state
        wrongRedirect.afterIdentity = .retain
        let redirect = AdmissionPolicy.Machine._machineForRefinement(wrongRedirect, configuration: config)
        #expect(try redirect.violatedInvariants(checking: [.knownViewCollisionOnlyProbes], atLevel: 1) == [.knownViewCollisionOnlyProbes])
    }

}
