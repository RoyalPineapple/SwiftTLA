// A token and payload messages occupy ordered inboxes. A receiver may take any entry.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/ewd998/EWD998Chan.tla
import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum EWD998SequenceChannel {
    package struct Payload: Hashable, Sendable { package let type: FormalString }
    package struct Token: Hashable, Sendable { package let type: FormalString; package let q: Int; package let color: FormalString }
    package typealias Message = OneOf<Payload, Token>
    package struct RingToken: Hashable, Sendable { package let pos: Int; package let q: Int; package let color: FormalString }
    package struct Configuration {
        @TLAName("N") package let n: Int
    }

    package struct State {
        package var active: [Int: Bool]
        package var color: [Int: FormalString]
        package var counter: [Int: Int]
        package var inbox: [Int: [Message]]
    }

    package enum Action: Hashable, Sendable {
        @TLAName("InitiateProbe") case initiate
        @TLAName("PassToken") case pass(i: Int)
        @TLAName("SendMsg") case send(i: Int)
        @TLAName("RecvMsg") case receive(i: Int)
        @TLAName("Deactivate") case deactivate(i: Int)
    }
    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "EWD998Chan") { (scope: SpecificationScope, config: Configuration.Fields) in
            let n = config.n
            Assume(n > 0)
            let nodes = 0..<n
            let colors = Set<FormalString>(["black", "white"])
            let firstToken = Message.second(Token.expression(type: Expr<FormalString>("tok"), q: 0, color: Expr<FormalString>("black")))
            let state = State.initially(in: scope,
                active: .oneOf(Functions(from: nodes, to: Bool.all)),
                color: .oneOf(Functions(from: nodes, to: colors)),
                counter: .value(Dictionary<Int, Int>.mapping(over: nodes) { _ in 0 }),
                inbox: .oneOf(nodes.mapping { holder in
                Dictionary<Int, [Message]>.mapping(over: nodes) { i in
                    If(i == holder, then: [Message]().appending(firstToken), else: [Message]())
                }
            }))

            let initiate = Do(Action.Label.initiate) {
                With(IntRange(1, through: state.inbox[0].count)) { j in
                    Guard(state.inbox[0][j].recordFields.contains("q"))
                    let tok = state.inbox[0][j].assuming(Token.self)
                    Guard(tok.color == "black" || state.color[0] == "black" || state.counter[0] + tok.q != 0)
                    state.inbox[n - 1].set(state.inbox[n - 1].appending(Message.second(Token.expression(type: Expr<FormalString>("tok"), q: 0, color: Expr<FormalString>("white")))))
                    state.inbox[0].set(state.inbox[0].removing(at: j))
                    state.color[0].set("white")
                }
            }
            let pass = Do(Action.Label.pass, over: 1..<n) { i in
                Guard(!state.active[i])
                With(IntRange(1, through: state.inbox[i].count)) { j in
                    Guard(state.inbox[i][j].recordFields.contains("q"))
                    let tok = state.inbox[i][j].assuming(Token.self)
                    state.inbox[i - 1].set(state.inbox[i - 1].appending(Message.second(Token.expression(type: Expr<FormalString>("tok"), q: tok.q + state.counter[i],
                        color: If(state.color[i] == "black", then: Expr<FormalString>("black"), else: tok.color)))))
                    state.inbox[i].set(state.inbox[i].removing(at: j))
                    state.color[i].set("white")
                }
            }
            WeakFairness(anyOf: [initiate, pass])
            Do(Action.Label.send, over: nodes) { i in
                Guard(state.active[i])
                With(nodes.removing(i)) { j in
                    state.counter[i] += 1
                    state.inbox[j].set(state.inbox[j].appending(Message.first(Payload.expression(type: Expr<FormalString>("pl")))))
                }
            }
            Do(Action.Label.receive, over: nodes) { i in
                With(IntRange(1, through: state.inbox[i].count)) { j in
                    Guard(!state.inbox[i][j].recordFields.contains("q"))
                    state.counter[i].set(state.counter[i] - 1)
                    state.color[i].set("black")
                    state.active[i].set(true)
                    state.inbox[i].set(state.inbox[i].removing(at: j))
                }
            }
            Do(Action.Label.deactivate, over: nodes) { i in Guard(state.active[i]); state.active[i].set(false) }
            let pending = Dictionary<Int, Int>.mapping(over: nodes) { i in
                IntRange(1, through: state.inbox[i].count).filter { j in !state.inbox[i][j].recordFields.contains("q") }.count
            }
            let tokens = nodes.flatMapping { i in IntRange(1, through: state.inbox[i].count).filter { j in
                state.inbox[i][j].recordFields.contains("q")
            }.mapping { j in Pair<Int, Int>.literal(i, j) } }
            Constraint(nodes.allSatisfy { i in pending[i] < 3 && state.counter[i] <= 3 })
            Invariant("TypeOK") {
                state.active.keys == nodes && state.counter.keys == nodes && state.color.keys == nodes && state.inbox.keys == nodes
                tokens.count == 1 && nodes.allSatisfy { i in colors.contains(state.color[i]) && IntRange(1, through: state.inbox[i].count).allSatisfy { j in
                    let m = state.inbox[i][j]
                    return If(m.recordFields.contains("q"),
                              then: m.assuming(Token.self).type == "tok" && colors.contains(m.assuming(Token.self).color),
                              else: m.assuming(Payload.self).type == "pl")
                } }
            }
            let position = Select(from: tokens) { _ in true }
            let tok = state.inbox[position.first()][position.second()].assuming(Token.self)
            let projectedToken = RingToken.expression(pos: position.first(), q: tok.q, color: tok.color)
            let abstract = Instance(of: SafraTerminationDetectionModel.Machine.self) { Bind(\.n, to: n) }
            Refinement("EWD998Spec", instance: abstract) {
                Map(\.active, from: state.active)
                Map(\.color, projecting: state.color)
                Map(\.counter, from: state.counter)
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
            .run("Upstream",
                     configuration: .init(n: 3),
                     checking: [.TypeOK, .EWD998Spec],
                     deadlock: nil)
        }
    }
}
