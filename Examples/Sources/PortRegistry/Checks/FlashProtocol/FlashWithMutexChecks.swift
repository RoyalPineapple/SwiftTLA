import SwiftTLA
import UpstreamParity
import UpstreamPorts

package enum FlashWithMutexChecks {
    package typealias Run = PortCheck<FlashWithMutexModel.Machine>

    package static var apFlashWithMutex: Run {
        get throws {
            .init("APFlashWithMutex",
                     configuration: .init(nodes: [.textN1, .textN2], data: [.textD1, .textD2], undefined: .textUndefined),
                     checking: [.TypeOK, .CacheStateProp, .CacheDataProp, .MemDataProp, .Lemma_1, .Lemma_2, .Lemma_3, .Lemma_4, .Lemma_5])
        }
    }

    package static var mcFlashWithMutex: Run {
        get throws {
            .init("MCFlashWithMutex",
                     configuration: .init(nodes: [.symbolN1, .symbolN2], data: [.symbolD1, .symbolD2], undefined: .symbolUndefined),
                     checking: [.TypeOK, .CacheStateProp, .CacheDataProp, .MemDataProp, .Lemma_1, .Lemma_2, .Lemma_3, .Lemma_4, .Lemma_5],
                     symmetry: "cacheSymmetry")
        }
    }

    // Upstream checks progress under FairSpec without symmetry, which can hide a liveness violation.
    package static var mcFlashWithMutexLive: Run {
        get throws {
            .init("MCFlashWithMutexLive",
                     configuration: .init(nodes: [.symbolN1, .symbolN2], data: [.symbolD1, .symbolD2], undefined: .symbolUndefined),
                     checking: [.ReqProgress, .DirProgress, .UniProgress, .InvProgress, .RpProgress, .WbProgress, .ShWbProgress,
                                .NakcProgress])
        }
    }

    package static var scenarios: [Run] { get throws { try [apFlashWithMutex, mcFlashWithMutex, mcFlashWithMutexLive] } }
}
