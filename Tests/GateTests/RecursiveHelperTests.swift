import Foundation
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct RecursiveHelperTests {
    @Test func alternatingCallsNeedTheSameProgressMeasure() throws {
        let text = """
            @TLAModel struct Alternating {
                private(set) var value = 2
                static func even(_ n: Int) -> Bool { n == 0 ? true : odd(n - 1) }
                static func odd(_ n: Int) -> Bool { n == 0 ? false : even(n - 1) }
                @Invariant var consistent: Bool { Self.even(value) != Self.odd(value) }
            }
            """
        let tla = try export(text).tla
        for name in ["even", "odd"] {
            #expect(tla.contains("RECURSIVE \(name)(_)"))
            #expect(tla.contains("IF n > 0 THEN \(name)(n - 1) ELSE Assert(FALSE"))
        }
        for change in ["even(n + 1)", "even(n - 2)"] {
            let mutant = text.replacingOccurrences(of: "even(n - 1)", with: change)
            #expect(Gate.check(source: mutant, file: "Helpers.swift").diagnostics.contains { $0.message.contains("calls itself") })
        }
        // `odd` passing `n` on unchanged under its own guard is the other accepted pair: `even` takes the step, and
        // only `odd`'s guarded call checks progress, so calling `even` directly at the bound never asserts.
        let forwarding = try export(text.replacingOccurrences(of: "even(n - 1)", with: "even(n)")).tla
        #expect(forwarding.contains("IF n > 0 THEN even(n) ELSE Assert(FALSE"))
        #expect(forwarding.contains("THEN TRUE ELSE odd(n - 1)"))
        #expect(!forwarding.contains("THEN odd(n - 1) ELSE Assert(FALSE"))
        let shifted = text.replacingOccurrences(of: "n == 0 ? false", with: "n == 1 ? false")
        #expect(Gate.check(source: shifted, file: "Helpers.swift").diagnostics.contains { $0.message.contains("calls itself") })
    }

    private func export(_ text: String) throws -> ExportedModule {
        let result = Gate.check(source: text, file: "Helpers.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        return try #require(result.models.first).exported()
    }

    @Test func aRecursiveHelperAfterAnAssignmentUsesTheNewList() throws {
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Models/PrefixSum.swift")
        let result = try export(String(contentsOf: path, encoding: .utf8))
        #expect(result.tla.contains("RECURSIVE sum_function(_, _)"))
        #expect(result.tla.contains("RECURSIVE sum_function_defined(_, _)"))
        #expect(result.tla.contains("sum_function2(Len(entries) = 2)"))
        #expect(result.tla.contains("sum' = sum_function(Len(Append(entries,"))
        #expect(result.tla.contains("count > 0"))
        #expect(result.configuration.contains("INVARIANT add_defined"))
    }

    @Test func aLookupFollowsAFinitePath() throws {
        let result = try export("""
            @TLAModel struct Parents {
                private(set) var parent = [0, 1, 2]
                private func root(_ node: Int) -> Int {
                    node == 0 ? 0 : root(parent[node - 1])
                }
                @Action mutating func clear() { parent = [] }
                @Invariant var acyclic: Bool { parent.isEmpty || root(parent.count) == 0 }
            }
            """)
        #expect(result.tla.contains("RECURSIVE root(_, _, _)"))
        #expect(result.tla.contains("\\notin"))
        #expect(result.tla.contains("root(Len(parent), parent, {})"))
        #expect(result.configuration.contains("INVARIANT acyclic_defined"))
    }

    @Test func splittingAnIntervalChecksBothRecursiveBranches() throws {
        let result = try export("""
            @TLAModel struct Split {
                private(set) var size = 5
                private func width(from: Int, to: Int) -> Int {
                    let middle = from + (to - from) / 2
                    return to - from < 2 ? to - from : width(from: from, to: middle) + width(from: middle, to: to)
                }
                @Action mutating func clear() { size = 0 }
                @Invariant var correct: Bool { width(from: 0, to: size) == size }
            }
            """)
        #expect(result.tla.contains("middle < to"))
        #expect(result.tla.contains("from < middle"))
        #expect(result.tla.contains("width_defined(from, middle)"))
        #expect(result.tla.contains("width_defined(middle, to)"))
    }

    @Test func aScanAndDoublingHaveFiniteBounds() throws {
        let result = try export("""
            @TLAModel struct Scan {
                private(set) var markers = [1, 2, 4]
                private func find(_ i: Int) -> Int {
                    markers[i] > 3 ? i : find(i + 1)
                }
                private func grow(_ capacity: Int) -> Int {
                    capacity < 4 ? grow(capacity * 2) : capacity
                }
                @Action mutating func clear() { markers = [] }
                @Invariant var correct: Bool { markers.isEmpty || grow(find(0)) == 4 }
            }
            """)
        #expect(result.tla.contains("i < Len(current_markers)"))
        #expect(result.tla.contains("capacity /= 0"))
        #expect(result.tla.contains("grow(find(0, markers), \(Int.bitWidth - 1))"))
        #expect(result.configuration.contains("INVARIANT correct_defined"))
    }

    @Test func movingABoundAlongWithTheIndexDoesNotProveProgress() {
        let result = Gate.check(source: """
            @TLAModel struct Runaway {
                private(set) var value = 0
                private func walk(_ i: Int, to limit: Int) -> Int {
                    i == limit ? i : walk(i + 1, to: limit + 1)
                }
                @Action mutating func start() { value = walk(0, to: 1) }
            }
            """, file: "Runaway.swift")
        #expect(result.models.isEmpty)
        #expect(result.diagnostics.contains { $0.message.contains("`walk` calls itself") })
    }

    @Test func argumentLabelsDisambiguateHelpers() throws {
        let result = try export("""
            @TLAModel struct Offset {
                private(set) var number = 0
                private func move(left n: Int) -> Int { n - 1 }
                private func move(right n: Int) -> Int { n + 1 }
                @Action mutating func roundTrip() { number = move(left: move(right: number)) }
            }
            """)
        #expect(result.tla.contains("number' = move(move_function2(number))"))
    }
}
