// A token travels around a ring to detect when computation has ended despite messages between
// nodes.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/ewd840/EWD840.tla

import SwiftTLA
import SwiftTLAMacros

/// Dijkstra's termination detector from EWD 840.
@TLAModel
package enum EWD840Model {
    package enum Color: String, TLAValueType {
        case white
        case black

        package static var defaultValue: Self { .white }
    }

    package struct Configuration: Sendable {
        @TLAName("N") package let nodeCount: Int
    }

    package struct State {
        package var active: [Int: Bool]
        package var color: [Int: Color]
        package var tpos: Int
        package var tcolor: Color
    }

    package enum Action: Hashable, Sendable {
        @TLAName("InitiateProbe") case initiateProbe
        @TLAName("PassToken") case passToken(i: Int)
        @TLAName("SendMsg") case sendMessage(i: Int)
        @TLAName("Deactivate") case deactivate(i: Int)
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "EWD840") { (scope: SpecificationScope, config: Configuration.Fields) in
            Extends(.naturals)
            Assume(config.nodeCount > 0)
            let Node = 0..<config.nodeCount
            let colors = SetExpr<Color>.literal(.white, .black)
            let state = State.initially(in: scope,
                active: .oneOf(Functions(from: Node, to: Bool.all)),
                color: .oneOf(Functions(from: Node, to: colors)),
                tpos: .oneOf(Node),
                tcolor: .value(Color.black))

            let initiate = Do(Action.Label.initiateProbe, when: state.tpos == 0
                && (state.tcolor == Color.black || state.color[0] == Color.black)) {
                state.tpos.set(config.nodeCount - 1)
                state.tcolor.set(Color.white)
                state.color[0].set(Color.white)
            }

            let pass = Do(Action.Label.passToken, over: Node) { i in
                Guard(i != 0 && state.tpos == i
                    && (!state.active[i] || state.color[i] == Color.black || state.tcolor == Color.black))
                state.tpos.set(i - 1)
                state.tcolor.set(If(state.color[i] == Color.black, then: Color.black, else: state.tcolor))
                state.color[i].set(Color.white)
            }
            WeakFairness(anyOf: [initiate, pass])

            Do(Action.Label.sendMessage, over: Node) { i in
                Guard(state.active[i])
                With(Node) { j in
                    Guard(j != i)
                    state.active[j].set(true)
                    If(j > i) {
                        state.color[i].set(Color.black)
                    }
                }
            }

            Do(Action.Label.deactivate, over: Node) { i in
                Guard(state.active[i])
                state.active[i].set(false)
            }

            let terminated = Node.allSatisfy { i in !state.active[i] }
            let terminationDetected = state.tpos == 0 && state.tcolor == Color.white
                && state.color[0] == Color.white && !state.active[0]
            Invariant("TypeOK") {
                Functions(from: Node, to: Bool.all).contains(state.active)
                    && Functions(from: Node, to: colors).contains(state.color)
                    && Node.contains(state.tpos) && colors.contains(state.tcolor)
            }
            Invariant("TerminationDetection") { !terminationDetected || terminated }
            let inductiveInvariant = Node.allSatisfy { i in state.tpos >= i || !state.active[i] }
                || IntRange(0, through: state.tpos).contains { i in state.color[i] == Color.black }
                || state.tcolor == Color.black
            Invariant("Inv") { inductiveInvariant }
            // The upstream JSON trace/exit effect belongs to validation, not the state predicate.
            Invariant("JsonInv") { inductiveInvariant }
            Temporal("Liveness", .leadsTo(terminated, terminationDetected))

            let TD = Instance(of: SyncTerminationDetectionModel.Machine.self) {
                Bind(\.nodeCount, to: config.nodeCount)
            }
            Refinement("TDSpec", instance: TD) {
                Map(\.active, from: state.active)
                Map(\.terminationDetected, from: terminationDetected)
            }
        }
    }
}

package enum EWD840Checks {
    package typealias Run = EWD840Model.Machine.ValidationScenario

    package static var ewd840: Run {
        .run("EWD840",
                 configuration: .init(nodeCount: 3),
                 checking: [.TypeOK, .TerminationDetection, .Inv, .Liveness, .TDSpec],
                 deadlock: nil)
    }

    package static var apewd840: Run {
        .run("APEWD840",
                 configuration: .init(nodeCount: 3),
                 checking: [.TypeOK, .TerminationDetection],
                 deadlock: nil)
    }

    package static var ewd840_json: Run {
        .run("EWD840_json",
                 configuration: .init(nodeCount: 4),
                 checking: [.JsonInv],
                 deadlock: nil)
    }

    package static var scenarios: [Run] { [ewd840, apewd840, ewd840_json] }
}
