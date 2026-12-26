import SwiftParser
import SwiftSyntax
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

/// The machine checks a turn's assertions on a copy of the step before it runs the author's method, so every
/// assertion the turn can reach must be one the copy finds. What it cannot find is refused.
struct AssertionSiteTests {
    private func refusals(_ members: String) -> [String] {
        let source = "@TLAModel struct M {\n    private(set) var x = 0\n\(members)\n}\n"
        return Gate.check(source: source, file: "M.swift").diagnostics.map(\.message)
    }

    @Test("A helper with a result that asserts is refused where a turn calls it")
    func assertingValueHelper() {
        let found = refusals("""
            @Process private static func run() async throws { try await a() }
            @Step private mutating func a() { if ok() { x = 1 } }
            private func ok() -> Bool {
                assert(x < 3)
                return true
            }
            """)
        #expect(found.contains("`ok` asserts, so it is a private helper with no result or attributes, called on its own line."))
    }

    @Test("An assertion with a message is refused even when the turn's body cannot be resolved")
    func messageInUnresolvedBody() throws {
        let source = """
            @TLAModel struct M {
                private(set) var x = 0
                @Process private static func run() async throws { try await a() }
                @Step private mutating func a() {
                    x = Sibling.limit
                    assert(x > 0, "positive")
                }
            }
            """
        let model = try #require(Parser.parse(source: source).statements.first?.item.as(StructDeclSyntax.self))
        let checked = Gate.check(declaration: model)
        #expect(checked.diagnostics.map(\.message).contains("Write `assert(condition)` with a Boolean condition."))
    }

    @Test("An assertion in the step and one in a statement helper reached through self are both sites")
    func qualifiedAndSelfHelper() throws {
        let source = """
            @TLAModel struct M {
                private(set) var x = 0
                @Process private static func run() async throws { try await a() }
                @Step private mutating func a() {
                    x = 1
                    assert(x == 1)
                    self.check()
                }
                private func check() { assert(x == 1) }
            }
            """
        let result = Gate.check(source: source, file: "M.swift")
        #expect(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let turn = try #require(result.models.first?.processes.first?.plan?.turns.first)
        #expect(turn.assertions.count == 2)
    }

    /// Swift stops at a false assert, so the exported action takes no step past one, as the check takes none: a state
    /// only a false assert reaches is in neither graph. The `_defined` invariant still reports it at the state before.
    @Test("The exported action stops at a false assert, in a branch of a choice and at the end of a plain action")
    func exportStopsAtAFalseAssert() throws {
        let source = """
            @TLAModel struct M {
                private(set) var n = 0
                private(set) var k = 0
                @Process private static func run() async throws {
                    while true { try await go() }
                }
                @Step private mutating func go() throws {
                    try #when(n < 2)
                    let x = try #oneOf([1, 2])
                    n += 1
                    k = x
                    if x == 2 { assert(n < 2) }
                }
                @Action mutating func up() throws {
                    try #when(k < 3)
                    k += 1
                    assert(k < 3)
                }
            }
            """
        let result = Gate.check(source: source, file: "M.swift")
        #expect(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let tla = try #require(result.models.first).exported().tla
        #expect(tla.contains("IF x = 2 THEN n + 1 < 2 /\\ n' = n + 1"), "\(tla)")
        #expect(tla.contains("/\\ k + 1 < 3\n    /\\ k' = k + 1"), "\(tla)")
    }
}
