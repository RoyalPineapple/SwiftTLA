import SwiftTLA
import SwiftTLADeclarations

@TLAShared
public enum SharedPhase: String, CaseIterable, Sendable, FormalCollectionElement {
    case available = "Ready"
    case occupied = "Engaged"
}
