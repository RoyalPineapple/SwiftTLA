import Foundation
import Testing
import TLAPlusParser
import TLAPlusSyntax

struct GeneratedRefinementSyntaxTests {
    @Test("An instance in a comment cannot supply the live refinement, and swapping two valid substitutions changes it")
    func bindsActualInstance() throws {
        let source = """
            @TLAModel struct Target {
                private(set) var b = 0
                private(set) var a = 0
                @Action mutating func tick() { b += 1 }
            }
            @TLAModel struct Host {
                private(set) var x = 0
                private(set) var y = 0
                @Action mutating func tick() { y += 1 }
                @TLAName("Check") @Refinement(behavior: .initialAndNext) var copy: Target { Target(b: y, a: x) }
            }
            """
        func instances(_ text: String) throws -> [String] {
            let parsed = TLAPlusParser.Parser.parse(source: text)
            try #require(!parsed.hasError)
            return parsed.module.units.compactMap { $0.as(ModuleDefinitionDeclSyntax.self)?.trimmedDescription }
        }
        let original = try CheckedTurn(source: source, declaration: "Host")
        let swapped = try CheckedTurn(source: source.replacingOccurrences(of: "b: y, a: x", with: "b: x, a: y"), declaration: "Host")
        let expected = "Check_target == INSTANCE Target WITH b <- y, a <- x"
        let changed = "Check_target == INSTANCE Target WITH b <- x, a <- y"
        #expect(try instances(original.bundle.tla) == [expected])
        #expect(try instances(swapped.bundle.tla) == [changed])
        let decoy = swapped.bundle.tla.replacingOccurrences(of: changed, with: "(* \(expected) *)\n\(changed)")
        #expect(try instances(decoy) == [changed])
        #expect(try original.definition("Check") == #"Check_target!Init /\ [][Check_target!Next]_Check_state"#)
        #expect(try original.definition("Check_state") == "<<y, x>>")
        #expect(try swapped.definition("Check_state") == "<<x, y>>")
    }
}
