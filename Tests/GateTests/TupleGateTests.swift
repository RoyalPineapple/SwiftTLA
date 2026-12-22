import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

@Suite struct TupleGateTests {
    @Test func graphCheckerPendingItemsRetainTheirUpstreamOrder() throws {
        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Examples/Sources/UpstreamPorts/TLC")
        let sources = try ["AbstractGraphChecker.swift", "OrderedGraphChecker.swift"].map { name in
            (name, try String(contentsOf: directory.appendingPathComponent(name), encoding: .utf8))
        }
        let result = Gate.check(sources: sources)
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let abstract = try #require(result.models.first { $0.name.swift == "AbstractGraphChecker" })
        let ordered = try #require(result.models.first { $0.name.swift == "OrderedGraphChecker" })
        let successors = try #require(abstract.fields.first { $0.name.swift == "successors" })
        guard case .set(.record(let pending)) = successors.type else {
            Issue.record("Expected a set of triples")
            return
        }
        #expect(pending.isTuple)
        #expect(pending.fields.map(\.name) == ["first", "second", "third"])
        #expect(pending.fields.map(\.type) == [.int, .int, .int])
        let target = try abstract.exported().tla
        #expect(target.contains("<<level(node2, L) + 1, target, node2>>"))
        #expect(target.contains("item[1]") && target.contains("item[2]") && target.contains("item[3]"))
        #expect(target.contains("Len(member) = 3"))
        #expect(try ordered.exported().tla.contains("INSTANCE TestMCReachability WITH"))
    }

    @Test func tuplePositionsAndNamedPropertiesAreDifferent() throws {
        let source = """
            @TLAModel struct Tuples {
                struct Point: Hashable, Sendable { let first: Int; let second: Bool }
                typealias Item = SwiftTLA.Triple<Int, Bool, String>
                private(set) var item: Item = Item(first: 7, second: true, third: "start")
                private(set) var point = Point(first: 0, second: false)
                @Action mutating func copy() {
                    point = Point(first: item.first, second: item.second)
                    item = Triple(first: 3, second: false, third: item.third)
                }
                @Invariant var valid: Bool { point.first >= 0 }
            }
            """
        let result = Gate.check(source: source, file: "Tuples.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let tla = try #require(result.models.first).exported().tla
        #expect(tla.contains("item[1]") && tla.contains("item[2]") && tla.contains("item[3]"))
        #expect(tla.contains("point.first"))
        #expect(tla.contains("Len(item) = 3"))
    }

    @Test func aRecordNamedLikeTupleElementsCannotBecomeATuple() {
        let fields = [ModelType.Record.Field(name: "first", type: .int), .init(name: "second", type: .bool)]
        let pair = ModelType.record(.init(tuple: "Pair", fields: fields))
        let point = ModelType.record(.init(name: "Point", fields: fields))
        #expect(!pair.canProject(to: point))
        #expect(!point.canProject(to: pair))
        #expect(!ModelType.set(pair).canProject(to: .set(point)))
    }

    @Test(arguments: [
        "Triple<Int, Int>(first: 1, second: 2)",
        "Triple(second: 2, first: 1, third: 3)",
        "Triple<Int, Int, Bool>(first: 1, second: 2, third: 3)"
    ])
    func invalidTupleConstructionsAreRefused(_ value: String) {
        let source = """
            @TLAModel struct Invalid {
                private(set) var item = \(value)
                @Action mutating func tick() {}
            }
            """
        #expect(!Gate.check(source: source, file: "Invalid.swift").diagnostics.isEmpty)
    }
}
