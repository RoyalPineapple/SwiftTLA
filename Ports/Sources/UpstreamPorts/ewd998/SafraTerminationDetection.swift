// Safra's token collects signed message counts around a ring to detect distributed termination.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/ewd998/EWD998.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("EWD998") @TLAModel
package struct SafraTerminationDetectionModel {
    package enum Color: String, CaseIterable, Sendable {
        case white, black
    }

    package struct Token: Hashable, Sendable {
        package let pos: Int
        package let q: Int
        package let color: Color
    }

    @TLAName("N") package let n: Int

    private(set) package var active: [Int: Bool]
    private(set) package var color: [Int: Color]
    private(set) package var counter: [Int: Int]
    private(set) package var pending: [Int: Int]
    private(set) package var token: Token

    init(n: Int) {
        self.n = n
        active = #anyOf(Dictionary.all(from: 0..<n, to: [true, false]))
        color = #anyOf(Dictionary.all(from: 0..<n, to: Color.allCases))
        counter = Dictionary(uniqueKeysWithValues: (0..<n).map { node in (node, 0) })
        pending = Dictionary(uniqueKeysWithValues: (0..<n).map { node in (node, 0) })
        token = #anyOf(Set((0..<n).map { position in Token(pos: position, q: 0, color: Color.black) }))
    }

    var nodes: Range<Int> { 0..<n }
    var passers: Range<Int> { 1..<n }

    @Assumption var validPopulation: Bool { n > 0 }

    @TLAName("InitiateProbe") @Action mutating func initiateProbe() throws {
        try #when(token.pos == 0 && (token.color == .black || color[0]! == .black || counter[0]! + token.q > 0))
        token = Token(pos: n - 1, q: 0, color: .white)
        color[0] = .white
    }

    @TLAName("PassToken") @Action mutating func passToken(@In(\Self.passers) node: Int) throws {
        try #when(!active[node]! && token.pos == node)
        token = Token(pos: node - 1, q: token.q + counter[node]!, color: color[node]! == .black ? .black : token.color)
        color[node] = .white
    }

    @Fairness var probing: FairnessRule<Action> { .weak(anyOf: [.initiateProbe, .passToken]) }

    @TLAName("SendMsg") @Action mutating func sendMessage(@In(\Self.nodes) sender: Int) throws {
        try #when(active[sender]!)
        let recipient = try #oneOf(nodes)
        try #when(recipient != sender)
        counter[sender] = counter[sender]! + 1
        pending[recipient] = pending[recipient]! + 1
    }

    @TLAName("RecvMsg") @Action mutating func receiveMessage(@In(\Self.nodes) recipient: Int) throws {
        try #when(pending[recipient]! > 0)
        pending[recipient] = pending[recipient]! - 1
        counter[recipient] = counter[recipient]! - 1
        color[recipient] = .black
        active[recipient] = true
    }

    @TLAName("Deactivate") @Action mutating func deactivate(@In(\Self.nodes) node: Int) throws {
        try #when(active[node]!)
        active[node] = false
    }

    @Constraint var boundedMessages: Bool {
        token.q <= 9 && nodes.allSatisfy { node in counter[node]! <= 3 && pending[node]! <= 3 }
    }
    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        Set(active.keys) == Set(nodes) && Set(color.keys) == Set(nodes)
            && nodes.allSatisfy { node in Set([true, false]).contains(active[node]!) && Color.allCases.contains(color[node]!) }
            && Set(counter.keys) == Set(nodes) && Set(pending.keys) == Set(nodes)
            && nodes.allSatisfy { node in pending[node]! >= 0 } && nodes.contains(token.pos)
    }

    var inFlight: Int { sum(pending, over: Set(nodes)) }
    var detected: Bool {
        token.pos == 0 && token.color == .white && token.q + counter[0]! == 0
            && color[0]! == .white && !active[0]!
    }
    var passed: Range<Int> { (token.pos + 1)..<n }
    var remaining: ClosedRange<Int> { 0...token.pos }

    @TLAName("TerminationDetection") @Invariant var detectsOnlyTermination: Bool {
        !detected || (inFlight == 0 && nodes.allSatisfy { node in !active[node]! })
    }
    @TLAName("Inv") @Invariant var invariant: Bool {
        inFlight == sum(counter, over: Set(nodes))
            && ((passed.allSatisfy { node in !active[node]! }
                    && token.q == (token.pos == n - 1 ? 0 : sum(counter, over: Set(passed))))
                || sum(counter, over: Set(remaining)) + token.q > 0
                || remaining.contains { node in color[node]! == .black }
                || token.color == .black)
    }
}

package enum SafraTerminationDetectionChecks {
    package typealias Run = SafraTerminationDetectionModel.Machine.ValidationScenario

    package static var small: Run {
        get throws {
            .run("Small",
                     configuration: .init(n: 3),
                     checking: [.TypeOK, .TerminationDetection, .Inv],
                     deadlock: nil)
        }
    }
}
