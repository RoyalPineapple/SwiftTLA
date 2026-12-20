import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum AtomicCommitProtocolChecks {
    package typealias Run = PortCheck<AtomicCommitProtocolModel.Machine>

    package static var simpleBroadcast: Run {
        get throws {
            .init("simpleBroadcast",
                configuration: .init(participants: [.p0, .p1, .p2], stringTags: false),
                checking: [], deadlock: nil)
        }
    }

    package static var apSimpleBroadcast: Run {
        get throws {
            .init("APACP_SB",
                configuration: .init(participants: [.ap1, .ap2, .ap3], stringTags: true),
                checking: [.TypeInv], deadlock: nil, behavior: .initialAndNext)
        }
    }

    package static var scenarios: [Run] { get throws { try [simpleBroadcast, apSimpleBroadcast] } }
}
