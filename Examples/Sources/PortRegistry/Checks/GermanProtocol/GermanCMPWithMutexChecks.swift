import SwiftTLA
import UpstreamParity
import UpstreamPorts
import GermanProtocolTypes

package enum GermanCMPWithMutexChecks {
    package typealias Run = PortCheck<GermanCMPWithMutexModel.Machine>

    package static var upstream: Run {
        get throws {
            .init("Upstream",
                configuration: .init(nodes: [.ap1, .ap2], noNode: .apNoNode, other: .apOther),
                checking: [.TypeOK, .Coherence, .Lemma_1])
        }
    }

    package static var mcGermanCMPWithMutex: Run {
        get throws {
            .init("MCGermanCMPWithMutex",
                configuration: .init(nodes: [.n1, .n2], noNode: .noNode, other: .other),
                checking: [.TypeOK, .Coherence, .Lemma_1],
                symmetry: "nodeSymmetry")
        }
    }

    package static var singleNode: Run {
        get throws {
            .init("SingleNode",
                configuration: .init(nodes: [.n2], noNode: .noNode, other: .other),
                checking: [.TypeOK, .Coherence, .Lemma_1], symmetry: "nodeSymmetry")
        }
    }

    package static var scenarios: [Run] { get throws { try [upstream, mcGermanCMPWithMutex, singleNode] } }
}
