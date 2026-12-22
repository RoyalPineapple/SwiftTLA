import SwiftTLA
import SwiftTLADeclarations

@TLAShared
public enum MenuItem: String, CaseIterable, Hashable, Sendable, FormalCollectionElement {
    case blt, grilledCheese, reuben, hotDog
}

@TLAShared
public struct Ticket: Hashable, Sendable, FormalCollectionElement {
    public let number: Int
    public let item: MenuItem
}

@TLAShared
public struct Receipt: Hashable, Sendable, FormalCollectionElement {
    public let number: Int
    public let item: MenuItem
}

@TLAShared
public struct Sandwich: Hashable, Sendable, FormalCollectionElement {
    public let number: Int
    public let item: MenuItem
}
