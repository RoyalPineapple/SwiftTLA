import SwiftTLA
import UpstreamParity
import UpstreamPorts
import GermanProtocolTypes

package enum APGermanDataChecks {
    package typealias Run = PortCheck<APGermanDataModel.Machine>

    package static var upstream: Run {
        get throws {
            .init("Upstream",
                configuration: .init(nodes: [.ap1, .ap2], noNode: .apNoNode, data: [.ap1, .ap2], noData: .apNoData),
                checking: [.TypeOK, .Coherence, .DataProp, .TransactionConsistency, .DirectoryAccurate, .ExclusiveIsolation, .WritebackCarriesLatest])
        }
    }

    package static var mcGermanData: Run {
        get throws {
            .init("MCGermanData",
                configuration: .init(nodes: [.n1, .n2], noNode: .noNode, data: [.d1, .d2], noData: .noData),
                checking: [.TypeOK, .Coherence, .DataProp, .TransactionConsistency, .DirectoryAccurate, .ExclusiveIsolation, .WritebackCarriesLatest, .Refinement],
                symmetry: "symmetry")
        }
    }

    package static var singleNode: Run {
        get throws {
            .init("SingleNode",
                configuration: .init(nodes: [.n2], noNode: .noNode, data: [.d1, .d2], noData: .noData),
                checking: [.TypeOK, .Coherence, .DataProp, .TransactionConsistency, .DirectoryAccurate, .ExclusiveIsolation, .WritebackCarriesLatest, .Refinement],
                symmetry: "symmetry")
        }
    }

    package static var scenarios: [Run] { get throws { try [upstream, mcGermanData, singleNode] } }
}
