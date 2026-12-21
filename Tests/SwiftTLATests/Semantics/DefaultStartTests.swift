import Foundation
import SwiftTLA
import SwiftTLAExport
import Testing

struct DefaultStartTests {
    @Test func fixedGetterSuppliesTheInitialStateToBothBackends() throws {
        #expect(try CounterWithFixedStart.Machine.makeMachine().state == CounterWithFixedStart.initial)
        #expect(try CounterWithFixedStart.Machine.initialMachines().map { $0.state.count } == [4])
        let source = try String(contentsOf: testSourceFile("DefaultStartFixtures.swift"), encoding: .utf8)
        let model = try checkedModel(source: source, declaration: "CounterWithFixedStart")
        let referenceSource = source.replacingOccurrences(of: "\n    static var initial: State { .init(count: 4) }\n", with: "")
        #expect(referenceSource != source)
        let reference = try checkedModel(source: referenceSource, declaration: "CounterWithFixedStart")
        #expect(try model.exported() == reference.exported())
    }

    @Test func defaultSelectsOneLiveStartAndValidationKeepsTheWholeDomain() throws {
        typealias Machine = CounterWithDefault.Machine
        #expect(try Machine.makeMachine().state == CounterWithDefault.initial)
        #expect(try Machine.makeMachine(.init(count: 1)).state.count == 1)
        #expect(throws: GeneratedMachineError.invalidInitialState) { try Machine.makeMachine(.init(count: 4)) }
        let starts = try Machine.initialMachines()
        #expect(Set(starts.map { $0.state.count }) == [1, 2, 3])
        let graph = try CheckRequest<Machine>("allStarts", checking: []).explore(maximumStates: 4)
        #expect(graph.initialStates == Set(starts.map(\.snapshot)))

        let source = try String(contentsOf: testSourceFile("DefaultStartFixtures.swift"), encoding: .utf8)
        let model = try checkedModel(source: source, declaration: "CounterWithDefault")
        let reference = try checkedModel(source: source.replacingOccurrences(
            of: "static var initial: State { .init(count: 2 + 1) }", with: ""), declaration: "CounterWithDefault")
        #expect(try model.exported() == reference.exported())
    }
}
