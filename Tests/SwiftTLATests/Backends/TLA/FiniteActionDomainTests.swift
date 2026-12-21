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
}
