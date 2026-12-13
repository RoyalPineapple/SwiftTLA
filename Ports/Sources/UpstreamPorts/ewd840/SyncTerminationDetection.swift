// Processes wake and terminate while a synchronous detector checks for completion.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/ewd840/SyncTerminationDetection.tla

import SwiftTLA
import SwiftTLAMacros

// Upstream: specifications/ewd840/SyncTerminationDetection.tla, SyncTerminationDetection.cfg.
@TLAModel
package enum SyncTerminationDetectionModel {
    package struct Configuration: Sendable {
        @TLAName("N") package let nodeCount: Int
    }

    package struct State {
        package var active: [Int: Bool]
        package var terminationDetected: Bool
    }

    package enum Action: Hashable, Sendable {
        @TLAName("Terminate") case terminate(node: Int)
        @TLAName("Wakeup") case wakeUp(node: Int, destination: Int)
        @TLAName("DetectTermination") case detectTermination
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "SyncTerminationDetection") { (scope: SpecificationScope, config: Configuration.Fields) in
            Extends(.naturals)
            Assume(config.nodeCount > 0)
            let Node = 0..<config.nodeCount
            let state = State.initially(in: scope,
                active: .oneOf(Functions(from: Node, to: Bool.all)),
                terminationDetected: .oneOf(SetExpr<Bool>.literal(false, Node.allSatisfy { node in !State.initial(\.active)[node] })))
            let terminated = Node.allSatisfy { node in !state.active[node] }


            Do(Action.Label.terminate, over: Node) { node in
                Guard(state.active[node])
                state.active[node].set(false)
                With(SetExpr<Bool>.literal(state.terminationDetected, terminated)) { detected in
                    state.terminationDetected.set(detected)
                }
            }
            Do(Action.Label.wakeUp, over: Node, Node) { node, destination in
                Guard(state.active[node])
                state.active[destination].set(true)
            }
            let detectTermination = Do(Action.Label.detectTermination, when: terminated) {
                state.terminationDetected.set(true)
            }
            WeakFairness(detectTermination)

            Invariant("TypeOK") {
                Functions(from: Node, to: Bool.all).contains(state.active)
                    && Bool.all.contains(state.terminationDetected)
            }
            Invariant("TDCorrect") { !state.terminationDetected || terminated }
            Temporal("Quiescence", .alwaysStep(on: terminated) { before, after in !before || after })
            LeadsTo("Liveness", terminated, state.terminationDetected)

        }
    }
}

package enum SyncTerminationDetectionChecks {
    package typealias Run = SyncTerminationDetectionModel.Machine.ValidationScenario

    package static var syncTerminationDetection: Run {
        .run("SyncTerminationDetection",
                 configuration: .init(nodeCount: 7),
                 checking: [.TypeOK, .TDCorrect, .Quiescence, .Liveness])
    }

    package static var apSyncTerminationDetection: Run {
        .run("APSyncTerminationDetection", configuration: .init(nodeCount: 7), checking: [.TypeOK, .TDCorrect], behavior: .initialAndNext)
    }

    package static var scenarios: [Run] { [syncTerminationDetection, apSyncTerminationDetection] }
}
