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

    private enum Step: String, CaseIterable {
        case initiateProbe = "InitiateProbe"
        case passToken = "PassToken"
        case sendMessage = "SendMsg"
        case deactivate = "Deactivate"
    }

    package static var spec: TLASpec {
        #spec("EWD840") { scope in
            Extends(.naturals)
            let N = scope.parameter(as: Int.self, in: Int.all)
            Assume(N > 0)
            let Node = 0..<N
            let colors = SetExpr<Color>.literal(.white, .black)
            let active: SharedVariable<[Int: Bool]> = scope.sharedVar(
                initiallyIn: Functions(from: Node, to: Bool.all))
            let color: SharedVariable<[Int: Color]> = scope.sharedVar(initiallyIn: Functions(from: Node, to: colors))
            let tpos = scope.sharedVar(initiallyIn: Node)
            let tcolor = scope.sharedVar(initial: Color.black)

            let initiate = Do(Step.initiateProbe, when: tpos == 0
                && (tcolor == Color.black || color[0] == Color.black)) {
                tpos.set(N - 1)
                tcolor.set(Color.white)
                color[0].set(Color.white)
            }

            let pass = Do(Step.passToken, over: Node) { i in
                Guard(i != 0 && tpos == i
                    && (!active[i] || color[i] == Color.black || tcolor == Color.black))
                tpos.set(i - 1)
                tcolor.set(If(color[i] == Color.black, then: Color.black, else: tcolor))
                color[i].set(Color.white)
            }
            WeakFairness(anyOf: [initiate, pass])

            Do(Step.sendMessage, over: Node) { i in
                Guard(active[i])
                With(Node) { j in
                    Guard(j != i)
                    active[j].set(true)
                    If(j > i) {
                        color[i].set(Color.black)
                    }
                }
            }

            Do(Step.deactivate, over: Node) { i in
                Guard(active[i])
                active[i].set(false)
            }

            let terminated = Node.allSatisfy { i in !active[i] }
            let terminationDetected = tpos == 0 && tcolor == Color.white
                && color[0] == Color.white && !active[0]
            Invariant("TypeOK") {
                Functions(from: Node, to: Bool.all).contains(active)
                    && Functions(from: Node, to: colors).contains(color)
                    && Node.contains(tpos) && colors.contains(tcolor)
            }
            Invariant("TerminationDetection") { !terminationDetected || terminated }
            let inductiveInvariant = Node.allSatisfy { i in tpos >= i || !active[i] }
                || IntRange(0, through: tpos).contains { i in color[i] == Color.black }
                || tcolor == Color.black
            Invariant("Inv") { inductiveInvariant }
            // The upstream JSON trace/exit effect belongs to validation, not the state predicate.
            Invariant("JsonInv") { inductiveInvariant }
            let Liveness = Temporal(.leadsTo(terminated, terminationDetected))

            let TD = Instance(of: SyncTerminationDetectionModel.Machine.self) {
                Bind(\.N, to: N)
            }
            let TDSpec = Refinement(instance: TD) {
                Map(\.active, from: active)
                Map(\.terminationDetected, from: terminationDetected)
            }
        }
    }
}

package enum EWD840Checks {
    package typealias Run = EWD840Model.Machine.ValidationScenario

    package static var ewd840: Run {
        get throws {
            try .run("EWD840",
                     configuration: .init(N: 3),
                     checking: [.TypeOK, .TerminationDetection, .Inv, .Liveness, .TDSpec],
                     deadlock: nil)
        }
    }

    package static var apewd840: Run {
        get throws {
            try .run("APEWD840",
                     configuration: .init(N: 3),
                     checking: [.TypeOK, .TerminationDetection],
                     deadlock: nil)
        }
    }

    package static var ewd840_json: Run {
        get throws {
            try .run("EWD840_json",
                     configuration: .init(N: 4),
                     checking: [.JsonInv],
                     deadlock: nil)
        }
    }

    package static var scenarios: [Run] { get throws { try [ewd840, apewd840, ewd840_json] } }
}
