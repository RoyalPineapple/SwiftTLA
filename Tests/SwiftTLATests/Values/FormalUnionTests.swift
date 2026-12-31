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

/// `consume` takes the token out of a message that holds one and leaves a payload; `inspect` reads the token inside
/// the payload.
@TLAModel
struct RecordUnionFieldModel {
    struct Token: Hashable {
        let type: String
        let q: Int
    }

    struct Count: Hashable {
        let n: Int
    }

    struct Payload: Hashable {
        let type: String
        let src: OneOf<Token, Count>
    }

    private(set) var message: OneOf<Token, Payload> = OneOf<Token, Payload>.first(Token(type: "tok", q: 1))
    private(set) var queue: [Pair<Int, OneOf<Token, Count>>] = []

    @Action mutating func consume() throws {
        try #when(message.firstValue != nil)
        let token = message.firstValue!
        queue.append(Pair(first: 1, second: OneOf<Token, Count>.first(token)))
        message = OneOf<Token, Payload>.second(Payload(type: "pl", src: OneOf<Token, Count>.first(Token(type: "original", q: 2))))
    }

    @Action mutating func hasTokenFields() throws { try #when(message.firstValue != nil) }

    @Action mutating func hasPayloadFields() throws { try #when(message.secondValue != nil) }

    @Action mutating func inspect() throws {
        try #when(message.secondValue != nil && message.secondValue!.src.firstValue != nil
            && message.secondValue!.src.firstValue!.q == 2)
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

    @Test("record-union field guards distinguish alternatives in generated execution")
    func recordUnionFieldGuard() throws {
        var machine = try RecordUnionFieldModel(configuredWith: .init())
        #expect(try machine.isEnabled(.consume))
        #expect(try machine.isEnabled(.hasTokenFields))
        #expect(try !machine.isEnabled(.hasPayloadFields))
        try machine.send(.consume)
        let queue = try #require(TLAStateProjection.Token(validating: "queue"))
        let snapshot = try machine.formalProjection(of: machine.snapshot)
        #expect(snapshot.value(for: queue) == .tuple([.tuple([.int(1), .record(["type": .string("tok"), "q": .int(1)])])]))
        #expect(try !machine.isEnabled(.hasTokenFields))
        #expect(try machine.isEnabled(.hasPayloadFields))
        #expect(machine.message == .second(.init(type: "pl", src: .first(.init(type: "original", q: 2)))))
        #expect(try machine.isEnabled(.inspect))
        #expect(try !machine.isEnabled(.consume))
    }
}
