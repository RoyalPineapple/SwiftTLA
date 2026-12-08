// Nodes can send messages to any node. Termination requires every node to be inactive with no messages pending.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/ewd998/AsyncTerminationDetection.tla

import SwiftTLA
import SwiftTLAMacros

// Upstream: specifications/ewd998/AsyncTerminationDetection.tla and its N = 4 configuration.
@TLAModel
package enum EWD998TerminationModel {
    package struct Configuration: Sendable {
        @TLAName("N") package let nodeCount: Int
    }

    package struct State {
        package var active: [Int: Bool]
        @TLAName("pending") package var pendingMessages: [Int: Int]
        package var terminationDetected: Bool
    }

    package enum Action: Hashable, Sendable {
        @TLAName("Terminate") case deactivateNode(node: Int)
        @TLAName("SendMsg") case sendMessage(sender: Int, receiver: Int)
        @TLAName("RcvMsg") case receiveMessage(node: Int)
        @TLAName("DetectTermination") case detectTermination
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "AsyncTerminationDetection") { (scope: SpecificationScope, config: Configuration.Fields) in
            Extends(.naturals)
            Assume(config.nodeCount > 0)
            let nodes = IntRange(0, through: config.nodeCount - 1)
            let state = State.initially(in: scope,
                active: .oneOf(Functions(from: nodes, to: Bool.all)),
                pendingMessages: .value(Dictionary<Int, Int>.mapping(over: nodes) { _ in 0 }),
                terminationDetected: .oneOf(SetExpr<Bool>.literal(false, nodes.allSatisfy { node in !State.initial(\.active)[node] && State.initial(\.pendingMessages)[node] == 0 })))
            let terminated = nodes.allSatisfy { node in !state.active[node] && state.pendingMessages[node] == 0 }


            Do(Action.Label.deactivateNode, over: nodes) { node in
                Guard(state.active[node])
                state.active[node].set(false)
                With(SetExpr<Bool>.literal(state.terminationDetected, terminated)) { detected in
                    state.terminationDetected.set(detected)
                }
            }
            Do(Action.Label.sendMessage, over: nodes, nodes) { sender, receiver in
                Guard(state.active[sender])
                state.pendingMessages[receiver] += 1
            }
            Do(Action.Label.receiveMessage, over: nodes) { node in
                Guard(state.pendingMessages[node] > 0)
                state.active[node].set(true)
                state.pendingMessages[node].set(state.pendingMessages[node] - 1)
            }
            let detectTermination = Do(Action.Label.detectTermination, when: terminated) {
                state.terminationDetected.set(true)
            }
            WeakFairness(detectTermination)

            Invariant("TypeOK") {
                Functions(from: nodes, to: Bool.all).contains(state.active)
                    && nodes.allSatisfy { node in state.pendingMessages[node] >= 0 }
                    && Bool.all.contains(state.terminationDetected)
            }
            Invariant("Safe") { !state.terminationDetected || terminated }
            Temporal("Quiescence", .alwaysStep(on: terminated) { before, after in !before || after })
            LeadsTo("Live", terminated, state.terminationDetected)
            Constraint(nodes.allSatisfy { node in state.pendingMessages[node] <= 3 })
        }
    }
}

package enum EWD998TerminationChecks {
    package typealias Run = EWD998TerminationModel.Machine.ValidationScenario

    package static var asyncTerminationDetection: Run {
        .run("AsyncTerminationDetection",
                 configuration: .init(nodeCount: 4),
                 checking: [.TypeOK, .Safe, .Quiescence, .Live])
    }
}
