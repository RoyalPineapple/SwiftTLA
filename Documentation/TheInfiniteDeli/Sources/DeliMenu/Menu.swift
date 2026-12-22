import SwiftTLA
import SwiftTLADeclarations

@TLAShared
public enum MenuItem: String, CaseIterable, Hashable, Sendable, FormalCollectionElement {
    case blt, grilledCheese, reuben, hotDog
}

@TLAShared
public enum Buzzer: Int, CaseIterable, Hashable, Sendable, FormalCollectionElement {
    case one = 1, two, three, four, five
}
