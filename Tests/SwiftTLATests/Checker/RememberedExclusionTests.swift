import SwiftTLA
import Testing

struct RememberedExclusionTests {
    private typealias Machine = RememberedExclusionGrid.Machine

    private func run(_ comparison: NativeStateComparison, capturingIdentityEvidence: Bool = false) throws
        -> MachineValidationSummary<Machine.Property> {
        var checks = ModelChecks<Machine.Property>(properties: [.bounded], checkDeadlock: false, stateComparison: comparison)
        checks.capturesIdentityEvidence = capturingIdentityEvidence
        return try MachineValidator.run(initialMachines: [Machine.makeMachine()], maximumStates: 100, checking: checks,
                                        stopOnViolation: false) { _ in }
    }

    @Test("A fingerprint search keeps fingerprints, not whole states, for the states a constraint turned away")
    func fingerprintSearchKeepsFingerprints() throws {
        let summary = try run(.fingerprint64)
        #expect(summary.stateComparison == .fingerprint64)
        #expect(summary.states == 6)
        #expect(summary.violatedInvariants.isEmpty)
        #expect(summary.rememberedExclusions.wholeStates == 0)
        #expect(summary.rememberedExclusions.fingerprints == 4)
    }

    @Test("An exact search keeps the turned-away states whole, so it never skips one by a collision")
    func exactSearchKeepsWholeStates() throws {
        let summary = try run(.exact)
        #expect(summary.stateComparison == .exact)
        #expect(summary.states == 6)
        #expect(summary.rememberedExclusions.wholeStates == 4)
        #expect(summary.rememberedExclusions.fingerprints == 0)
    }

    @Test("A fingerprint search that detects every collision keeps the turned-away states whole, so none goes unnoticed")
    func collisionDetectingSearchKeepsWholeStates() throws {
        let summary = try run(.fingerprint64, capturingIdentityEvidence: true)
        #expect(summary.stateComparison == .fingerprint64)
        #expect(summary.fingerprintOmittedSnapshots == false)
        #expect(summary.rememberedExclusions.wholeStates == 4)
        #expect(summary.rememberedExclusions.fingerprints == 0)
    }
}
