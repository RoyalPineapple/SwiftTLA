// A token and payload messages occupy ordered inboxes. A receiver may take any entry.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/ewd998/EWD998Chan.tla
import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum EWD998SequenceChannel {
    package struct Payload: Hashable, Sendable { package let type: String }
    package struct Token: Hashable, Sendable { package let type: String; package let q: Int; package let color: String }
    package typealias Message = OneOf<Payload, Token>
    package struct RingToken: Hashable, Sendable { package let pos: Int; package let q: Int; package let color: String }
    private enum Step: String, CaseIterable {
        case initiate = "InitiateProbe", pass = "PassToken", send = "SendMsg", receive = "RecvMsg", deactivate = "Deactivate"
    }
    package static var spec: TLASpec {
        #spec("EWD998Chan") { scope in
            let n = scope.parameter(tlaName: "N", as: Int.self, in: Int.all)
            Assume(n > 0)
            let nodes = 0..<n
            let colors = Set<String>(["black", "white"])
            let active = scope.sharedVar(initiallyIn: Functions(from: nodes, to: Bool.all))
            let color = scope.sharedVar(initiallyIn: Functions(from: nodes, to: colors))
            let counter = scope.sharedVar(initial: Dictionary<Int, Int>.mapping(over: nodes) { _ in 0 })
            let firstToken = Message.second(Token.expression(type: "tok", q: 0, color: "black"))
            let inbox = scope.sharedVar(initiallyIn: nodes.mapping { holder in
                Dictionary<Int, [Message]>.mapping(over: nodes) { i in
                    If(i == holder, then: [Message]().appending(firstToken), else: [Message]())
                }
            })
            let initiate = Do(Step.initiate) {
                With(IntRange(1, through: inbox[0].count)) { j in
                    Guard(inbox[0][j].recordFields.contains("q"))
                    let tok = inbox[0][j].assuming(Token.self)
                    Guard(tok.color == "black" || color[0] == "black" || counter[0] + tok.q != 0)
                    inbox[n - 1].set(inbox[n - 1].appending(Message.second(Token.expression(type: "tok", q: 0, color: "white"))))
                    inbox[0].set(inbox[0].removing(at: j))
                    color[0].set("white")
                }
            }
            let pass = Do(Step.pass, over: 1..<n) { i in
                Guard(!active[i])
                With(IntRange(1, through: inbox[i].count)) { j in
                    Guard(inbox[i][j].recordFields.contains("q"))
                    let tok = inbox[i][j].assuming(Token.self)
                    inbox[i - 1].set(inbox[i - 1].appending(Message.second(Token.expression(type: "tok", q: tok.q + counter[i],
                        color: If(color[i] == "black", then: "black", else: tok.color)))))
                    inbox[i].set(inbox[i].removing(at: j))
                    color[i].set("white")
                }
            }
            WeakFairness(anyOf: [initiate, pass])
            Do(Step.send, over: nodes) { i in
                Guard(active[i])
                With(nodes.removing(i)) { j in
                    counter[i] += 1
                    inbox[j].set(inbox[j].appending(Message.first(Payload.expression(type: "pl"))))
                }
            }
            Do(Step.receive, over: nodes) { i in
                With(IntRange(1, through: inbox[i].count)) { j in
                    Guard(!inbox[i][j].recordFields.contains("q"))
                    counter[i].set(counter[i] - 1)
                    color[i].set("black")
                    active[i].set(true)
                    inbox[i].set(inbox[i].removing(at: j))
                }
            }
            Do(Step.deactivate, over: nodes) { i in Guard(active[i]); active[i].set(false) }
            let pending = Dictionary<Int, Int>.mapping(over: nodes) { i in
                IntRange(1, through: inbox[i].count).filter { j in !inbox[i][j].recordFields.contains("q") }.count
            }
            let tokens = nodes.flatMapping { i in IntRange(1, through: inbox[i].count).filter { j in
                inbox[i][j].recordFields.contains("q")
            }.mapping { j in Pair<Int, Int>.literal(i, j) } }
            Constraint(nodes.allSatisfy { i in pending[i] < 3 && counter[i] <= 3 })
            Invariant("TypeOK") {
                active.keys == nodes && counter.keys == nodes && color.keys == nodes && inbox.keys == nodes
                tokens.count == 1 && nodes.allSatisfy { i in colors.contains(color[i]) && IntRange(1, through: inbox[i].count).allSatisfy { j in
                    let m = inbox[i][j]
                    return If(m.recordFields.contains("q"),
                              then: m.assuming(Token.self).type == "tok" && colors.contains(m.assuming(Token.self).color),
                              else: m.assuming(Payload.self).type == "pl")
                } }
            }
            let position = Select(from: tokens) { _ in true }
            let tok = inbox[position.first()][position.second()].assuming(Token.self)
            let projectedToken = RingToken.expression(pos: position.first(), q: tok.q, color: tok.color)
            let abstract = Instance(of: SafraTerminationDetectionModel.Machine.self) { Bind(\.N, to: n) }
            let EWD998Spec = Refinement(instance: abstract) {
                Map(\.active, from: active)
                Map(\.color, projecting: color)
                Map(\.counter, from: counter)
                Map(\.pending, projecting: pending)
                Map(\.token, projecting: projectedToken)
            }
        }
    }
}

package enum EWD998SequenceChannelChecks {
    package typealias Run = EWD998SequenceChannel.Machine.ValidationScenario

    package static var upstream: Run {
        get throws {
            try .run("Upstream",
                     configuration: .init(n: 3),
                     checking: [.TypeOK, .EWD998Spec],
                     deadlock: nil)
        }
    }

    package static var scenarios: [Run] { get throws { try [upstream] } }
}
