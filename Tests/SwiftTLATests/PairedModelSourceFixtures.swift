import SwiftParser
import SwiftSyntax
import Testing

/// Source text of a pair: an asker and a helper nested in the declaration that wires them.
enum PairedModelSourceFixture {
    static let asker = """
        @TLAModel
        enum Asker {
            struct State {
                var pending: Int = 0
                var answers: Int = 0
            }
            enum Action: String, CaseIterable, Sendable { case ask, answered }
            static var spec: TLASpec {
                #spec(State.self, actions: Action.self, effects: AskerEffects.self) { state, effects in
                    Do(Action.ask, when: state.pending == 0) {
                        state.pending.set(1)
                        effects.request()
                        effects.log()
                    }
                    Do(Action.answered, when: state.pending == 1) {
                        state.pending.set(0)
                        state.answers.set(state.answers + 1)
                    }
                }
            }
        }
        """

    static let helper = """
        @TLAModel
        enum Helper {
            struct State {
                var served: Int = 0
            }
            enum Action: String, CaseIterable, Sendable { case serve }
            static var spec: TLASpec {
                #spec(State.self, actions: Action.self, effects: HelperEffects.self) { state, effects in
                    Do(Action.serve, when: state.served < 2) {
                        state.served.set(state.served + 1)
                        effects.reply()
                    }
                }
            }
        }
        """

    static let wires = """
        Deliver(asker.effects.request, to: helper, as: .serve)
        Deliver(helper.effects.reply, to: asker, as: .answered, unaccepted: .discard)
        """

    /// A pair declaration with the given members and closure body.
    static func pair(members: [String] = [asker, helper], header: String = "running: Asker.self, Helper.self",
                     parameters: String = "asker, helper, link", body: String = wires) throws -> EnumDeclSyntax {
        let source = """
            @TLAModel
            enum AskAndServe {
            \(members.joined(separator: "\n"))
                static var spec: TLASpec {
                    #spec(\(header)) { \(parameters) in
            \(body)
                    }
                }
            }
            """
        let file = Parser.parse(source: source)
        try #require(!file.hasError)
        return try #require(file.statements.first?.item.as(EnumDeclSyntax.self))
    }
}
