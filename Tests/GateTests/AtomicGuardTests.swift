import SwiftTLAExport
import Testing

struct AtomicGuardTests {
    @Test(arguments: [
        ("a += 1; try #when(a < 3)", "a + 1"),
        ("if a > 0 { a = 0 }; try #when(a < 3)", "0"),
        ("a = 1; if a > 0 { try #when(a < 3) }", "1")
    ])
    func aLateGuardTestsTheValueWrittenOnItsPath(body: String, value: String) throws {
        let model = try GateTests.model("""
            @TLAModel struct M {
                private(set) var a = 0
                @Action mutating func f() throws { \(body) }
            }
            """)
        let source = try model.exported().tla
        #expect(source.contains("\(value) < 3"), "\(source)")
    }

    @Test func anEmptyChoiceAfterAWriteDisablesTheWholeAction() throws {
        let model = try GateTests.model("""
            @TLAModel struct M {
                private(set) var value = 0
                @Action mutating func pick() throws {
                    value = 2
                    let chosen = try #oneOf(2..<value)
                    value += chosen
                }
            }
            """)
        let source = try model.exported().tla
        #expect(source.contains("\\E chosen \\in 2..2 - 1"), "\(source)")
        #expect(source.contains("2 + chosen"))
    }
}
