import SwiftTLA
import SwiftTLAMacros

/// Returning the first result cannot answer the caller's next request, even
/// when it reuses the same instruction and the same method arguments.
@TLAModel
struct ReusedReplySite {
    protocol Gate: Sendable { func signal() async }
    @Service @Fair var gate: any Gate
    private(set) var marks = 0

    @Process private mutating func run() async throws {
        while true {
            await gate.signal()
            try await advance()
        }
    }

    @Step private mutating func advance() {
        marks = marks == 0 ? 1 : 2
    }

    @Temporal var twice: TemporalProperty { .eventually(marks == 2) }
}

/// Exactly one possible reply, and it always returns the caller to its wait.
/// An authored input that would undo success is disabled from the start.
@TLAModel
struct OneAnswerPoll {
    protocol Gate: Sendable { func wait() async }
    @Service @Fair var gate: any Gate
    private(set) var done = false

    @Action mutating func reset() throws {
        try #when(done)
        done = false
    }

    @Process private mutating func run() async throws {
        while true { await gate.wait() }
    }

    @Temporal var advances: TemporalProperty { .eventually(done) }
}

/// A terminal successful or busy answer is progress for the same request.
/// Requiring both success and failure would leave no fair behavior.
@TLAModel
struct ReturningOrFailing {
    protocol Gate: Sendable { func finish() async throws(Failure) }
    enum Failure: Error, Hashable, Sendable, CaseIterable { case busy }

    @Service @Fair var gate: any Gate
    private(set) var ok = false
    private(set) var failed = false

    @Process private mutating func run() async throws {
        do {
            try await gate.finish()
        } catch {
            try await refused()
            return
        }
        try await succeeded()
    }

    @Step private mutating func refused() { failed = true }
    @Step private mutating func succeeded() { ok = true }
    @Reachable var sawSuccess: Bool { ok }
    @Reachable var sawFailure: Bool { failed }
    @Temporal var resolved: TemporalProperty { .eventually(ok || failed) }
}

/// The same request, without a fairness promise. Its only physical
/// reply advances control, so a failed lasso must use implicit stutter.
@TLAModel
struct UnpromisedPoll {
    protocol Probe: Sendable { func signal() async }
    @Service var probe: any Probe
    private(set) var marked = false

    @Process private mutating func run() async throws {
        await probe.signal()
        try await mark()
    }

    @Step private mutating func mark() { marked = true }
    @Temporal var eventuallyMarked: TemporalProperty { .eventually(marked) }
}
