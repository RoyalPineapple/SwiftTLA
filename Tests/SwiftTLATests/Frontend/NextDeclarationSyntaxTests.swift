import Testing

struct NextDeclarationSyntaxTests {
    @Test("The action relation uses the invocation order and never defines Next in terms of itself")
    func nextDefinitions() throws {
        func checked(_ actions: String) throws -> CheckedTurn {
            try CheckedTurn(source: """
                @TLAModel struct Counter {
                    private(set) var x = 0
                    \(actions)
                }
                """, declaration: "Counter")
        }
        let tick = "@Action mutating func Tick() { x += 1 }"
        let reset = "@Action mutating func Reset() { x = 0 }"
        #expect(try checked("").definition("Next") == "FALSE")
        #expect(try checked(tick).definition("Next") == "Tick")
        let both = try checked(tick + "\n" + reset)
        #expect(try both.definition("Next").split(whereSeparator: \.isWhitespace) == [#"\/"#, "Tick", #"\/"#, "Reset"])
        let reserved = try checked("@Action mutating func Next() { x += 1 }")
        #expect(try reserved.definition("Next") == "x' = x + 1")
        #expect(try reserved.definition("Next2") == "Next")
        #expect(try reserved.definition("Spec") == #"Init /\ [][Next2]_x"#)
    }
}
