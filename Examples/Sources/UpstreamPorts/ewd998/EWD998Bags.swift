// Safra's termination detection as one fair process per node. Each node's network channel is a bag of messages.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/ewd998/EWD998PCal.tla
import SwiftTLA
import SwiftTLAMacros

@TLAName("EWD998PCal") @TLAModel
package struct EWD998Bags {
    package enum Color: String, CaseIterable, Sendable {
        case white, black
    }

    /// The token as EWD998 sees it: where it is, its count and its color.
    package struct Token: Hashable, Sendable {
        package let pos: Int
        package let q: Int
        package let color: Color
    }

    @TLATag("type")
    package enum Message: Hashable, Sendable {
        @TLAName("pl") case payload
        @TLAName("tok") case token(q: Int, color: Color)
    }

    /// A bag of messages: each message present maps to how many copies of it are in flight.
    package typealias Bag = [Message: Int]

    /// The five branches of the published process body.
    package enum Move: CaseIterable, Sendable {
        case send, receive, deactivate, passToken, initiateToken
    }

    @TLAName("N") package let n: Int

    private(set) package var network: TotalMap<Int, Bag>
    private(set) package var active: TotalMap<Int, Bool>
    private(set) package var color: TotalMap<Int, Color>
    private(set) package var counter: TotalMap<Int, Int>

    init(n: Int) {
        self.n = n
        network = TotalMap(keys: 0..<n) { node in node == 0 ? [Message.token(q: 0, color: .black): 1] : [:] }
        active = #anyOf(TotalMap.all(from: 0..<n, to: [true, false]))
        color = TotalMap(keys: 0..<n, repeating: .black)
        counter = TotalMap(keys: 0..<n, repeating: 0)
    }

    var nodes: Range<Int> { 0..<n }
    @TLAName("NAssumption") @Assumption var validPopulation: Bool { n > 0 }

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

    private mutating func add(_ message: Message, to node: Int) {
        network[node].updateValue(network[node][message, default: 0] + 1, forKey: message)
    }

    private mutating func drop(_ message: Message, at node: Int) {
        if network[node][message, default: 0] > 1 {
            network[node].updateValue(network[node][message, default: 0] - 1, forKey: message)
        } else {
            network[node].removeValue(forKey: message)
        }
    }

    @Fair(.each) @TLAName("node") @Action mutating func step(@In(\Self.nodes) node: Int) throws {
        let move = try #oneOf(Move.allCases)
        switch move {
        case .send:
            try #when(active[node])
            let recipient = try #oneOf(nodes.filter { other in other != node })
            add(Message.payload, to: recipient)
            counter[node] += 1
        case .receive:
            let message = try #oneOf(Set(network[node].keys))
            try #when(message == Message.payload)
            counter[node] -= 1
            active[node] = true
            color[node] = .black
            drop(message, at: node)
        case .deactivate:
            active[node] = false
        case .passToken:
            try #when(node != 0)
            let token = try #oneOf(Set(network[node].keys))
            try #when(Self.isToken(token) && !active[node])
            drop(token, at: node)
            add(Message.token(q: Self.tokenCount(token) + counter[node],
                              color: color[node] == .black ? .black : Self.tokenColor(token)), to: node - 1)
            color[node] = .white
        case .initiateToken:
            try #when(node == 0)
            let token = try #oneOf(Set(network[node].keys))
            try #when(Self.isToken(token)
                      && (color[node] == .black || Self.tokenCount(token) + counter[node] != 0 || Self.tokenColor(token) == .black))
            drop(token, at: node)
            add(Message.token(q: 0, color: .white), to: n - 1)
            color[node] = .white
        }
    }

    @TLAName("StateConstraint") @Constraint var boundedCounters: Bool { nodes.allSatisfy { node in counter[node] < 3 } }

    var tokenPosition: Int { #choose(from: Set(nodes)) { node in Set(network[node].keys).contains { message in Self.isToken(message) } } }
    var tokenMessage: Message { #choose(from: Set(network[tokenPosition].keys)) { message in Self.isToken(message) } }

    var token: Token {
        Token(pos: tokenPosition, q: Self.tokenCount(tokenMessage), color: Self.tokenColor(tokenMessage))
    }

    var pending: TotalMap<Int, Int> { TotalMap(keys: nodes) { node in network[node][Message.payload, default: 0] } }

    // Upstream leaves out EWD998's fairness: its system actions have no counterpart here to be fair to.
    @TLAName("EWD998Spec") @Refinement(behavior: .initialAndNext) var safra: SafraTerminationDetectionModel {
        SafraTerminationDetectionModel(n: n, active: active, color: SwiftTLA.formalProjection(color), counter: counter,
                                       pending: pending, token: SwiftTLA.formalProjection(token))
    }
}
