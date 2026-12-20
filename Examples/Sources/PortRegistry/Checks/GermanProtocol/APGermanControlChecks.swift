import SwiftTLA
import UpstreamParity
import UpstreamPorts
import GermanProtocolTypes

package enum APGermanControlChecks {
    package typealias Run = PortCheck<APGermanControlModel.Machine>

    package static var upstream: Run {
        get throws {
            .init("Upstream",
                configuration: .init(nodes: [.ap1, .ap2], noNode: .apNoNode, other: .apOther),
                checking: [.TypeOK, .Coherence])
        }
    }

    package static var mcGermanControl: Run {
        get throws {
            .init("MCGermanControl",
                configuration: .init(nodes: [.n1, .n2], noNode: .noNode, other: .other),
                checking: [.TypeOK, .Coherence, .Refinement],
                symmetry: "nodeSymmetry")
        }
    }

    package static var singleNode: Run {
        get throws {
            .init("SingleNode",
                configuration: .init(nodes: [.n2], noNode: .noNode, other: .other),
                checking: [.TypeOK, .Coherence, .Refinement], deadlock: .violated, symmetry: "nodeSymmetry")
        }
    }

    package static var scenarios: [Run] { get throws { try [upstream, mcGermanControl, singleNode] } }
}
