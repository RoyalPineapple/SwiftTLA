import SwiftTLA
import SwiftTLADeclarations

// Systems/Thermostat

@TLAShared
public enum Level: String, CaseIterable, Hashable, Sendable, FormalCollectionElement {
    case low, high
}
