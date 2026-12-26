import Foundation
import Testing
@_spi(Checking) @testable import SwiftTLA
import SwiftTLAExport
@testable import UpstreamParity

/// One model, spelled with a Swift dictionary or with `TotalMap`; the arguments give the spelling.
private func tallySource(
    field: String, start: String, read: (String, String) -> String, startFlags: String
) -> String {
    """
    import SwiftTLA

    @TLAName("Tally") @TLAModel
    struct Tally {
        private(set) var counts: \(field) = \(start)
        private(set) var flags: \(field) = #anyOf(\(startFlags))

        @TLAName("Bump") @Action mutating func bump(@In(1...2) key: Int) throws {
            try #when(\(read("counts", "key")) < 2)
            counts[key] = \(read("counts", "key")) + 1
            flags[key] = 1
        }

        @TLAName("Reset") @Action mutating func reset() throws {
            try #when(counts.keys.contains(1))
            flags = flags.mapValues { _ in 0 }
        }

        @TLAName("Bounded") @Invariant var bounded: Bool {
            counts.keys.allSatisfy { key in \(read("counts", "key")) <= 2 } && counts.count == 2
        }
    }
    """
}

private func read(_ base: String, _ key: String, unwrap: Bool) -> String { "\(base)[\(key)]\(unwrap ? "!" : "")" }

private let dictionarySource = tallySource(
    field: "[Int: Int]",
    start: "Dictionary(uniqueKeysWithValues: (1...2).map { key in (key, 0) })",
    read: { read($0, $1, unwrap: true) },
    startFlags: "Dictionary.all(from: 1...2, to: 0...1)")

private let totalMapSource = tallySource(
    field: "TotalMap<Int, Int>",
    start: "TotalMap(keys: 1...2) { _ in 0 }",
    read: { read($0, $1, unwrap: false) },
    startFlags: "TotalMap.all(from: 1...2, to: 0...1)")

