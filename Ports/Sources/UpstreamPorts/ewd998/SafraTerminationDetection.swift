// Safra's token collects signed message counts around a ring to detect distributed termination.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/ewd998/EWD998.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum SafraTerminationDetectionModel {
    package struct Token: Hashable, Sendable {
        package let pos: Int
        package let q: Int
        package let color: FormalString
    }

    package struct Configuration {
        @TLAName("N") package let n: Int
    }

    package struct State {
        package var active: [Int: Bool]
        package var color: [Int: FormalString]
        package var counter: [Int: Int]
        package var pending: [Int: Int]
        package var token: Token
    }

    package enum Action: Hashable, Sendable {
        @TLAName("InitiateProbe") case initiateProbe
        @TLAName("PassToken") case passToken(node: Int)
        @TLAName("SendMsg") case sendMessage(sender: Int)
        @TLAName("RecvMsg") case receiveMessage(recipient: Int)
        @TLAName("Deactivate") case deactivate(node: Int)
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "EWD998") { (scope: SpecificationScope, config: Configuration.Fields) in
            Import(FunctionsModule.module)
            let nodeCount = config.n
            Assume(nodeCount > 0)
            let nodes = 0..<nodeCount
            let colors = Set<FormalString>(["white", "black"])
            let zeroCounts = Dictionary<Int, Int>.mapping(over: nodes) { _ in 0 }
            let initialTokens = nodes.mapping { position in Token.expression(pos: position, q: 0, color: Expr<FormalString>("black")) }
            let state = State.initially(in: scope,
                active: .oneOf(Functions(from: nodes, to: Bool.all)),
                color: .oneOf(Functions(from: nodes, to: colors)),
                counter: .value(zeroCounts),
                pending: .value(zeroCounts),
                token: .oneOf(initialTokens))

            let initiate = Do(Action.Label.initiateProbe, when: state.token.pos == 0
                && (state.token.color == "black" || state.color[0] == "black" || state.counter[0] + state.token.q > 0)) {
                state.token.set(Token.expression(pos: nodeCount - 1, q: 0, color: Expr<FormalString>("white")))
                state.color[0].set("white")
            }
            let pass = Do(Action.Label.passToken, over: IntRange(1, through: nodeCount - 1)) { node in
                Guard(!state.active[node] && state.token.pos == node)
                state.token.set(Token.expression(pos: node - 1, q: state.token.q + state.counter[node],
                    color: If(state.color[node] == "black", then: "black", else: state.token.color)))
                state.color[node].set("white")
            }
            WeakFairness(anyOf: [initiate, pass])

            Do(Action.Label.sendMessage, over: nodes) { sender in
                Guard(state.active[sender])
                With(nodes) { recipient in
                    Guard(recipient != sender)
                    state.counter[sender] += 1
                    state.pending[recipient] += 1
                }
            }
            Do(Action.Label.receiveMessage, over: nodes) { recipient in
                Guard(state.pending[recipient] > 0)
                state.pending[recipient].set(state.pending[recipient] - 1)
                state.counter[recipient].set(state.counter[recipient] - 1)
                state.color[recipient].set("black")
                state.active[recipient].set(true)
            }
            Do(Action.Label.deactivate, over: nodes) { node in
                Guard(state.active[node])
                state.active[node].set(false)
            }

            Constraint(state.token.q <= 9 && nodes.allSatisfy { node in state.counter[node] <= 3 && state.pending[node] <= 3 })
            Invariant("TypeOK") {
                Functions(from: nodes, to: Bool.all).contains(state.active)
                    && Functions(from: nodes, to: colors).contains(state.color)
                    && Functions(from: nodes, to: Int.all).contains(state.counter)
                    && state.pending.keys == nodes && nodes.allSatisfy { node in state.pending[node] >= 0 }
                    && nodes.contains(state.token.pos) && Int.all.contains(state.token.q) && colors.contains(state.token.color)
            }
            let inFlight = Sum(state.pending, over: nodes)
            let detected = state.token.pos == 0 && state.token.color == "white" && state.token.q + state.counter[0] == 0
                && state.color[0] == "white" && !state.active[0]
            Invariant("TerminationDetection") {
                !detected || (inFlight == 0 && nodes.allSatisfy { node in !state.active[node] })
            }
            let passedNodes = IntRange(state.token.pos + 1, through: nodeCount - 1)
            let remainingNodes = IntRange(0, through: state.token.pos)
            Invariant("Inv") {
                inFlight == Sum(state.counter, over: nodes)
                (passedNodes.allSatisfy { node in !state.active[node] }
                    && state.token.q == If(state.token.pos == nodeCount - 1, then: 0, else: Sum(state.counter, over: passedNodes)))
                    || Sum(state.counter, over: remainingNodes) + state.token.q > 0
                    || remainingNodes.contains { node in state.color[node] == "black" }
                    || state.token.color == "black"
            }
        }
    }
}

package enum SafraTerminationDetectionChecks {
    package typealias Run = SafraTerminationDetectionModel.Machine.ValidationScenario

    package static var small: Run {
        get throws {
            .run("Small",
                     configuration: .init(n: 3),
                     checking: [.TypeOK, .TerminationDetection, .Inv],
                     deadlock: nil)
        }
    }
}
