import SwiftTLA
import SwiftTLADeclarations

// Systems/LibraryDesk

@TLAShared
public enum Reader: Int, CaseIterable, Hashable, Sendable, FormalCollectionElement {
    case ann = 1, bob
}

@TLAShared
public enum Book: String, CaseIterable, Hashable, Sendable, FormalCollectionElement {
    case atlas, novel
}