/// The two initializers name their first binder differently. Ignore the
/// suffixes assigned to later locals, keeping key and value names distinct.
private func exportedModule(_ source: String) throws -> String {
    let module = try checkedModel(source: source, declaration: "Tally").exported().tla
    return module.replacingOccurrences(of: #"\b(key|each)[0-9]+\b"#, with: "$1", options: .regularExpression)
}

@Suite("A total map reads and exports as a dictionary with the same keys")
struct TotalMapReadingTests {
    @Test("TotalMap exports a fixed-domain write and a dictionary exports an inserting write")
    func exportMatchesDictionary() throws {
        let dictionary = try exportedModule(dictionarySource)
        let totalMap = try exportedModule(totalMapSource)
        #expect(totalMap.contains("|->"))
        #expect(totalMap.contains("[counts EXCEPT ![key]"))
        #expect(totalMap.contains("[flags EXCEPT ![key]"))
        #expect(dictionary.contains("counts' = key :> counts[key] + 1 @@ counts"))
        #expect(dictionary.contains("flags' = key :> 1 @@ flags"))
        #expect(!dictionary.contains("[counts EXCEPT"))
        for definition in ["Reset ==", "Bounded =="] {
            let fixed = try #require(totalMap.components(separatedBy: "\n\n").first { $0.hasPrefix(definition) })
            let growing = try #require(dictionary.components(separatedBy: "\n\n").first { $0.hasPrefix(definition) })
            #expect(fixed == growing)
        }
    }

    @Test("TLC finds the same states with TotalMap and a Dictionary when all written keys are present",
          .enabled(if: pinnedTLCIsInstalled))
    func tlcAgreesForPresentKeys() throws {
        func tally(_ source: String) throws -> TLAModuleBundle {
            let model = try CheckedGraphSpecification(source: source, file: "Tally.swift", declaration: "Tally")
            return try model.tlaBundle(checking: ["Bounded"], checkDeadlock: false)
        }
        let fixed = try tally(totalMapSource)
        let growing = try tally(dictionarySource)
        let (fixedStates, _) = try pinnedTLCDistinctStates(fixed, id: "fixed-domain-map")
        let (growingStates, _) = try pinnedTLCDistinctStates(growing, id: "growing-domain-map")
        #expect(fixedStates == growingStates)
        // Four flag combinations at zero, three when one counter has
        // advanced, and four once both have advanced.
        #expect(fixedStates == 4 + 4 * 3 + 4 * 4)
        print("Semantic probe · total-map-present-keys · TLC=completed")
    }

    @Test("The authored types of record fields distinguish TotalMap replacement and dictionary insertion")
    func mixedRecordMapWrites() throws {
        let source = """
        @TLAModel struct MixedRecordMapWrites {
            struct Box: Hashable, Sendable {
                var fixed: TotalMap<Int, Int>
                var growing: [Int: Int]
            }
            private(set) var box: Box = Box(fixed: TotalMap(keys: [1], repeating: 0), growing: [1: 0])
            @Action mutating func update() {
                box.fixed[1] = 2
                box.growing[2] = 3
            }
        }
        """
        let module = try checkedModel(source: source, declaration: "MixedRecordMapWrites").exported().tla
        let update = try #require(module.split(separator: "\n").first { $0.hasPrefix("update ==") })
        #expect(update.contains(".fixed EXCEPT ![1]"))
        #expect(update.contains("!.growing = 2 :> 3 @@ "))
        #expect(update.hasSuffix(".growing]"))
    }

    @Test("A helper uses its declared total map result to type its closure")
    func helperResultTypesMapClosure() throws {
        let source = """
        @TLAModel struct MapHelper {
            private(set) var marks: TotalMap<Int, Bool> = TotalMap(keys: 1...2, repeating: false)

            static func combine(_ first: TotalMap<Int, Bool>, _ second: TotalMap<Int, Bool>) -> TotalMap<Int, Bool> {
                TotalMap(keys: first.keys) { key in first[key] && second[key] }
            }

            @Action mutating func update() { marks = Self.combine(marks, marks) }
        }
        """
        let module = try checkedModel(source: source, declaration: "MapHelper").exported().tla
        #expect(module.contains("combine"))
        #expect(module.contains("|->"))
    }

    @Test("A dictionary default read preserves the presence test and its fallback")
    func dictionaryDefaultRead() throws {
        let source = """
        @TLAModel struct DefaultRead {
            private(set) var marks: [Int: Int] = [1: 7]
            private(set) var value = 0
            @Action mutating func read(@In(1...2) key: Int) {
                value = marks[key, default: 42]
            }
        }
        """
        let module = try checkedModel(source: source, declaration: "DefaultRead").exported().tla
        #expect(module.contains("DOMAIN marks"))
        #expect(module.contains("ELSE 42"))
    }

    @Test("A nested total map reads and writes each entry, and the machine steps like plain Swift")
    func nestedMapSteps() throws {
        typealias Model = TotalMapGrid
        let columns = [1: 0, 2: 0]
        var machine = try Model.Machine.makeMachine()
        #expect(machine.state.marks.keys == [.top, .bottom])
        #expect(machine.state.marks.values.allSatisfy { $0.tlaValue == columns.tlaValue })
        #expect(machine.state.filled.values.allSatisfy { $0.isEmpty })

        try machine.send(.mark(row: .top, column: 2))
        #expect(machine.state.marks[.top].tlaValue == [1: 0, 2: 1].tlaValue)
        #expect(machine.state.marks[.bottom].tlaValue == columns.tlaValue)
        #expect(machine.state.filled[.top] == [2])
        #expect(machine.state.filled[.bottom].isEmpty)

        try machine.send(.mark(row: .top, column: 1))
        #expect(machine.state.marks[.top][1] == 2)
        #expect(machine.state.marks[.top][2] == 1)
        #expect(machine.state.filled[.top] == [1, 2])
    }

    @Test("Every order of marks is reached once: five states for each row, twenty-five in all")
    func nestedMapExploration() throws {
        let report = try TotalMapGrid.Machine.makeMachine().checkReport(
            properties: [.FilledAgree], checkDeadlock: false, maximumStates: 1_000)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("exploration did not finish without a finding:\n\(report)")
            return
        }
        #expect(graph.transitions.keys.count == 25)
    }

    @Test("The nested write exports as one EXCEPT on the outer map")
    func nestedMapExport() throws {
        let request = CheckRequest<TotalMapGrid.Machine>("grid", checking: [.FilledAgree], deadlock: nil)
        let rendered = try checkedScenario(request, in: "TotalMapFixtures.swift")
        #expect(rendered.checkNames == ["FilledAgree"])
        #expect(!rendered.checksDeadlock)
        #expect(rendered.tlaBundle.tla.contains("marks' = [marks EXCEPT ![row] = [marks[row] EXCEPT ![column]"))
        #expect(rendered.tlaBundle.tla.contains("|->"))
    }

    @Test("A closure whose whole body is another collection still reads its own parameter")
    func nestedCollectionBodies() throws {
        let state = try NestedCollectionBodies.Machine.makeMachine().state
        #expect(state.smaller == TotalMap(keys: 1...3) { node in Set(1..<node) })
        #expect(state.rows.keys == [1, 2, 3])
        #expect(state.rows.keys.allSatisfy { row in state.rows[row] == TotalMap(keys: 5...6, repeating: row) })
        #expect(state.prefixes == [[], [1], [1, 2]])
    }
}
