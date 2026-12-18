import Foundation
import SwiftTLA
import SwiftTLAMacros
import SwiftTLACompiler
import Testing

/// Starts anywhere in 1...3; `initial` prefers 3 for `makeMachine()` without narrowing the starts a check explores.
@TLAModel
struct CounterWithDefault {
    private(set) var count: Int = anyOf(1...3)
    private(set) var enabled = true

    static var initial: State { .init(count: 2 + 1) }

    @Action("stay") mutating func stay() throws { try require(true) }
}

/// One fixed start; `initial` names the same state, so it changes neither the starts nor the export.
@TLAModel
struct CounterWithFixedStart {
    private(set) var count: Int = 4

    static var initial: State { .init(count: 4) }

    @Action("stay") mutating func stay() throws { try require(true) }
}

struct DefaultStartTests {
    @Test func fixedGetterSuppliesTheInitialStateToBothBackends() throws {
        #expect(try CounterWithFixedStart.Machine.makeMachine().state == CounterWithFixedStart.initial)
        #expect(try CounterWithFixedStart.Machine.initialMachines().map { $0.state.count } == [4])
        let source = try String(contentsOfFile: #filePath, encoding: .utf8)
        let model = try CompiledModel(fixtureSource: source, declarationNamed: "CounterWithFixedStart")
        let referenceSource = source.replacingOccurrences(of: "\n    static var initial: State { .init(count: 4) }\n", with: "")
        #expect(referenceSource != source)
        let reference = try CompiledModel(fixtureSource: referenceSource, declarationNamed: "CounterWithFixedStart")
        #expect(try model.render().tlaBundle == reference.render().tlaBundle)
    }

    @Test func defaultSelectsOneLiveStartAndValidationKeepsTheWholeDomain() throws {
        typealias Machine = CounterWithDefault.Machine
        #expect(try Machine.makeMachine().state == CounterWithDefault.initial)
        #expect(try Machine.makeMachine(.init(count: 1)).state.count == 1)
        #expect(throws: GeneratedMachineError.invalidInitialState) { try Machine.makeMachine(.init(count: 4)) }
        let starts = try Machine.initialMachines()
        #expect(Set(starts.map { $0.state.count }) == [1, 2, 3])
        let graph = try Machine.ValidationScenario.run("allStarts", checking: []).explore(maximumStates: 4)
        #expect(graph.initialStates == Set(starts.map(\.snapshot)))

        let source = try String(contentsOfFile: #filePath, encoding: .utf8)
        let model = try CompiledModel(fixtureSource: source, declarationNamed: "CounterWithDefault")
        let reference = try CompiledModel(fixtureSource: source.replacingOccurrences(
            of: "static var initial: State { .init(count: 2 + 1) }", with: ""), declarationNamed: "CounterWithDefault")
        #expect(try model.render().tlaBundle == reference.render().tlaBundle)
    }
}
