// The German protocol's shared value types. GermanCMPWithMutex, APGermanControl and APGermanData name them, and
// their refinement mappings pass them with `from:`. UpstreamModelPlugin links this module.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/GermanProtocol/GermanControl.tla

import SwiftTLA
import SwiftTLADeclarations

@TLAShared
package enum Node: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
    case n1, n2, noNode, other
    case ap1 = "n1_OF_NODE", ap2 = "n2_OF_NODE"
    case apNoNode = "noNode_OF_NODE", apOther = "other_OF_NODE"
    package static let finiteValues = allCases
    package static var defaultValue: Self { .n1 }
    package var tlaValue: TLAValue {
        switch self {
        case .n1, .n2, .noNode, .other: .constant(rawValue)
        case .ap1, .ap2, .apNoNode, .apOther: .string(rawValue)
        }
    }
}

@TLAShared
package enum CacheState: String, CaseIterable, FormalCollectionElement {
    case invalid = "I", shared = "S", exclusive = "E"
}

@TLAShared
package enum Command: String, CaseIterable, FormalCollectionElement {
    case empty = "Empty", requestShared = "ReqS", requestExclusive = "ReqE"
    case grantShared = "GntS", grantExclusive = "GntE", invalidate = "Inv", acknowledge = "InvAck"
}
