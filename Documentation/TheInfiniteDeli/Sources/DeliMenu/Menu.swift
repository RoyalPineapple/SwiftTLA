import SwiftTLA
import SwiftTLADeclarations

@TLAShared
public enum MenuItem: String, CaseIterable, Hashable, Sendable, FormalCollectionElement {
    case blt, grilledCheese, reuben, hotDog
}
