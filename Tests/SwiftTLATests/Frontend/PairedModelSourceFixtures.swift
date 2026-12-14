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

    /// The same pair with a phase in each model. Both enums are named `Phase` and have different cases.
    static let phasedAsker = """
        @TLAModel
        enum Asker {
            enum Phase: String, CaseIterable, FiniteTLAValueDomain {
                case idle, waiting
                static var defaultValue: Self { .idle }
                static let finiteValues = allCases
            }
            struct State {
                var phase: Phase = Phase.idle
            }
            enum Action: String, CaseIterable, Sendable { case ask, answered }
            static var spec: TLASpec {
                #spec(State.self, actions: Action.self, effects: AskerEffects.self) { state, effects in
                    Do(Action.ask, when: state.phase == .idle) {
                        state.phase.set(Phase.waiting)
                        effects.request()
                    }
                    Do(Action.answered, when: state.phase == .waiting) {
                        state.phase.set(Phase.idle)
                    }
                }
            }
        }
        """

    static let phasedHelper = """
        @TLAModel
        enum Helper {
            enum Phase: String, CaseIterable, FiniteTLAValueDomain {
                case free, busy
                static var defaultValue: Self { .free }
                static let finiteValues = allCases
            }
            struct State {
                var phase: Phase = Phase.free
            }
            enum Action: String, CaseIterable, Sendable { case serve, finish }
            static var spec: TLASpec {
                #spec(State.self, actions: Action.self, effects: HelperEffects.self) { state, effects in
                    Do(Action.serve, when: state.phase == .free) {
                        state.phase.set(Phase.busy)
                    }
                    Do(Action.finish, when: state.phase == .busy) {
                        state.phase.set(Phase.free)
                        effects.reply()
                    }
                }
            }
        }
        """

    /// A sender whose effect carries an integer. It takes the asker's place in a pair.
    static let counter = """
        @TLAModel
        enum Asker {
            struct State {
                var sent: Int = 0
            }
            enum Action: String, CaseIterable, Sendable { case send }
            static var spec: TLASpec {
                #spec(State.self, actions: Action.self, effects: AskerEffects.self) { state, effects in
                    Do(Action.send, when: state.sent < 2) {
                        state.sent.set(state.sent + 1)
                        effects.note(count: state.sent)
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
    static func pairSource(members: [String] = [asker, helper], header: String = "running: Asker.self, Helper.self",
                           parameters: String = "asker, helper, link", body: String = wires) -> String {
        """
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
    }

    static func pair(members: [String] = [asker, helper], header: String = "running: Asker.self, Helper.self",
                     parameters: String = "asker, helper, link", body: String = wires) throws -> EnumDeclSyntax {
        let file = Parser.parse(source: pairSource(members: members, header: header, parameters: parameters, body: body))
        try #require(!file.hasError)
        return try #require(file.statements.first?.item.as(EnumDeclSyntax.self))
    }
}
