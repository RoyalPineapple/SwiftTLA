import SwiftTLA
import UpstreamParity
import Testing

struct FormalUnicodeKeyTransitionTests {
    private func renderModel() throws -> any GraphSpecification {
        let check = CheckRequest<FormalUnicodeKeyTransition.Machine>("UnicodeKeys", checking: [.ReadsOneKey])
        return try checkedScenario(check, in: "FormalUnicodeKeyTransitionFixtures.swift")
    }

    @Test("a decomposed key and its composed spelling are one dictionary entry")
    func canonicallyEquivalentKeysAreOne() throws {
        let composed = "é"
        let decomposed = "e\u{301}"
        var machine = try FormalUnicodeKeyTransition.Machine.makeMachine()
        #expect(machine.state.values.count == 1)
        #expect(machine.state.values[composed] == 10)
        #expect(machine.state.values[decomposed] == 10)
        try machine.send(.update)
        #expect(machine.state.updated)
        #expect(machine.state.values.count == 1)
        #expect(machine.state.values[composed] == 21)

        let rendered = try renderModel()
        let tla = try rendered.tlaBundle(checking: ["ReadsOneKey"], checkDeadlock: false).tla
        let invariant = try #require(tla.split(separator: "\n").first { $0.hasPrefix("ReadsOneKey == ") })
        #expect(invariant.contains(TLAValue.string("é").description))
        #expect(!tla.contains("65CC81"))
    }

    @Test("configured TLC checks the one Unicode dictionary entry before and after the write", .enabled(if: pinnedTLCIsInstalled))
    func oneUnicodeKeyInTLC() throws {
        let (distinct, stdout) = try pinnedTLCDistinctStates(renderModel(), id: "formal-unicode-key-transition",
                                                          checking: ["ReadsOneKey"])
        try #require(distinct == 2, "\(stdout)")
        print("Semantic probe · unicode-keys · TLC=completed")
    }
}
