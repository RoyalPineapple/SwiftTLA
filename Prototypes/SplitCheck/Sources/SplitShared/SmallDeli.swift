import SwiftTLA
import SwiftTLADeclarations

// Systems/SmallDeli

@TLAShared
public enum MenuItem: String, CaseIterable, Hashable, Sendable, FormalCollectionElement {
    case blt, reuben
}

@TLAShared
public enum Buzzer: Int, CaseIterable, Hashable, Sendable, FormalCollectionElement {
    case one = 1, two, three
}
