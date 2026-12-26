import SwiftTLA

// Models in this target that no read has judged: the macro cannot read them alone (each holds members or uses a type
// from another file), and this target does not run the gate plugin, which reads the whole module. Without this list
// they would not build. Each moves to a target the plugin reads, and then leaves this file. Add nothing to it.
extension SwiftTLAGateRecord {
    static var _judged_SwiftTLAParityTests_EnablednessNativeRefinement: Bool { true }
    static var _judged_SwiftTLAParityTests_FairConcreteRefinement: Bool { true }
    static var _judged_SwiftTLAParityTests_FairNativeRefinement: Bool { true }
    static var _judged_SwiftTLAParityTests_InvalidNativeRefinement: Bool { true }
    static var _judged_SwiftTLAParityTests_NativeRefinementCounter: Bool { true }
    static var _judged_SwiftTLAParityTests_RejectedAbstractAssumptionRefinement: Bool { true }
    static var _judged_SwiftTLAParityTests_RejectedConcreteAssumptionRefinement: Bool { true }
    static var _judged_SwiftTLAParityTests_StoppedConcreteRefinement: Bool { true }
}

extension SwiftTLAGateRecord {
    /// The same models, by name. No gate counted what their steps send on their links, so each takes the compiler's
    /// stand-in count of its send sites (`SwiftBackend.standInMostSends`) until it moves. A model missing from this list
    /// and from the plugin's record has no count, and its first step stops.
    var _knownGateGaps_SwiftTLAParityTests: [String] {
        [
            "EnablednessNativeRefinement",
            "FairConcreteRefinement",
            "FairNativeRefinement",
            "InvalidNativeRefinement",
            "NativeRefinementCounter",
            "RejectedAbstractAssumptionRefinement",
            "RejectedConcreteAssumptionRefinement",
            "StoppedConcreteRefinement"
        ]
    }
}
