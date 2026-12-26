import SwiftTLA

// Models in this target that no read has judged: the macro cannot read them alone (each holds members or uses a type
// from another file), and this target does not run the gate plugin, which reads the whole module. Without this list
// they would not build. Each moves to a target the plugin reads, and then leaves this file. Add nothing to it.
extension SwiftTLAGateRecord {
    static var _judged_SwiftTLATestingTests_BypassHelper: Bool { true }
    static var _judged_SwiftTLATestingTests_BypassHub: Bool { true }
    static var _judged_SwiftTLATestingTests_BypassInner: Bool { true }
    static var _judged_SwiftTLATestingTests_BypassOuter: Bool { true }
    static var _judged_SwiftTLATestingTests_BypassReachable: Bool { true }
    static var _judged_SwiftTLATestingTests_BypassSpellings: Bool { true }
    static var _judged_SwiftTLATestingTests_UnrecordedArrivingHolder: Bool { true }
    static var _judged_SwiftTLATestingTests_UnrecordedCopiesHolder: Bool { true }
    static var _judged_SwiftTLATestingTests_UnrecordedHolder: Bool { true }
    static var _judged_SwiftTLATestingTests_UnrecordedLinkedHolder: Bool { true }
}

extension SwiftTLAGateRecord {
    /// The same models, by name. No gate counted what their steps send on their links, so each takes the compiler's
    /// stand-in count of its send sites (`SwiftBackend.standInMostSends`) until it moves. A model missing from this list
    /// and from the plugin's record has no count, and its first step stops.
    var _knownGateGaps_SwiftTLATestingTests: [String] {
        [
            "BypassHelper",
            "BypassHub",
            "BypassInner",
            "BypassOuter",
            "BypassReachable",
            "BypassSpellings",
            "UnrecordedArrivingHolder",
            "UnrecordedCopiesHolder",
            "UnrecordedHolder",
            "UnrecordedLinkedHolder"
        ]
    }
}
