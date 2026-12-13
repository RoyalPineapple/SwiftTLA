import SwiftTLA
import Testing

struct FormalUnicodeKeyTransitionTests {
    private func renderModel() throws -> RenderedSpecification {
        try compiledFixture(FormalUnicodeKeyTransition.self, in: "FormalUnicodeKeyTransitionFixtures.swift").render()
    }

    @Test("updating a decomposed formal key leaves the composed key and encoding intact")
    func keepsExactUnicodeKeys() throws {
        let composed = FormalString(formalString: "é")
        let decomposed = FormalString(formalString: "e\u{301}")
        var machine = try FormalUnicodeKeyTransition.Machine.makeMachine()
        #expect(machine.state.values.count == 2)
        #expect(machine.state.values[composed] == 10)
        #expect(machine.state.values[decomposed] == 20)
        try machine.send(.update)
        #expect(machine.state.updated)
        #expect(machine.state.values.count == 2)
        #expect(machine.state.values[composed] == 10)
        #expect(machine.state.values[decomposed] == 21)

        let rendered = try renderModel()
        let lines = rendered.tlaBundle.root.tla.split(separator: "\n")
        let invariant = try #require(lines.first { $0.hasPrefix("ReadsBothKeys == ") })
        #expect(invariant.contains(#""__SwiftTLA_UTF8_V1__C3A9""#))
        #expect(invariant.contains(#""__SwiftTLA_UTF8_V1__65CC81""#))
        let action = try #require(rendered.actions.first { $0.sourceName == "update" })
        let update = try #require(lines.first { $0.hasPrefix("\(action.emittedBaseName) == ") })
        #expect(update.contains(#"[values EXCEPT ![(LET _checkedValue == "__SwiftTLA_UTF8_V1__65CC81" IN CASE _checkedValue \in STRING -> _checkedValue)] = 21]"#))
    }

    @Test("configured TLC checks both Unicode dictionary entries before and after the write", .enabled(if: pinnedTLCIsInstalled))
    func keepsExactUnicodeKeysInTLC() throws {
        let (distinct, stdout) = try pinnedTLCDistinctStates(renderModel(), id: "formal-unicode-key-transition",
                                                          checking: ["ReadsBothKeys"])
        try #require(distinct == 2, "\(stdout)")
        print("Semantic probe · unicode-keys · TLC=completed")
    }
}
