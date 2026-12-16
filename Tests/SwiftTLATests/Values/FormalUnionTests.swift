import CompilerFixtures
import Testing
import SwiftTLA
import SwiftTLAMacros
import SwiftTLACompiler

private enum UnionMember: String, FiniteTLAValueDomain {
    case first
    case second

    static var defaultValue: Self { .first }
    static let finiteValues: [UnionMember] = [.first, .second]

}

@TLAModel(.fixture)
private enum GeneratedFormalUnionAlgorithm {
    enum Node: String, CaseIterable, FiniteTLAValueDomain {
        case first
        case second

        static var defaultValue: Self { .first }
        static let finiteValues = allCases

    }

    private enum Label: String, CaseIterable {
        case inspect
        case collect
        case finish
    }

    static var spec: TLASpec {
        #spec("GeneratedFormalUnion") {
            Algorithm("generatedFormalUnion", label: "GeneratedFormalUnion") {
                Each(Node.all, scoped: { _, process in
                    let temporary: LocalVariable<OneOf<Node, SetExpr<Node>>> = process.localVar(_name: "temporary", initial: OneOf<Node, SetExpr<Node>>.first(.first)
                    )

                    Do(Label.inspect) {
                        let member = temporary.expr.assuming(Node.self)
                        Assert(member == Node.first)
                    }
                    Do(Label.collect) {
                        Assign(
                            temporary,
                            to: OneOf<Node, SetExpr<Node>>.second(
                                SetExpr<Node>.literal(.second)
                            )
                        )
                    }
                    Do(Label.finish) {
                        let remaining = temporary.expr.assuming(SetExpr<Node>.self)
                        Guard(!remaining.isEmpty)
                    }
                })
            }
        }
    }
}

@TLAModel(.fixture)
private enum RecordUnionFieldModel {
    struct Token: Hashable, Sendable {
        let type: String
        let q: Int
    }

    struct Payload: Hashable, Sendable {
        let type: String
        let src: OneOf<Token, Int>
    }

    @_FixtureState struct State {
        var message: OneOf<Token, Payload>
        var queue: [Pair<Int, OneOf<Token, Int>>] = []
    }
    enum Action: String, CaseIterable, Sendable { case consume, inspect, hasTokenFields, hasPayloadFields, hasSharedField, hasAbsentField }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "RecordUnionField") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope, message: .value(OneOf<Token, Payload>.first(Token.expression(type: "tok", q: 1))))
            Do(Action.hasTokenFields) {
                Guard(state.message.recordFields == Set<String>(["q", "type", "q"]))
            }
            Do(Action.hasPayloadFields) {
                Guard(Set<String>(["src", "type"]) == state.message.recordFields)
            }
            Do(Action.consume) {
                Guard(state.message.recordFields.contains("q"))
                let token = state.message.assuming(Token.self)
                state.queue.append(Pair<Int, OneOf<Token, Int>>.literal(1, OneOf<Token, Int>.first(token)))
                Assign(state.message, to: OneOf<Token, Payload>.second(
                    Payload.expression(type: "pl", src: OneOf<Token, Int>.first(Token.expression(type: "original", q: 2)))))
            }
            Do(Action.hasSharedField) {
                Guard(state.message.recordFields.contains("type"))
            }
            Do(Action.hasAbsentField) {
                Guard(state.message.recordFields.contains("absent"))
            }
            Do(Action.inspect) {
                Guard(state.message.recordFields.contains("src"))
                Guard(state.message.assuming(Payload.self).src.assuming(Token.self).q == 2)
            }
        }
    }
}

struct FormalUnionTests {
    @Test("An ordinary record selects the enum case without a contextual result type")
    func distinguishConcreteAndSymbolicValues() {
        typealias Token = RecordUnionFieldModel.Token
        typealias Message = OneOf<Token, Token>
        let token = Token(type: "tk", q: 2)
        let first = Message.first(token)
        let second = Message.second(token)
        #expect(first.firstValue == token)
        #expect(second.secondValue == token)
        let expression = Message.first(token.expr)
        #expect(expression.stateExpr == token.stateExpr)
    }

    @Test("Formal set membership follows the encoded value across union alternatives")
    func formalSetCoalescesOverlappingAlternatives() {
        typealias Element = OneOf<Int, Int>
        let values: FormalSet<Element> = [.first(1), .second(1), .second(2)]
        #expect(values.count == 2)
        #expect(values.contains(.first(2)))
    }

