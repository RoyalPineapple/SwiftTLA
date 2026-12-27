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

/// A shared enum that says it is a finite domain and writes its own values, some constants and some strings, as the
/// German protocol's `Node` does. It compiles only if the macro states the value conformance Swift leaves to it.
@TLAShared
public enum SharedMixedNode: String, CaseIterable, FiniteTLAValueDomain {
    case first, second = "second_OF_NODE"
    public static let finiteValues = allCases
    public static var defaultValue: Self { .first }
    public var tlaValue: TLAValue {
        switch self {
        case .first: .constant(rawValue)
        case .second: .string(rawValue)
        }
    }
}
