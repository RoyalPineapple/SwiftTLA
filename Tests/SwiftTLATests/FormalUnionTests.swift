import Testing
import SwiftTLA
import SwiftTLAMacros

private enum UnionMember: String, FiniteTLAValueDomain {
    case first
    case second

    static var defaultValue: Self { .first }
    static let finiteValues: [UnionMember] = [.first, .second]

    var tlaValue: TLAValue { .string(rawValue) }
}

@TLAModel
private struct GeneratedFormalUnionAlgorithm {
    enum Node: String, CaseIterable, FiniteTLAValueDomain {
        case first
        case second

        static var defaultValue: Self { .first }
        static let finiteValues = allCases

        var tlaValue: TLAValue { .string(rawValue) }
    }

    private enum Label: String, CaseIterable {
        case inspect
        case collect
        case finish
    }

    static var spec: TLASpec {
        #spec("GeneratedFormalUnion") {
            let generatedFormalUnion = Algorithm(label: "GeneratedFormalUnion") {
                Each(Node.all, scoped: { _, scope in
                    let temporary: LocalVariable<OneOf<Node, SetExpr<Node>>> = scope.localVar(_name: "temporary", initial: OneOf<Node, SetExpr<Node>>.first(.first)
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
            generatedFormalUnion
        }
    }
}

@TLAModel
private struct RecordUnionFieldModel {
    struct Token: Hashable, Sendable {
        let type: String
        let q: Int
    }

    struct Payload: Hashable, Sendable {
        let type: String
        let src: OneOf<Token, Int>
    }

    private enum Step: String, CaseIterable { case consume, inspect, hasTokenFields, hasPayloadFields }

    static var spec: TLASpec {
        #spec("RecordUnionField") { scope in
            let message = scope.sharedVar(initial: OneOf<Token, Payload>.first(
                Token.expression(type: "tok", q: 1)))
            let queue = scope.sharedVar(initial: [Pair<Int, OneOf<Token, Int>>]())
            Do(Step.hasTokenFields) {
                Guard(message.recordFields == Set<String>(["q", "type", "q"]))
            }
            Do(Step.hasPayloadFields) {
                Guard(Set<String>(["src", "type"]) == message.recordFields)
            }
            Do(Step.consume) {
                Guard(message.recordFields.contains("q"))
                let token = message.assuming(Token.self)
                queue.append(Pair<Int, OneOf<Token, Int>>.literal(1, OneOf<Token, Int>.first(token)))
                Assign(message, to: OneOf<Token, Payload>.second(
                    Payload.expression(type: "pl", src: OneOf<Token, Int>.first(Token.expression(type: "original", q: 2)))))
            }
            Do(Step.inspect) {
                Guard(message.recordFields.contains("src"))
                Guard(message.assuming(Payload.self).src.assuming(Token.self).q == 2)
            }
        }
    }
}

struct FormalUnionTests {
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
        _ = try GeneratedFormalUnionAlgorithm.spec.compile()
    }

    @Test("record-union field guards distinguish alternatives in generated execution")
    func recordUnionFieldGuard() throws {
        var machine = try RecordUnionFieldModel.makeMachine()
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
}
