// The animation records probe, token, message, and deactivation events in Dijkstra’s termination
// detector.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/ewd840/EWD840_anim.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum EWD840AnimationModel {
    package enum Color: String, TLAValueType {
        case white
        case black

        package static var defaultValue: Self { .white }
    }

    package enum AnimationAction: String, TLAValueType {
        case initial = "init"
        case initiateProbe = "InitiateProbe"
        case passToken = "PassToken"
        case sendMessage = "SendMsg"
        case deactivate = "Deactivate"

        package static var defaultValue: Self { .initial }
    }

    package struct AnimationHistory: Hashable, Sendable {
        package let lastSender: Int
        package let lastRecipient: Int
        package let action: AnimationAction
    }

    package struct Configuration: Sendable {
        @TLAName("N") package let nodeCount: Int
    }

    package struct State {
        package var active: [Int: Bool]
        package var color: [Int: Color]
        package var tpos: Int
        package var tcolor: Color
        package var history: AnimationHistory
    }

    package enum Action: Hashable, Sendable {
        @TLAName("AnimInitiateProbe") case animInitiateProbe
        @TLAName("AnimPassToken") case animPassToken(i: Int)
        @TLAName("AnimSendMsg") case animSendMsg(i: Int)
        @TLAName("AnimDeactivate") case animDeactivate(i: Int)
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "EWD840_anim") { (scope: SpecificationScope, config: Configuration.Fields) in
            Extends(.naturals, .tlc)
            Assume(config.nodeCount > 0)
            let Node = IntRange(0, through: config.nodeCount - 1)
            let colors = SetExpr<Color>.literal(.white, .black)
            let state = State.initially(in: scope,
                active: .oneOf(Functions(from: Node, to: Bool.all)),
                color: .oneOf(Functions(from: Node, to: colors)),
                tpos: .value(config.nodeCount - 1),
                tcolor: .value(Color.black),
                history: .value(AnimationHistory(lastSender: 0, lastRecipient: 0, action: AnimationAction.initial)))

            let initiate = Do(Action.Label.animInitiateProbe, when: state.tpos == 0
                && (state.tcolor == Color.black || state.color[0] == Color.black)) {
                state.tpos.set(config.nodeCount - 1)
                state.tcolor.set(Color.white)
                state.color[0].set(Color.white)
                state.history.action.set(.initiateProbe)
            }

            let pass = Do(Action.Label.animPassToken, over: Node) { i in
                Guard(i != 0 && state.tpos == i
                    && (!state.active[i] || state.color[i] == Color.black || state.tcolor == Color.black))
                state.tpos.set(i - 1)
                state.tcolor.set(If(state.color[i] == Color.black, then: Color.black, else: state.tcolor))
                state.color[i].set(Color.white)
                state.history.action.set(.passToken)
            }
            WeakFairness(anyOf: [initiate, pass])

            Do(Action.Label.animSendMsg, over: Node) { i in
                Guard(state.active[i])
                With(Node) { j in
                    Guard(j != i)
                    state.active[j].set(true)
                    If(j > i) {
                        state.color[i].set(Color.black)
                    }
                    state.history.set(AnimationHistory.expression(lastSender: i, lastRecipient: j, action: AnimationAction.sendMessage))
                }
            }

            Do(Action.Label.animDeactivate, over: Node) { i in
                Guard(state.active[i])
                state.active[i].set(false)
                state.history.action.set(.deactivate)
            }

            let terminationDetected = state.tpos == 0 && state.tcolor == Color.white
                && state.color[0] == Color.white && !state.active[0]
            Invariant("AnimInv") { !terminationDetected || scope.checkingLevel < 20 }
        }
    }
}

package enum EWD840AnimationChecks {
    package typealias Run = EWD840AnimationModel.Machine.ValidationScenario

    package static var ewd840_anim: Run {
        .run("EWD840_anim",
                 configuration: .init(nodeCount: 9),
                 checking: [],
                 expectingViolations: [.AnimInv],
                 deadlock: nil,
                 checkingMode: .simulation(traces: 100, maximumDepth: 100))
    }
}
