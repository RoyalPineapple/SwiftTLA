import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct QualifiedSetTests {
    @Test func aQualifiedSetUsesTheSameDomainAndOperations() throws {
        let model = try GateTests.model("""
            @TLAModel struct Members {
                private(set) var seen: Swift.Set<Int> = Swift.Set([4])
                private(set) var item: Int = #anyOf(Swift.Set<Int>([1, 3]))
                @Action mutating func add() { seen.insert(item) }
                @Action mutating func remove() { seen.remove(item) }
            }
            """)
        let tla = try model.exported().tla
        #expect(tla.contains("seen = {4}"))
        #expect(tla.contains("item \\in {1, 3}"))
        #expect(tla.contains("seen' = seen \\union {item}"))
        #expect(tla.contains("seen' = seen \\ {item}"))
    }

    @Test func qualifiedSetLookalikesAreNotStandardConstructors() {
        for constructor in ["Other.Set<Int>", "Swift.Set<Bool, Int>"] {
            let result = Gate.check(source: """
                @TLAModel struct Members {
                    private(set) var seen: Set<Int> = \(constructor)([4])
                }
                """, file: "Members.swift")
            #expect(!result.diagnostics.isEmpty)
        }
    }
}
