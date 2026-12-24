import SwiftTLA
import SwiftTLADeclarations

// Systems/ParkingLot

@TLAShared
public enum Car: String, CaseIterable, Hashable, Sendable, FormalCollectionElement {
    case red, blue, green
}

@TLAShared
public enum Bay: String, CaseIterable, Hashable, Sendable, FormalCollectionElement {
    case a, b
}
