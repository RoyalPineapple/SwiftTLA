import SwiftTLA
import SwiftTLAMacros

/// Both Bool answers are consumed at this call, producing separate equal transitions.
@TLAModel
struct DuplicatePoll {
    protocol Probe: Sendable { func sample() async -> Bool }

    @Service @Fair var probe: any Probe
    private(set) var marks = 0

    @Action mutating func clear() throws {
        try #when(marks > 0)
        marks = 0
    }

    @Process private mutating func run() async throws {
        while true {
            // The caller deliberately ignores the answer on either arm.
            if await probe.sample() {}
        }
    }

    @Temporal var eventuallyMarked: TemporalProperty { .eventually(marks == 1) }
}

/// The same service method is pending at two sites. A reply to the second
/// site can't keep the first site waiting forever.
@TLAModel
struct IndependentReplies {
    protocol Gate: Sendable { func wait() async }
    @Service @Fair var gate: any Gate
    private(set) var finished = false

    @Process private mutating func once() async throws {
        await gate.wait()
        try await finish()
    }

    @Process private mutating func again() async throws {
        while true { await gate.wait() }
    }

    @Step private mutating func finish() { finished = true }
    @Temporal var eventuallyDone: TemporalProperty { .eventually(finished) }
}

/// An unrelated change cannot replace the promised reply.
@TLAModel
struct ReplyWithNoise {
    protocol Gate: Sendable { func wait() async }
    @Service @Fair var gate: any Gate
    private(set) var finished = false
    private(set) var noisy = false

    @Action mutating func toggle() { noisy = !noisy }

    @Process private mutating func once() async throws {
        await gate.wait()
        try await finish()
    }

    @Step private mutating func finish() { finished = true }
    @Temporal var eventuallyDone: TemporalProperty { .eventually(finished) }
}

/// Every concrete continuation is cut. Raw enabledness still excludes an
/// infinite implicit stutter while the service is pending.
@TLAModel
struct ReplyActionBoundary {
    protocol Gate: Sendable { func wait() async }
    @Service @Fair var gate: any Gate
    private(set) var finished = false

    @Process private mutating func once() async throws {
        await gate.wait()
        try await finish()
    }

    @Step private mutating func finish() { finished = true }
    @ActionConstraint func onlyFinish(next: Self) -> Bool { next.finished }
    @Temporal var eventuallyDone: TemporalProperty { .eventually(finished) }
}

/// Exclude the successful endpoint. The retained false replies still form a
/// fair cycle, so an excluded finish cannot establish the temporal property.
@TLAModel
struct ReplyStateBoundary {
    protocol Probe: Sendable { func ready() async -> Bool }
    @Service @Fair var probe: any Probe
    private(set) var finished = false

    @Process private mutating func run() async throws {
        while true {
            if await probe.ready() {
                try await finish()
            }
        }
    }

    @Step private mutating func finish() { finished = true }
    @Constraint var onlyWaiting: Bool { !finished }
    @Temporal var eventuallyDone: TemporalProperty { .eventually(finished) }
}

/// Startup commits a service request but its sibling never allows this run to settle.
@TLAModel
struct UnsettledGateway {
    protocol Gate: Sendable { func wait() async }

    @Service @Fair var gate: any Gate
    private(set) var finished = false
    private(set) var noisy = false

    @Action mutating func toggle() { noisy = !noisy }

    @Process private mutating func once() async throws {
        await gate.wait()
        try await finish()
    }

    @Step private mutating func finish() { finished = true }

    @Process private static func churn() async throws {
        while true { try await tick() }
    }

    @Step private mutating func tick() { noisy = !noisy }
}
