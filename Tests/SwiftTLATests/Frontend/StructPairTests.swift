import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

@Suite("Same-type pair members retain their positions")
struct StructPairTests {
    @Test("Inferred and explicit Pair construction keep tuple shape and member order")
    func preservesPairMembers() throws {
        var machine = try OrderedPairModel.Machine.makeMachine()
        #expect(machine.state.coordinates == [Pair(first: 2, second: 7)])
        try machine.send(.encode)
        #expect(machine.state.encoded == 72)

        let model = try compiledFixture(OrderedPairModel.self, in: "StructPairFixtures.swift")
        let source = try model.render().tlaBundle.root.tla
        #expect(source.contains("<<2, 7>>"))
        #expect(source.contains("[1]"))
        #expect(source.contains("[2]"))
    }
}
