// Processes wake and terminate while a synchronous detector checks for completion.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/ewd840/SyncTerminationDetection.tla

import SwiftTLA
import SwiftTLAMacros

// Upstream: specifications/ewd840/SyncTerminationDetection.tla, SyncTerminationDetection.cfg.
@TLAModel
package enum SyncTerminationDetectionModel {
    private enum Step: String, CaseIterable {
        case terminate = "Terminate"
        case wakeUp = "Wakeup"
        case detectTermination = "DetectTermination"
    }

    package static var spec: TLASpec {
        #spec("SyncTerminationDetection") { scope in
            Extends(.naturals)
            let N = scope.parameter(as: Int.self, in: Int.all)
            Assume(N > 0)
            let Node = 0..<N
            let active = scope.sharedVar(initiallyIn: Functions(from: Node, to: Bool.all))
            let terminated = Node.allSatisfy { node in !active[node] }
            let terminationDetected = scope.sharedVar(initiallyIn: SetExpr<Bool>.literal(false, terminated))


            Do(Step.terminate, over: Node) { node in
                Guard(active[node])
                active[node].set(false)
                With(SetExpr<Bool>.literal(terminationDetected, terminated)) { detected in
                    terminationDetected.set(detected)
                }
            }
            Do(Step.wakeUp, over: Node, Node) { node, destination in
                Guard(active[node])
                active[destination].set(true)
            }
            let detectTermination = Do(Step.detectTermination, when: terminated) {
                terminationDetected.set(true)
            }
            WeakFairness(detectTermination)

            Invariant("TypeOK") {
                Functions(from: Node, to: Bool.all).contains(active)
                    && Bool.all.contains(terminationDetected)
            }
            Invariant("TDCorrect") { !terminationDetected || terminated }
            Temporal("Quiescence", .alwaysStep(on: terminated) { before, after in !before || after })
            LeadsTo("Liveness", terminated, terminationDetected)

        }
    }
}

package enum SyncTerminationDetectionChecks {
    package typealias Run = SyncTerminationDetectionModel.Machine.ValidationScenario

    package static var syncTerminationDetection: Run {
        get throws {
            try .run("SyncTerminationDetection",
                     configuration: .init(N: 7),
                     checking: [.TypeOK, .TDCorrect, .Quiescence, .Liveness])
        }
    }

    package static var apSyncTerminationDetection: Run {
        get throws { try .run("APSyncTerminationDetection", configuration: .init(N: 7), checking: [.TypeOK, .TDCorrect]) }
    }

    package static var scenarios: [Run] { get throws { try [syncTerminationDetection, apSyncTerminationDetection] } }
}
