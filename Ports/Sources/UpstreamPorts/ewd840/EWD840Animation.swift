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

    private enum Step: String, CaseIterable {
        case animInitiateProbe = "AnimInitiateProbe"
        case animPassToken = "AnimPassToken"
        case animSendMsg = "AnimSendMsg"
        case animDeactivate = "AnimDeactivate"
    }

    package static var spec: TLASpec {
        #spec("EWD840_anim") { scope in
            Extends(.naturals, .tlc)
            let N = scope.parameter(as: Int.self, in: Int.all)
            Assume(N > 0)
            let Node = IntRange(0, through: N - 1)
            let colors = SetExpr<Color>.literal(.white, .black)
            let active: SharedVariable<[Int: Bool]> = scope.sharedVar(
                initiallyIn: Functions(from: Node, to: Bool.all))
            let color: SharedVariable<[Int: Color]> = scope.sharedVar(initiallyIn: Functions(from: Node, to: colors))
            let tpos = scope.sharedVar(initial: N - 1)
            let tcolor = scope.sharedVar(initial: Color.black)
            let history = scope.sharedVar(initial: AnimationHistory(lastSender: 0, lastRecipient: 0, action: AnimationAction.initial))

            let initiate = Do(Step.animInitiateProbe, when: tpos == 0
                && (tcolor == Color.black || color[0] == Color.black)) {
                tpos.set(N - 1)
                tcolor.set(Color.white)
                color[0].set(Color.white)
                history.action.set(.initiateProbe)
            }

            let pass = Do(Step.animPassToken, over: Node) { i in
                Guard(i != 0 && tpos == i
                    && (!active[i] || color[i] == Color.black || tcolor == Color.black))
                tpos.set(i - 1)
                tcolor.set(If(color[i] == Color.black, then: Color.black, else: tcolor))
                color[i].set(Color.white)
                history.action.set(.passToken)
            }
            WeakFairness(anyOf: [initiate, pass])

            Do(Step.animSendMsg, over: Node) { i in
                Guard(active[i])
                With(Node) { j in
                    Guard(j != i)
                    active[j].set(true)
                    If(j > i) {
                        color[i].set(Color.black)
                    }
                    history.set(AnimationHistory.expression(lastSender: i, lastRecipient: j, action: AnimationAction.sendMessage))
                }
            }

            Do(Step.animDeactivate, over: Node) { i in
                Guard(active[i])
                active[i].set(false)
                history.action.set(.deactivate)
            }

            let terminationDetected = tpos == 0 && tcolor == Color.white
                && color[0] == Color.white && !active[0]
            Invariant("AnimInv") { !terminationDetected || scope.checkingLevel < 20 }
        }
    }
}

package enum EWD840AnimationChecks {
    package typealias Run = EWD840AnimationModel.Machine.ValidationScenario

    package static var ewd840_anim: Run {
        get throws {
            try .run("EWD840_anim",
                     configuration: .init(N: 9),
                     checking: [],
                     expectingViolations: [.AnimInv],
                     deadlock: nil,
                     checkingMode: .simulation(traces: 100, maximumDepth: 100))
        }
    }

    package static var scenarios: [Run] { get throws { try [ewd840_anim] } }
}