    @Test func nestedRecordSetsUseTheWholeRecordAsTheirIdentity() {
        typealias Token = RecordUnionFieldModel.Token
        typealias Message = OneOf<Token, OneOf<RecordUnionFieldModel.Payload, Token>>
        let token = Token(type: "tk", q: 2)
        let messages: FormalSet<Message> = [.first(token), .second(.second(token)), .first(Token(type: "tk", q: 3))]
        let values = messages.map(\.tlaValue)
        #expect(values.count == 2)
        #expect(Set(values) == [token.tlaValue, Token(type: "tk", q: 3).tlaValue])
    }

    @Test("a formal union keeps untagged values and decodes either declared shape")
    func formalUnionRoundTrips() {
        guard case .first(.first)? = OneOf<UnionMember, SetExpr<UnionMember>>(
            formalValue: .string("first")
        ) else {
            Issue.record("A member must decode as the first declared union shape.")
            return
        }
        guard case .second(let values)? = OneOf<UnionMember, SetExpr<UnionMember>>(
            formalValue: .set([.string("second")])
        ) else {
            Issue.record("A set must decode as the second declared union shape.")
            return
        }
        #expect(values.elements == [.second])
        #expect(OneOf<UnionMember, SetExpr<UnionMember>>(formalValue: .int(1)) == nil)
    }

    @Test("#spec preserves a labeled formal-union view through both construction paths")
    func generatedAlgorithmPreservesFormalUnion() throws {
        _ = try syntaxSpecification(GeneratedFormalUnionAlgorithm.self, in: "FormalUnionTests.swift")
    }

    @Test("record-union field guards distinguish alternatives in generated execution")
    func recordUnionFieldGuard() throws {
        var machine = try RecordUnionFieldModel.Machine.makeMachine()
        #expect(try machine.isEnabled(.consume))
        #expect(try machine.isEnabled(.hasTokenFields))
        #expect(try !machine.isEnabled(.hasPayloadFields))
        try machine.send(.consume)
        let queue = try #require(TLAStateProjection.Token(validating: "queue"))
        let snapshot = try machine.formalProjection(of: machine.snapshot)
        #expect(snapshot.value(for: queue) == .tuple([.tuple([.int(1), .record(["type": .string("tok"), "q": .int(1)])])]))
        #expect(try !machine.isEnabled(.hasTokenFields))
        #expect(try machine.isEnabled(.hasPayloadFields))
        #expect(machine.state.message == .second(.init(type: "pl", src: .first(.init(type: "original", q: 2)))))
        #expect(try machine.isEnabled(.inspect))
        #expect(try !machine.isEnabled(.consume))
    }

    @Test("a field-name test on a record union is true exactly for the alternatives that declare the field")
    func recordUnionFieldMembership() throws {
        var machine = try RecordUnionFieldModel.Machine.makeMachine()
        for _ in 0..<2 {
            #expect(try machine.isEnabled(.hasSharedField))
            #expect(try !machine.isEnabled(.hasAbsentField))
            if case .first = machine.state.message { try machine.send(.consume) }
        }
        #expect(machine.state.message == .second(.init(type: "pl", src: .first(.init(type: "original", q: 2)))))
    }

    @Test("a field-name test on a record union switches on the alternative and builds no set of names")
    func recordUnionFieldMembershipSource() throws {
        let compiled = try compiledFixture(RecordUnionFieldModel.self, in: "FormalUnionTests.swift")
        let members = try compiled.nativeMembers().map(\.description).joined(separator: "\n")
        #expect(!members.contains("_nativeRecordKeys"))
        // "q" belongs to the first alternative, "src" to the second, "type" to both and "absent" to neither.
        // The test reads the message from the snapshot (`state.state.message`) or, inside a step's one body, from the
        // step's own copy of the variable (`_value_message_<n>`).
        let pattern = #/switch (?:state\.state\.message|_value_message_[0-9]+) \{ case \.first\(_\): return (true|false)\s*case \.second\(_\): return (true|false)/#
        let answers = members.matches(of: pattern).map { [String($0.output.1), String($0.output.2)] }
        #expect(Set(answers) == Set([["true", "false"], ["false", "true"], ["true", "true"], ["false", "false"]]))
    }
}
