import SwiftTLA
import SwiftTLAMacros

/// The order of the observations for one arrival. An excluded or redirected arrival still
/// needs a temporal safety probe. A request has exactly one matching reply.
@TLAModel
struct ClaimInspection {
    @Outputs enum Output: Hashable, Sendable {
        case reachability, invariants, temporal
        case complete(reached: Bool, failed: Bool)
    }

    enum Phase: String, Sendable, CaseIterable {
        case idle, reachability, invariant, temporal
    }

    private(set) var phase: Phase = .idle
    private(set) var probe = false
    private(set) var reached = false
    private(set) var failed = false
    /// The temporal safety probe ran for this arrival.
    private(set) var probeRan = false

    @Action mutating func begin(@In([false, true]) excluded: Bool, @In([false, true]) redirected: Bool) throws {
        try #when(phase == .idle)
        phase = .reachability
        probe = AdmissionRules.temporalProbeRequired(excluded: excluded, collision: redirected)
        reached = false
        failed = false
        probeRan = false
        outputs.reachability()
    }

    @Action mutating func goal(@In([false, true]) found: Bool) throws {
        try #when(phase == .reachability)
        reached = found
        phase = .invariant
        outputs.invariants()
    }

    @Action mutating func safety(@In([false, true]) violation: Bool) throws {
        try #when(phase == .invariant)
        failed = violation
        if probe {
            phase = .temporal
            outputs.temporal()
        } else {
            phase = .idle
            outputs.complete(reached: reached, failed: failed)
        }
    }

    @Action mutating func probed(@In([false, true]) violation: Bool) throws {
        try #when(phase == .temporal)
        probeRan = true
        failed = failed || violation
        phase = .idle
        outputs.complete(reached: reached, failed: failed)
    }

    @Invariant var probeWasRequested: Bool { phase != .temporal || probe }
    /// A finished arrival that needed the probe got it.
    @Invariant var requiredProbeRan: Bool { phase != .idle || !probe || probeRan }
    @Invariant var noEarlyFailure: Bool { phase == .idle || phase == .temporal || !failed }
}
