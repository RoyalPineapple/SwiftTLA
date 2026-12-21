import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct ArrayPrefixGateTests {
    private func exported(_ source: String) throws -> String {
        let result = Gate.check(source: source, file: "Arrays.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        return try #require(result.models.first).exported().tla
    }

    @Test func formalPrefixesAndSwiftPrefixesHaveDifferentBounds() throws {
        let source = """
            @TLAModel struct Prefixes {
                private(set) var values = [1, 2]
                @Action mutating func formal(@In(-1...3) length: Int) { values = values.prefix(length: length) }
                @Action mutating func standard(@In(-1...3) count: Int) { values = Array(values.prefix(count)) }
            }
            """
        let tla = try exported(source)
        #expect(tla.contains("IF length < 0 THEN 0 ELSE length"))
        #expect(tla.contains("length <= Len(values)"))
        #expect(tla.contains("IF count <= Len(values) THEN count ELSE Len(values)"))
        #expect(tla.contains("count >= 0"))
    }

    @Test func aSumConsumesOneElementOfANonEmptySequence() throws {
        let source = """
            @TLAModel struct Sums {
                private(set) var values = [1, 2]
                static func total(_ items: [Int]) -> Int {
                    items.isEmpty ? 0 : items[0] + total(Array(items.dropFirst()))
                }
                @Invariant var correct: Bool { Self.total(values.prefix(length: 2)) == 3 }
            }
            """
        let tla = try exported(source)
        #expect(tla.contains("RECURSIVE total(_)"))
        #expect(tla.contains("IF Len(items) = 0 THEN 0"))
        #expect(tla.contains("total(SubSeq(items, 2, Len(items)))"))
        #expect(tla.contains("2 <= Len(values)"))
    }

    @Test(arguments: [
        "total(Array(items.dropFirst()))",
        "items.isEmpty ? total(Array(items.dropFirst())) : 0",
        "items.isEmpty ? 0 : total(items)",
        "items.isEmpty ? 0 : total(Array(items.dropFirst())) + total(items)"
    ])
    func everyRecursiveCallMustShortenTheArray(body: String) {
        let source = """
            @TLAModel struct NonDecreasing {
                private(set) var value = 0
                static func total(_ items: [Int]) -> Int { \(body) }
            }
            """
        let result = Gate.check(source: source, file: "NonDecreasing.swift")
        #expect(result.models.isEmpty)
        #expect(result.diagnostics.contains { $0.message.contains("`total` calls itself") })
    }
}
