import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum FlashWithMutexChecks {
    package typealias Run = PortCheck<FlashWithMutexModel.Machine>

    package static var apFlashWithMutex: Run {
        get throws {
            .init("APFlashWithMutex",
                     configuration: .init(nodes: [.second(.n1), .second(.n2)], data: [.second(.d1), .second(.d2)], undefined: .second(.undefined)),
                     checking: [.TypeOK, .CacheStateProp, .CacheDataProp, .MemDataProp, .Lemma_1, .Lemma_2, .Lemma_3, .Lemma_4, .Lemma_5])
        }
    }

    package static var mcFlashWithMutex: Run {
        get throws {
            .init("MCFlashWithMutex",
                     configuration: .init(nodes: [.first(.n1), .first(.n2)], data: [.first(.d1), .first(.d2)], undefined: .first(.undefined)),
                     checking: [.TypeOK, .CacheStateProp, .CacheDataProp, .MemDataProp, .Lemma_1, .Lemma_2, .Lemma_3, .Lemma_4, .Lemma_5],
                     symmetry: "cacheSymmetry")
        }
    }

    package static var scenarios: [Run] { get throws { try [apFlashWithMutex, mcFlashWithMutex] } }
}
