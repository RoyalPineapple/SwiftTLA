import SwiftTLA
import SwiftTLADeclarations

// Shared declarations in their own module, as a model plugin links them (`@TLAModelPlugin(SharedPhase.self, ...)`).
// SharedDeclarationTests compiles models that name them with the same linked list.

@TLAShared
public enum SharedPhase: String, CaseIterable, Sendable, FormalCollectionElement {
    case idle, busy = "Busy"
}

@TLAShared
public struct SharedTicket: Sendable, Hashable, FormalCollectionElement {
    public let owner: SharedPhase
    public let count: Int
}
