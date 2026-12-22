import SwiftTLA
import SwiftTLAGateCore
import Testing
@testable import UpstreamParity

struct FiniteActionDomainTests {
    @Test(arguments: [[Int](), [7], [7, 7]])
    func aConfiguredArrayCountDeterminesTheFiniteInputDomain(senders: [Int]) throws {
        let source = #"""
            @TLAModel struct WireChoice {
                let senders: [Int]
                private(set) var chosen = 0
                var wireOrNothing: ClosedRange<Int> { 0...senders.count }
                @Action mutating func choose(@In(\Self.wireOrNothing) first: Int) {
                    chosen = first
                }
            }
            """#
        let checked = Gate.check(source: source, file: "WireChoice.swift")
        try #require(checked.diagnostics.isEmpty, "\(checked.diagnostics)")
        let declaration = try #require(checked.models.first)
        let token = try #require(TLAStateProjection.Token(validating: "senders"))
        let settings = try TLAStateProjection(validating: [.init(token: token, value: .tuple(senders.map(TLAValue.int)))])
        let configured = try declaration.configured(with: settings)
        let first = try #require(configured.actions.first?.parameters.first)
        #expect(try configured.actionValues(first, after: []) == (0...senders.count).map(TLAValue.int))
    }

    /// `power(3)` with base 2 is 8, so the ranks are 0 through 7; a base of 0 stops the recursion at once.
    @Test(arguments: [(2, 8), (1, 1), (0, 0)])
    func aRecursiveHelperDeterminesTheFiniteInputDomain(base: Int, count: Int) throws {
        let source = #"""
            @TLAModel struct RankChoice {
                let base: Int
                private(set) var chosen = 0
                static func power(_ remaining: Int, base: Int) -> Int {
                    remaining == 0 ? 1 : base * power(remaining - 1, base: base)
                }
                var size: Int { base <= 0 || base / base != 1 ? 0 : Self.power(3, base: base) }
                var ranks: Range<Int> { 0..<size }
                @Action mutating func choose(@In(\Self.ranks) rank: Int) { chosen = rank }
            }
            """#
        let checked = Gate.check(source: source, file: "RankChoice.swift")
        try #require(checked.diagnostics.isEmpty, "\(checked.diagnostics)")
        let declaration = try #require(checked.models.first)
        let token = try #require(TLAStateProjection.Token(validating: "base"))
        let configured = try declaration.configured(with: TLAStateProjection(validating: [.init(token: token, value: .int(base))]))
        let rank = try #require(configured.actions.first?.parameters.first)
        #expect(try configured.actionValues(rank, after: []) == (0..<count).map(TLAValue.int))
    }
}
