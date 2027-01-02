import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct LocalFunctionTests {
    @Test func aLocalCallKeepsItsEnclosingParametersThroughShadowing() throws {
        let result = Gate.check(source: """
            @TLAModel struct Sum {
                private(set) var value = 2
                private func count(_ x: Int) -> Int { x + 1 }
                private func run(_ limit: Int) -> Int {
                    func count(_ n: Int) -> Int {
                        guard n != 0 else { return limit }
                        let limit = n
                        return count(n - 1) + limit
                    }
                    return count(self.count(limit))
                }
                @Action mutating func add() { value = run(value) }
            }
            """, file: "Sum.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        #expect(model.helpers.map(\.name.swift) == ["count", "run", "run.count"])
        let tla = try model.exported().tla
        #expect(tla.contains("RECURSIVE run_count(_, _)"))
        #expect(tla.contains("run_count(n - 1, limit)"))
        #expect(tla.contains("run_count(count(limit), limit)"))
    }

    @Test func nestedCallsCaptureOnlyTheirOwnEnclosingParameters() throws {
        let source = """
            @TLAModel struct Nested {
                private(set) var value = 2
                private func outer(_ x: Int) -> Int {
                    func plus(_ n: Int) -> Int { n + x }
                    func middle(_ y: Int) -> Int {
                        func inner(_ z: Int) -> Int { plus(z) + y }
                        return inner(3)
                    }
                    return middle(5)
                }
                @Action mutating func add() { value = outer(value) }
            }
            """
        let output = try GateTests.model(source).exported().tla
        #expect(output.contains("outer_middle_inner(z, y, x) == outer_plus(z, x) + y"))
        #expect(output.contains("outer_middle(y, x) == outer_middle_inner(3, y, x)"))
        #expect(output.contains("outer(x) == outer_middle(5, x)"))
        let escaped = source.replacingOccurrences(of: "return middle(5)", with: "return inner(5)")
        let invalid = Gate.check(source: escaped, file: "Nested.swift")
        #expect(invalid.models.isEmpty)
        #expect(invalid.diagnostics.contains { $0.message.contains("inner") })
    }

    @Test func aLocalHelperBelongsToItsActionOrClaim() throws {
        let source = """
            @TLAModel struct Local {
                private(set) var value = 2
                @Action mutating func add(@In(1...3) delta: Int) {
                    func adjusted(_ amount: Int) -> Int { amount + delta }
                    value = adjusted(value)
                }
                @Invariant var valid: Bool {
                    func adjusted(_ amount: Int) -> Int { amount - 1 }
                    return adjusted(value) >= 0
                }
            }
            """
        let output = try GateTests.model(source).exported().tla
        #expect(output.contains("add_adjusted(amount, delta) == amount + delta"))
        #expect(output.contains("add(delta) == value' = add_adjusted(value, delta)"))
        #expect(output.contains("valid_adjusted(amount) == amount - 1"))
        #expect(output.contains("valid == valid_adjusted(value) >= 0"))
        let escaped = source.replacingOccurrences(of: "func adjusted(_ amount: Int) -> Int { amount - 1 }", with: "")
        let invalid = Gate.check(source: escaped, file: "Local.swift")
        #expect(invalid.models.isEmpty)
        #expect(invalid.diagnostics.contains { $0.message.contains("adjusted") })
    }

    @Test func subtractingAnAbsentMemberCannotRecurseForever() throws {
        let result = Gate.check(source: """
            @TLAModel struct Sum {
                private(set) var value = 0
                private func run(_ values: Set<Int>) -> Int {
                    func count(_ remaining: Set<Int>) -> Int {
                        remaining.isEmpty ? 0 : count(remaining.subtracting([0])) + 1
                    }
                    return count(values)
                }
                @Action mutating func add() { value = run([1]) }
            }
            """, file: "Sum.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        let module = try model.exported()
        #expect(module.tla.contains("< Cardinality(remaining)"))
        #expect(module.tla.contains("No progress in run_count"))
        #expect(module.configuration.contains("INVARIANT add_defined"))
    }

    @Test(arguments: [
        "Prisoners/Prisoners", "SingleLaneBridge/SingleLaneBridge", "NanoBlockchain/NanoBlockchain",
        "dag-consensus/BlockDAGAssumptions", "dag-consensus/SailfishConsensus"
    ])
    func localRecursionInUpstreamExamples(_ example: String) throws {
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Examples/Sources/UpstreamPorts/" + example + ".swift")
        let result = Gate.check(source: try String(contentsOf: path, encoding: .utf8), file: path.path)
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        let module = try model.exported()
        #expect(module.tla.contains("RECURSIVE "))
    }

    @Test func fixedFloorsAndGrowingRecordFieldsBoundRecursiveCalls() throws {
        let result = Gate.check(source: """
            @TLAModel struct Paths {
                struct Path { let edges: [Int] }
                private(set) var value = 2
                private func check(_ n: Int) -> Bool {
                    func earlier(_ current: Int) -> Bool {
                        current == 0 || (-1..<current).contains { i in i == -1 || earlier(i) }
                    }
                    func extend(_ path: Path) -> Bool {
                        guard path.edges.count < n else { return true }
                        return extend(Path(edges: [n] + path.edges))
                    }
                    return earlier(n) && extend(Path(edges: []))
                }
                @Invariant var valid: Bool { check(value) }
            }
            """, file: "Paths.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        let tla = try model.exported().tla
        #expect(tla.contains("RECURSIVE check_earlier"))
        #expect(tla.contains("RECURSIVE check_extend"))
    }

    @Test(arguments: [
        "func walk(_ n: Int) -> Int { walk(n + 1) }",
        "func walk(_ ns: [Int]) -> Int { walk(ns + [0]) }",
        "func walk(_ n: Int) -> Int { let next = n + 1; return walk(next) }",
        "func walk(_ n: Int) -> Int { other(n) }; func other(_ n: Int) -> Int { walk(n) }",
        "func walk(_ n: Int) -> Int { unknown }",
        "func walk(_ n: Int) -> Int { walk(n) }",
        "func walk(_ n: Int) -> Bool { ((n - 2)..<n).contains { i in walk(i) } }"
    ])
    func unusedFunctionsStillNeedAValidBodyAndBound(_ declaration: String) {
        let result = Gate.check(source: """
            @TLAModel struct Runaway {
                private(set) var value = 2
                private func run(_ x: Int) -> Int {
                    \(declaration)
                    return x
                }
                @Action mutating func add() { value = run(value) }
            }
            """, file: "Runaway.swift")
        #expect(result.models.isEmpty)
        #expect(!result.diagnostics.isEmpty)
    }

    @Test func localNamesEndWithTheEnclosingHelper() throws {
        let result = Gate.check(source: """
            @TLAModel struct Counter {
                private(set) var value = 2
                private func run() -> Int {
                    func next() -> Int { value + 1 }
                    return next()
                }
                @Action mutating func add() { value = next() }
            }
            """, file: "Counter.swift")
        // The gate does not find `next` from the action, so the action runs as untranslated Swift, where the compiler
        // finds no `next` either.
        let add = try #require(result.models.first?.actions.first { $0.name.swift == "add" })
        guard case .untranslated? = add.body.first else {
            Issue.record("`next` resolved outside its helper: \(add.body)")
            return
        }
    }
}
