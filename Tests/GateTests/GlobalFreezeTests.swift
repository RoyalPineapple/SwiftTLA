import Foundation
import SwiftTLAExport
import Testing

struct GlobalFreezeTests {
    private let source = """
        @TLAModel struct Jugs {
            @TLAName("first") private(set) var a = TotalMap(keys: ["jug"], repeating: 0)
            private(set) var b: [String: Int] = ["jug": 0]
            private(set) var count = 0
            @Action mutating func move() {
                a["jug"] = 2
                b["jug"] = 2
            }
        }
        """

    @Test func onlyAcceptedMovesCanSetTheFirstHitLevel() throws {
        let model = try GateTests.model(source)
        let plain = try model.exportedForComparison()
        #expect(!plain.tla.contains("TLCSet("))
        #expect(!plain.tla.contains("TLCGet("))
        let frozen = try model.exportedForComparison(freezing: ([("a", "first"), ("b", "b")], 2))
        let tla = frozen.tla
        #expect(tla.contains("ASSUME TLCSet(2, 0)"))
        #expect(tla.contains("ASSUME TLCSet(3, 0)"))
        #expect(tla.contains("TLCGet(\"config\").worker = 1"))
        #expect(tla.contains("TLCGet(\"config\").mode = \"bfs\""))
        #expect(tla.contains("TLCGet(\"level\") < TLCGet(2)"))
        #expect(tla.contains("TLCGet(\"level\") < TLCGet(3)"))
        let bound = try #require(tla.range(of: "b' = "))
        let first = try #require(tla.range(of: "first' = first"))
        let second = try #require(tla.range(of: "b' = b"))
        let update = try #require(tla.range(of: "TLCSet(2, TLCGet(\"level\") + 1)"))
        #expect(bound.lowerBound < first.lowerBound)
        #expect(first.lowerBound < second.lowerBound)
        #expect(second.lowerBound < update.lowerBound)
        #expect(tla.contains("DOMAIN first'"))
        #expect(tla.contains("DOMAIN b'"))
        #expect(tla.contains("TLCSet(3, TLCGet(\"level\") + 1)"))
        #expect(frozen.configuration == plain.configuration)
    }

    @Test func acceptsMapsKeyedByAnEnum() throws {
        let model = try GateTests.model("""
            @TLAModel struct Jugs {
                enum Jug: String, CaseIterable { case small, big }
                private(set) var contents = TotalMap<Jug, Int>(repeating: 0)
                @Action mutating func fill() {
                    contents[.big] = 5
                }
            }
            """)
        let tla = try model.exportedForComparison(freezing: ([("contents", "contents")], 5)).tla
        #expect(tla.contains("ASSUME TLCSet(2, 0)"))
        #expect(tla.contains("DOMAIN contents'"))
    }

    @Test func rejectWrongFieldsAndNames() throws {
        let model = try GateTests.model(source)
        let selections: [FreezeSelection] = [
            ([], 2), ([("a", "first"), ("a", "first")], 2), ([("count", "count")], 2),
            ([("a", "a")], 2), ([("unknown", "b")], 2), ([("b", "b")], Int.max),
            ([("b", "b")], -2_147_483_648)
        ]
        for selection in selections {
            #expect(throws: ExportDefect.self) { try model.exportedForComparison(freezing: selection) }
        }
    }
}
