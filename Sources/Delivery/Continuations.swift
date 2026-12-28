import SwiftTLA
import SwiftTLAMacros

/// Saved calls for a forwarding receiver. One frame per outstanding wait,
/// keyed by the downstream endpoint and ticket, never by the latest caller.
@TLAModel
public struct Continuations<Value: Sendable> {
    public struct Frame: Hashable, Sendable {
        public let upstream: LeasePool.Call
        public let downstream: LeasePool.Call
    }

    /// The authored value may itself be a success or a modeled failure.
    public struct Completion: Sendable {
        public let request: LeasePool.Call
        public let value: Value
    }

    public let capacity: Int
    public private(set) var waiting: [Frame] = []
    public private(set) var ready: [Completion] = []

    public init(capacity: Int) {
        self.capacity = capacity
    }

    /// Capture the input's reply route before the enclosing turn posts the
    /// downstream request and removes its own head.
    @Action public mutating func suspend(_ upstream: LeasePool.Call, awaiting downstream: LeasePool.Call) throws(Refusal) {
        try #when(waiting.count + ready.count < capacity, "no continuation slot")
        try #when(!waiting.contains { frame in
            frame.upstream.address == upstream.address || frame.downstream.address == downstream.address
        }, "duplicate continuation")
        try #when(!ready.contains { item in item.request.address == upstream.address }, "already completed")
        waiting.append(Frame(upstream: upstream, downstream: downstream))
    }

    /// The service may respond in either order. The saved completion now
    /// holds the original lease, even with no request left in either inbox.
    @Action public mutating func receive(_ downstream: LeasePool.Call, value: Value) {
        let matches = waiting.filter { frame in frame.downstream == downstream }
        assert(matches.count == 1)
        ready.append(Completion(request: matches[0].upstream, value: value))
        waiting = waiting.filter { frame in frame.downstream != downstream }
    }

    /// The owner first admits publication to the physical outbox. Taking a
    /// completion consumes only the saved frame, never a second request.
    @Action public mutating func resume(_ upstream: LeasePool.Call) throws(Refusal) -> Completion {
        let matches = ready.filter { item in item.request == upstream }
        try #when(!matches.isEmpty, "no completed call")
        ready = ready.filter { item in item.request != upstream }
        return matches[0]
    }

    @Invariant var bounded: Bool { waiting.count + ready.count <= capacity }
}
