// A token and payload messages occupy ordered inboxes. A receiver may take any entry.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/ewd998/EWD998Chan.tla
import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "EWD998Chan")
package struct EWD998SequenceChannel {
    package enum Color: String, CaseIterable, Sendable {
        case white, black
    }

    package struct Payload: Hashable, Sendable { package let type: String }
    package struct Token: Hashable, Sendable { package let type: String; package let q: Int; package let color: Color }
    package typealias Message = OneOf<Payload, Token>
    package struct RingToken: Hashable, Sendable { package let pos: Int; package let q: Int; package let color: Color }
    @TLAName("N") package let n: Int

    private(set) package var active: [Int: Bool]
    private(set) package var color: [Int: Color]
    private(set) package var counter: [Int: Int]
    private(set) package var inbox: [Int: [Message]]

    init(n: Int) {
        self.n = n
        active = anyOf(Dictionary.all(from: 0..<n, to: [true, false]))
        color = anyOf(Dictionary.all(from: 0..<n, to: Color.allCases))
        counter = Dictionary(uniqueKeysWithValues: (0..<n).map { node in (node, 0) })
        inbox = anyOf(Set((0..<n).map { holder in Self.initialInbox(n, tokenHolder: holder) }))
    }

    static func initialInbox(_ count: Int, tokenHolder: Int) -> [Int: [Message]] {
        let token: Message = OneOf<Payload, Token>.second(Token(type: "tok", q: 0, color: Color.black))
        return Dictionary(uniqueKeysWithValues: (0..<count).map { node in
            (node, node == tokenHolder ? [token] : [Message]())
        })
    }

    var nodes: Range<Int> { 0..<n }
    var passers: Range<Int> { 1..<n }
    @Assumption var validPopulation: Bool { n > 0 }

    @TLAName("InitiateProbe") @Action mutating func initiate() throws {
        let index = try oneOf(0..<inbox[0]!.count)
        let message = inbox[0]![index]
        try require(message.secondValue != nil)
        let token = message.secondValue!
        try require(token.color == .black || color[0]! == .black || counter[0]! + token.q != 0)
        inbox[n - 1]!.append(OneOf<Payload, Token>.second(Token(type: "tok", q: 0, color: .white)))
        inbox[0]!.remove(at: index)
        color[0] = .white
    }

    @TLAName("PassToken") @Action mutating func pass(@In(\Self.passers) i: Int) throws {
        try require(!active[i]!)
        let index = try oneOf(0..<inbox[i]!.count)
        let message = inbox[i]![index]
        try require(message.secondValue != nil)
        let token = message.secondValue!
        let forwarded = Token(type: "tok", q: token.q + counter[i]!, color: color[i]! == .black ? .black : token.color)
        inbox[i - 1]!.append(OneOf<Payload, Token>.second(forwarded))
        inbox[i]!.remove(at: index)
        color[i] = .white
    }

    @Fairness var probing: FairnessRule<Action> { .weak(anyOf: [.initiate, .pass]) }

    @TLAName("SendMsg") @Action mutating func send(@In(\Self.nodes) i: Int) throws {
        try require(active[i]!)
        let recipient = try oneOf(nodes.filter { $0 != i })
        counter[i] = counter[i]! + 1
        inbox[recipient]!.append(OneOf<Payload, Token>.first(Payload(type: "pl")))
    }

    @TLAName("RecvMsg") @Action mutating func receive(@In(\Self.nodes) i: Int) throws {
        let index = try oneOf(0..<inbox[i]!.count)
        try require(inbox[i]![index].firstValue != nil)
        counter[i] = counter[i]! - 1
        color[i] = .black
        active[i] = true
        inbox[i]!.remove(at: index)
    }

    @TLAName("Deactivate") @Action mutating func deactivate(@In(\Self.nodes) i: Int) throws {
        try require(active[i]!)
        active[i] = false
    }

    static func payloadCount(_ messages: [Message]) -> Int { messages.filter { $0.firstValue != nil }.count }

    var pending: [Int: Int] {
        Dictionary(uniqueKeysWithValues: nodes.map { node in (node, Self.payloadCount(inbox[node]!)) })
    }

    var positions: Set<Pair<Int, Int>> {
        Set(nodes.flatMap { node in (0..<inbox[node]!.count).map { index in Pair(first: node, second: index) } })
    }
    var tokenPositions: Set<Pair<Int, Int>> {
        positions.filter { position in inbox[position.first]![position.second].secondValue != nil }
    }

    @Constraint var boundedMessages: Bool {
        nodes.allSatisfy { node in Self.payloadCount(inbox[node]!) < 3 && counter[node]! <= 3 }
    }

    static func wellTyped(_ message: Message) -> Bool {
        let carriesToken = message.secondValue != nil
        return carriesToken
            ? message.secondValue!.type == "tok" && Color.allCases.contains(message.secondValue!.color)
            : message.firstValue!.type == "pl"
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        Set(active.keys) == Set(nodes) && Set(counter.keys) == Set(nodes)
            && Set(color.keys) == Set(nodes) && Set(inbox.keys) == Set(nodes)
            && tokenPositions.count == 1 && nodes.allSatisfy { node in
                Color.allCases.contains(color[node]!) && inbox[node]!.allSatisfy { message in Self.wellTyped(message) }
            }
    }

    var tokenPosition: Pair<Int, Int> { choose(from: tokenPositions) { _ in true } }
    var token: Token { inbox[tokenPosition.first]![tokenPosition.second].secondValue! }
    var projectedToken: RingToken { RingToken(pos: tokenPosition.first, q: token.q, color: token.color) }

    @TLAName("EWD998Spec") @Refinement var abstract: (
        configuration: SafraTerminationDetectionModel.Configuration, state: SafraTerminationDetectionModel.State
    ) {
        (configuration: .init(n: n),
         state: .init(active: active, color: SwiftTLA.formalProjection(color), counter: counter,
                      pending: SwiftTLA.formalProjection(pending), token: SwiftTLA.formalProjection(projectedToken)))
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
