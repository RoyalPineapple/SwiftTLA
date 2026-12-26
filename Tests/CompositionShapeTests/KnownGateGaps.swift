import SwiftTLA

// The shapes no read can judge yet: copies that hold members of their own. The gate refuses them ("A copy cannot hold
// members of its own"), and the macro cannot read them alone, so without this list they would not build. Each name
// here is a gap in the gate: "Support copies that hold other models" (PR 625) teaches the gate to read them, and then
// this file is deleted. Add nothing to it.
extension SwiftTLAGateRecord {
    static var _judged_CompositionShapeTests_P_WL_LC_NLN: Bool { true }
    static var _judged_CompositionShapeTests_P_WL_LC_NLS: Bool { true }
    static var _judged_CompositionShapeTests_P_WL_LC_NON: Bool { true }
    static var _judged_CompositionShapeTests_P_WL_LC_NOS: Bool { true }
    static var _judged_CompositionShapeTests_P_WL_LC_PLA: Bool { true }
    static var _judged_CompositionShapeTests_P_WL_LC_PLN: Bool { true }
    static var _judged_CompositionShapeTests_P_WL_LC_PLS: Bool { true }
    static var _judged_CompositionShapeTests_P_WL_LC_POA: Bool { true }
    static var _judged_CompositionShapeTests_P_WL_LC_PON: Bool { true }
    static var _judged_CompositionShapeTests_P_WL_LC_POS: Bool { true }
    static var _judged_CompositionShapeTests_P_WL_OC_NLN: Bool { true }
    static var _judged_CompositionShapeTests_P_WL_OC_NLS: Bool { true }
    static var _judged_CompositionShapeTests_P_WL_OC_NNS: Bool { true }
    static var _judged_CompositionShapeTests_P_WL_OC_NON: Bool { true }
    static var _judged_CompositionShapeTests_P_WL_OC_NOS: Bool { true }
    static var _judged_CompositionShapeTests_P_WL_OC_PLA: Bool { true }
    static var _judged_CompositionShapeTests_P_WL_OC_PLN: Bool { true }
    static var _judged_CompositionShapeTests_P_WL_OC_PLS: Bool { true }
    static var _judged_CompositionShapeTests_P_WL_OC_PNA: Bool { true }
    static var _judged_CompositionShapeTests_P_WL_OC_PNS: Bool { true }
    static var _judged_CompositionShapeTests_P_WL_OC_POA: Bool { true }
    static var _judged_CompositionShapeTests_P_WL_OC_PON: Bool { true }
    static var _judged_CompositionShapeTests_P_WL_OC_POS: Bool { true }
    static var _judged_CompositionShapeTests_P_WO_LC_NLN: Bool { true }
    static var _judged_CompositionShapeTests_P_WO_LC_NLS: Bool { true }
    static var _judged_CompositionShapeTests_P_WO_LC_NON: Bool { true }
    static var _judged_CompositionShapeTests_P_WO_LC_NOS: Bool { true }
    static var _judged_CompositionShapeTests_P_WO_LC_PLA: Bool { true }
    static var _judged_CompositionShapeTests_P_WO_LC_PLN: Bool { true }
    static var _judged_CompositionShapeTests_P_WO_LC_PLS: Bool { true }
    static var _judged_CompositionShapeTests_P_WO_LC_POA: Bool { true }
    static var _judged_CompositionShapeTests_P_WO_LC_PON: Bool { true }
    static var _judged_CompositionShapeTests_P_WO_LC_POS: Bool { true }
    static var _judged_CompositionShapeTests_P_WO_OC_NLN: Bool { true }
    static var _judged_CompositionShapeTests_P_WO_OC_NLS: Bool { true }
    static var _judged_CompositionShapeTests_P_WO_OC_NNS: Bool { true }
    static var _judged_CompositionShapeTests_P_WO_OC_NON: Bool { true }
    static var _judged_CompositionShapeTests_P_WO_OC_NOS: Bool { true }
    static var _judged_CompositionShapeTests_P_WO_OC_PLA: Bool { true }
    static var _judged_CompositionShapeTests_P_WO_OC_PLN: Bool { true }
    static var _judged_CompositionShapeTests_P_WO_OC_PLS: Bool { true }
    static var _judged_CompositionShapeTests_P_WO_OC_PNA: Bool { true }
    static var _judged_CompositionShapeTests_P_WO_OC_PNS: Bool { true }
    static var _judged_CompositionShapeTests_P_WO_OC_POA: Bool { true }
    static var _judged_CompositionShapeTests_P_WO_OC_PON: Bool { true }
    static var _judged_CompositionShapeTests_P_WO_OC_POS: Bool { true }
    static var _judged_CompositionShapeTests_T_LC_NLN: Bool { true }
    static var _judged_CompositionShapeTests_T_LC_NLS: Bool { true }
    static var _judged_CompositionShapeTests_T_LC_NON: Bool { true }
    static var _judged_CompositionShapeTests_T_LC_NOS: Bool { true }
    static var _judged_CompositionShapeTests_T_LC_PLA: Bool { true }
    static var _judged_CompositionShapeTests_T_LC_PLN: Bool { true }
    static var _judged_CompositionShapeTests_T_LC_PLS: Bool { true }
    static var _judged_CompositionShapeTests_T_LC_POA: Bool { true }
    static var _judged_CompositionShapeTests_T_LC_PON: Bool { true }
    static var _judged_CompositionShapeTests_T_LC_POS: Bool { true }
    static var _judged_CompositionShapeTests_T_OC_NLN: Bool { true }
    static var _judged_CompositionShapeTests_T_OC_NLS: Bool { true }
    static var _judged_CompositionShapeTests_T_OC_NNS: Bool { true }
    static var _judged_CompositionShapeTests_T_OC_NON: Bool { true }
    static var _judged_CompositionShapeTests_T_OC_NOS: Bool { true }
    static var _judged_CompositionShapeTests_T_OC_PLA: Bool { true }
    static var _judged_CompositionShapeTests_T_OC_PLN: Bool { true }
    static var _judged_CompositionShapeTests_T_OC_PLS: Bool { true }
    static var _judged_CompositionShapeTests_T_OC_PNA: Bool { true }
    static var _judged_CompositionShapeTests_T_OC_PNS: Bool { true }
    static var _judged_CompositionShapeTests_T_OC_POA: Bool { true }
    static var _judged_CompositionShapeTests_T_OC_PON: Bool { true }
    static var _judged_CompositionShapeTests_T_OC_POS: Bool { true }
    static var _judged_CompositionShapeTests_WL_LC_NLN: Bool { true }
    static var _judged_CompositionShapeTests_WL_LC_NLS: Bool { true }
    static var _judged_CompositionShapeTests_WL_LC_NON: Bool { true }
    static var _judged_CompositionShapeTests_WL_LC_NOS: Bool { true }
    static var _judged_CompositionShapeTests_WL_LC_PLA: Bool { true }
    static var _judged_CompositionShapeTests_WL_LC_PLN: Bool { true }
    static var _judged_CompositionShapeTests_WL_LC_PLS: Bool { true }
    static var _judged_CompositionShapeTests_WL_LC_POA: Bool { true }
    static var _judged_CompositionShapeTests_WL_LC_PON: Bool { true }
    static var _judged_CompositionShapeTests_WL_LC_POS: Bool { true }
    static var _judged_CompositionShapeTests_WL_OC_NLN: Bool { true }
    static var _judged_CompositionShapeTests_WL_OC_NLS: Bool { true }
    static var _judged_CompositionShapeTests_WL_OC_NNS: Bool { true }
    static var _judged_CompositionShapeTests_WL_OC_NON: Bool { true }
    static var _judged_CompositionShapeTests_WL_OC_NOS: Bool { true }
    static var _judged_CompositionShapeTests_WL_OC_PLA: Bool { true }
    static var _judged_CompositionShapeTests_WL_OC_PLN: Bool { true }
    static var _judged_CompositionShapeTests_WL_OC_PLS: Bool { true }
    static var _judged_CompositionShapeTests_WL_OC_PNA: Bool { true }
    static var _judged_CompositionShapeTests_WL_OC_PNS: Bool { true }
    static var _judged_CompositionShapeTests_WL_OC_POA: Bool { true }
    static var _judged_CompositionShapeTests_WL_OC_PON: Bool { true }
    static var _judged_CompositionShapeTests_WL_OC_POS: Bool { true }
    static var _judged_CompositionShapeTests_WO_LC_NLN: Bool { true }
    static var _judged_CompositionShapeTests_WO_LC_NLS: Bool { true }
    static var _judged_CompositionShapeTests_WO_LC_NON: Bool { true }
    static var _judged_CompositionShapeTests_WO_LC_NOS: Bool { true }
    static var _judged_CompositionShapeTests_WO_LC_PLA: Bool { true }
    static var _judged_CompositionShapeTests_WO_LC_PLN: Bool { true }
    static var _judged_CompositionShapeTests_WO_LC_PLS: Bool { true }
    static var _judged_CompositionShapeTests_WO_LC_POA: Bool { true }
    static var _judged_CompositionShapeTests_WO_LC_PON: Bool { true }
    static var _judged_CompositionShapeTests_WO_LC_POS: Bool { true }
    static var _judged_CompositionShapeTests_WO_OC_NLN: Bool { true }
    static var _judged_CompositionShapeTests_WO_OC_NLS: Bool { true }
    static var _judged_CompositionShapeTests_WO_OC_NNS: Bool { true }
    static var _judged_CompositionShapeTests_WO_OC_NON: Bool { true }
    static var _judged_CompositionShapeTests_WO_OC_NOS: Bool { true }
    static var _judged_CompositionShapeTests_WO_OC_PLA: Bool { true }
    static var _judged_CompositionShapeTests_WO_OC_PLN: Bool { true }
    static var _judged_CompositionShapeTests_WO_OC_PLS: Bool { true }
    static var _judged_CompositionShapeTests_WO_OC_PNA: Bool { true }
    static var _judged_CompositionShapeTests_WO_OC_PNS: Bool { true }
    static var _judged_CompositionShapeTests_WO_OC_POA: Bool { true }
    static var _judged_CompositionShapeTests_WO_OC_PON: Bool { true }
    static var _judged_CompositionShapeTests_WO_OC_POS: Bool { true }
}

