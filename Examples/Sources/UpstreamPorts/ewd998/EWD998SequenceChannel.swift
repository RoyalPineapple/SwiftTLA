// A token and payload messages occupy ordered inboxes. A receiver may take any entry.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/ewd998/EWD998Chan.tla
import SwiftTLA
import SwiftTLAMacros

@TLAName("EWD998Chan") @TLAModel
package struct EWD998SequenceChannel {
    package enum Color: String, CaseIterable, Sendable {
        case white, black
    }

    @TLATag("type")
    package enum Message: Hashable, Sendable {
        @TLAName("pl") case payload
        @TLAName("tok") case token(q: Int, color: Color)
    }
    package struct InboxSlot: Hashable, Sendable { package let node: Int; package let index: Int }
    package struct RingToken: Hashable, Sendable { package let pos: Int; package let q: Int; package let color: Color }
    @TLAName("N") package let n: Int

    private(set) package var active: TotalMap<Int, Bool>
    private(set) package var color: TotalMap<Int, Color>
    private(set) package var counter: TotalMap<Int, Int>
    private(set) package var inbox: TotalMap<Int, [Message]>

    init(n: Int) {
        self.n = n
        active = #anyOf(TotalMap.all(from: 0..<n, to: [true, false]))
        color = #anyOf(TotalMap.all(from: 0..<n, to: Color.allCases))
        counter = TotalMap(keys: 0..<n, repeating: 0)
        inbox = #anyOf(Set((0..<n).map { holder in Self.initialInbox(n, tokenHolder: holder) }))
    }

    static func initialInbox(_ count: Int, tokenHolder: Int) -> TotalMap<Int, [Message]> {
        let token = Message.token(q: 0, color: Color.black)
        return TotalMap(keys: 0..<count) { node in node == tokenHolder ? [token] : [Message]() }
    }

    static func isToken(_ message: Message) -> Bool {
        if case .token = message { true } else { false }
    }

    static func tokenCount(_ message: Message) -> Int {
        switch message {
        case .token(let q, _): q
        case .payload: 0
        }
    }

    static func tokenColor(_ message: Message) -> Color {
        switch message {
        case .token(_, let carried): carried
        case .payload: Color.white
        }
    }

    var nodes: Range<Int> { 0..<n }
    var passers: Range<Int> { 1..<n }
    @Assumption var validPopulation: Bool { n > 0 }

    @TLAName("InitiateProbe") @Action mutating func initiate() throws {
        let index = try #oneOf(0..<inbox[0].count)
        let message = inbox[0][index]
        try #when(Self.isToken(message))
        try #when(Self.tokenColor(message) == .black || color[0] == .black || counter[0] + Self.tokenCount(message) != 0)
        inbox[n - 1].append(Message.token(q: 0, color: .white))
        inbox[0].remove(at: index)
        color[0] = .white
    }

    @TLAName("PassToken") @Action mutating func pass(@In(\Self.passers) i: Int) throws {
        try #when(!active[i])
        let index = try #oneOf(0..<inbox[i].count)
        let message = inbox[i][index]
        try #when(Self.isToken(message))
        let forwarded = Message.token(q: Self.tokenCount(message) + counter[i],
                                      color: color[i] == .black ? .black : Self.tokenColor(message))
        inbox[i - 1].append(forwarded)
        inbox[i].remove(at: index)
        color[i] = .white
    }

    @Fairness var probing: FairnessRule<Action> { .weak(anyOf: [.initiate, .pass]) }

    @TLAName("SendMsg") @Action mutating func send(@In(\Self.nodes) i: Int) throws {
        try #when(active[i])
        let recipient = try #oneOf(nodes.filter { $0 != i })
        counter[i] += 1
        inbox[recipient].append(Message.payload)
    }

    @TLAName("RecvMsg") @Action mutating func receive(@In(\Self.nodes) i: Int) throws {
        let index = try #oneOf(0..<inbox[i].count)
        try #when(inbox[i][index] == Message.payload)
        counter[i] -= 1
        color[i] = .black
        active[i] = true
        inbox[i].remove(at: index)
    }

    @TLAName("Deactivate") @Action mutating func deactivate(@In(\Self.nodes) i: Int) throws {
        try #when(active[i])
        active[i] = false
    }

    static func payloadCount(_ messages: [Message]) -> Int { messages.filter { $0 == Message.payload }.count }

    var pending: TotalMap<Int, Int> {
        TotalMap(keys: nodes) { node in Self.payloadCount(inbox[node]) }
    }

    var positions: Set<InboxSlot> {
        Set(nodes.flatMap { node in (0..<inbox[node].count).map { index in InboxSlot(node: node, index: index) } })
    }
    var tokenPositions: Set<InboxSlot> {
        positions.filter { position in Self.isToken(inbox[position.node][position.index]) }
    }

    @Constraint var boundedMessages: Bool {
        nodes.allSatisfy { node in Self.payloadCount(inbox[node]) < 3 && counter[node] <= 3 }
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        Set(active.keys) == Set(nodes) && Set(counter.keys) == Set(nodes)
            && Set(color.keys) == Set(nodes) && Set(inbox.keys) == Set(nodes)
            && tokenPositions.count == 1
    }

    var tokenPosition: InboxSlot { #choose(from: tokenPositions) { _ in true } }
    var token: Message { inbox[tokenPosition.node][tokenPosition.index] }
    var projectedToken: RingToken {
        RingToken(pos: tokenPosition.node, q: Self.tokenCount(token), color: Self.tokenColor(token))
    }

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
