import ProbeKit

/// The German protocol's cache line state, declared ONCE for the abstract and the refining model.
@TLAShared
public enum CacheState: String, CaseIterable, Hashable, Sendable {
    case invalid = "I", shared = "S", exclusive = "E"
}

/// A node identity with one field, declared once.
@TLAShared
public struct Node: Hashable, Sendable {
    public let id: Int
    public init(id: Int) { self.id = id }
}