extension SwiftTLAGateRecord {
    /// The same models, by name. No gate counted what their steps send on their links, so each takes the compiler's
    /// stand-in count of its send sites (`SwiftBackend.standInMostSends`) until it moves. A model missing from this list
    /// and from the plugin's record has no count, and its first step stops.
    var _knownGateGaps_CompositionShapeTests: [String] {
        [
            "P_WL_LC_NLN",
            "P_WL_LC_NLS",
            "P_WL_LC_NON",
            "P_WL_LC_NOS",
            "P_WL_LC_PLA",
            "P_WL_LC_PLN",
            "P_WL_LC_PLS",
            "P_WL_LC_POA",
            "P_WL_LC_PON",
            "P_WL_LC_POS",
            "P_WL_OC_NLN",
            "P_WL_OC_NLS",
            "P_WL_OC_NNS",
            "P_WL_OC_NON",
            "P_WL_OC_NOS",
            "P_WL_OC_PLA",
            "P_WL_OC_PLN",
            "P_WL_OC_PLS",
            "P_WL_OC_PNA",
            "P_WL_OC_PNS",
            "P_WL_OC_POA",
            "P_WL_OC_PON",
            "P_WL_OC_POS",
            "P_WO_LC_NLN",
            "P_WO_LC_NLS",
            "P_WO_LC_NON",
            "P_WO_LC_NOS",
            "P_WO_LC_PLA",
            "P_WO_LC_PLN",
            "P_WO_LC_PLS",
            "P_WO_LC_POA",
            "P_WO_LC_PON",
            "P_WO_LC_POS",
            "P_WO_OC_NLN",
            "P_WO_OC_NLS",
            "P_WO_OC_NNS",
            "P_WO_OC_NON",
            "P_WO_OC_NOS",
            "P_WO_OC_PLA",
            "P_WO_OC_PLN",
            "P_WO_OC_PLS",
            "P_WO_OC_PNA",
            "P_WO_OC_PNS",
            "P_WO_OC_POA",
            "P_WO_OC_PON",
            "P_WO_OC_POS",
            "T_LC_NLN",
            "T_LC_NLS",
            "T_LC_NON",
            "T_LC_NOS",
            "T_LC_PLA",
            "T_LC_PLN",
            "T_LC_PLS",
            "T_LC_POA",
            "T_LC_PON",
            "T_LC_POS",
            "T_OC_NLN",
            "T_OC_NLS",
            "T_OC_NNS",
            "T_OC_NON",
            "T_OC_NOS",
            "T_OC_PLA",
            "T_OC_PLN",
            "T_OC_PLS",
            "T_OC_PNA",
            "T_OC_PNS",
            "T_OC_POA",
            "T_OC_PON",
            "T_OC_POS",
            "WL_LC_NLN",
            "WL_LC_NLS",
            "WL_LC_NON",
            "WL_LC_NOS",
            "WL_LC_PLA",
            "WL_LC_PLN",
            "WL_LC_PLS",
            "WL_LC_POA",
            "WL_LC_PON",
            "WL_LC_POS",
            "WL_OC_NLN",
            "WL_OC_NLS",
            "WL_OC_NNS",
            "WL_OC_NON",
            "WL_OC_NOS",
            "WL_OC_PLA",
            "WL_OC_PLN",
            "WL_OC_PLS",
            "WL_OC_PNA",
            "WL_OC_PNS",
            "WL_OC_POA",
            "WL_OC_PON",
            "WL_OC_POS",
            "WO_LC_NLN",
            "WO_LC_NLS",
            "WO_LC_NON",
            "WO_LC_NOS",
            "WO_LC_PLA",
            "WO_LC_PLN",
            "WO_LC_PLS",
            "WO_LC_POA",
            "WO_LC_PON",
            "WO_LC_POS",
            "WO_OC_NLN",
            "WO_OC_NLS",
            "WO_OC_NNS",
            "WO_OC_NON",
            "WO_OC_NOS",
            "WO_OC_PLA",
            "WO_OC_PLN",
            "WO_OC_PLS",
            "WO_OC_PNA",
            "WO_OC_PNS",
            "WO_OC_POA",
            "WO_OC_PON",
            "WO_OC_POS"
        ]
    }
}
