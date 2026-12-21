import SwiftTLA
import SwiftTLAMacros

/// Two independently valid child states can disagree about a review.
@TLAModel
struct ReviewOwner {
    @TLAModel
    struct Inspection {
        enum Phase: String, CaseIterable, Sendable {
            case idle, reachability, invariant, temporal
        }

        fileprivate(set) var phase: Phase = .idle
        fileprivate(set) var probe = false

        @Action mutating func begin() { phase = .reachability }
        @Action mutating func probeEarly() { phase = .temporal }

        @Invariant var probeWasRequested: Bool { phase != .temporal || probe }
    }

    @TLAModel
    struct Resolution {
        fileprivate(set) var pending = false
        fileprivate(set) var finished = false

        @Action mutating func start() { pending = true }
        @Invariant var pendingIsUnfinished: Bool { !pending || !finished }
    }

    @Owned private(set) var inspection = Inspection()
    @Owned private(set) var resolution = Resolution()

    @Action mutating func begin() {
        resolution.start()
        inspection.begin()
    }

    @Action mutating func probeEarly() {
        inspection.probeEarly()
    }

    @TLAName("ConsistentReview")
    @Invariant var exactlyOneReview: Bool { resolution.pending == (inspection.phase != .idle) }
    @Invariant var activeNeedsResolution: Bool { inspection.phase == .idle || resolution.pending }
    @TLAName("ReviewHasStarted")
    @Invariant var `continue`: Bool { !resolution.pending || inspection.phase != .idle }
    @Reachable var reviewing: Bool { resolution.pending }
}

@Outputs enum Confirmation: Hashable, Sendable { case confirmed }

@TLAModel(outputs: Confirmation.self)
struct ReplyingDevice {
    private(set) var received = false

    @Action mutating func accept() {
        received = true
        outputs.confirmed()
    }
}

@TLAModel
struct ReplyOwner {
    @Linked var device = ReplyingDevice()
    private(set) var sent = false
    private(set) var confirmed = false

    @Action mutating func send() throws {
        try #when(!sent)
        sent = true
        try $device.send(.accept)
    }

    @Outputs(of: \Self.$device)
    private mutating func receive(_ output: Confirmation) {
        switch output {
        case .confirmed: confirmed = true
        }
    }

    @Invariant private var recordedSend: Bool { sent || !confirmed }
    @Invariant var awaitingReply: Bool { sent && !confirmed }
    @Invariant var replyRequiresSend: Bool { !confirmed || sent }
}
