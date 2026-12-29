import Foundation
import SwiftTLAExport
import Testing
@testable import SwiftTLA
@testable import UpstreamParity

@Suite("Sequence domains and operations in plain Swift models")
struct StructSequenceInputTests {
    @Test("Sorted starts keep repeats, exclude reversals and fold from the right")
    func sortedStartsAndRightFold() throws {
        typealias Model = SortedSequenceInput
        let configuration = Model.Configuration(alphabet: [1, 3])
        let expected: Set<[Int]> = [[1, 1], [1, 3], [3, 3]]
        let starts = try Model.Subject.initialMachines(configuration: configuration)
        #expect(starts.count == expected.count)
        #expect(Set(starts.map { $0.row }) == expected)
        #expect(Array.allSorted(of: [3, 1, 3], counts: [2]) == expected)

        for var start in starts {
            let row = start.row
            try start.send(.fold)
            #expect(start.difference == row[0] - row[1])
            #expect(start.repeatedProduct == 4)
            #expect(try start.violatedInvariants(atLevel: 1).isEmpty)
        }

        let scenario = CheckRequest<Model.Subject>("Sorted", configuration: configuration, checking: [.Prefix])
        let rendered = try checkedScenario(scenario, in: "StructSequenceInputFixtures.swift")
        let source = rendered.tlaBundle.tla
        #expect(rendered.checkNames == ["Prefix"])
        #expect(source.contains("difference' = SwiftSequenceFold0(row, 0)"))
        #expect(source.contains("LET number == items[0 + 1] IN LET suffix == SwiftSequenceFold0(SubSeq(items, 2, Len(items)), seed) IN number - suffix"))
    }

    @Test("A supplied start checks membership in Seq without bulk enumeration")
    func explicitSequenceInput() throws {
        typealias Model = UnboundedSequenceInput
        let configuration = Model.Configuration(alphabet: [1, 3])
        let row = [1, 3, 1, 3, 1]
        var machine = try Model.Subject.makeMachine(.init(alphabet: configuration.alphabet, row: row), configuration: configuration)
        try machine.send(.keep)
        #expect(machine.row == row)
        #expect(throws: GeneratedMachineError.invalidInitialState) {
            try Model.Subject.makeMachine(.init(alphabet: configuration.alphabet, row: [2]), configuration: configuration)
        }
        #expect(throws: NativeMachineEvaluationError.nonEnumerableSequenceDomain) {
            try Model.Subject.initialMachines(configuration: configuration)
        }
        let request = CheckRequest<Model.Subject>("unbounded", configuration: configuration, checking: [])
        let settings = try #require(try request.externalRunParameters())
        let source = try String(contentsOf: testSourceFile("StructSequenceInputFixtures.swift"), encoding: .utf8)
        let checked = try checkedModel(source: source, declaration: "UnboundedSequenceInput")
        let module = try checked.configured(with: settings).exported()
        #expect(module.tla.contains("Seq(alphabet)"))
        #expect(throws: ExportedConfiguration.SelectionError.unboundedInitialDomain) {
            try module.checks.selecting([], checkDeadlock: false)
        }
    }
}
