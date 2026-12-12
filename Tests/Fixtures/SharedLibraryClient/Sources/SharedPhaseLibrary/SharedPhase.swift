import SwiftTLA
import SwiftTLAMacros

@TLAShared
public enum SharedPhase: String, CaseIterable, Sendable, FormalCollectionElement {
    case available = "Ready"
    case occupied = "Engaged"
}
