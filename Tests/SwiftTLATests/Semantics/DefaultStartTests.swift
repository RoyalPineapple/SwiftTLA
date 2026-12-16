import CompilerFixtures
import Foundation
import SwiftTLA
import SwiftTLAMacros
import SwiftTLACompiler
import Testing

@TLAModel(.fixture)
private enum CounterWithDefault {
    @_FixtureState struct State {
        var count: Int
        var enabled = true
        static var initial: Self { .init(count: 2 + 1) }
    }
    enum Action: String, CaseIterable, Sendable { case stay }
    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, initially: .init(count: 1...3)) { state in
            Do(Action.stay) { state.count.set(state.count) }
        }
    }
}

@TLAModel(.fixture)
private enum CounterWithFixedStart {
    @_FixtureState struct State {
        var count: Int
        static var initial: Self { Self(count: 4) }
    }
    enum Action: String, CaseIterable, Sendable { case stay }
    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Do(Action.stay) { state.count.set(state.count) }
        }
    }
}

struct DefaultStartTests {
    @Test func fixedGetterSuppliesTheInitialStateToBothBackends() throws {
        #expect(try CounterWithFixedStart.Machine.makeMachine().state == CounterWithFixedStart.State.initial)
        #expect(try CounterWithFixedStart.Machine.initialMachines().map { $0.state.count } == [4])
        let source = try String(contentsOfFile: #filePath, encoding: .utf8)
        let model = try CompiledModel(fixtureSource: source, declarationNamed: "CounterWithFixedStart")
        let referenceSource = source.replacingOccurrences(of: "var count: Int\n        static var initial: Self { Self(count: 4) }", with: "var count = 4")
        #expect(referenceSource != source)
        let reference = try CompiledModel(fixtureSource: referenceSource, declarationNamed: "CounterWithFixedStart")
        #expect(try model.render().tlaBundle == reference.render().tlaBundle)
    }

    @Test func defaultSelectsOneLiveStartAndValidationKeepsTheWholeDomain() throws {
        typealias Machine = CounterWithDefault.Machine
        #expect(try Machine.makeMachine().state == CounterWithDefault.State.initial)
        #expect(try Machine.makeMachine(.init(count: 1)).state.count == 1)
        #expect(throws: GeneratedMachineError.invalidInitialState) { try Machine.makeMachine(.init(count: 4)) }
        let starts = try Machine.initialMachines()
        #expect(Set(starts.map { $0.state.count }) == [1, 2, 3])
        let graph = try Machine.ValidationScenario.run("allStarts", checking: []).explore(maximumStates: 4)
        #expect(graph.initialStates == Set(starts.map(\.snapshot)))

        let source = try String(contentsOfFile: #filePath, encoding: .utf8)
        let model = try CompiledModel(fixtureSource: source, declarationNamed: "CounterWithDefault")
        let reference = try CompiledModel(fixtureSource: source.replacingOccurrences(
            of: "static var initial: Self { .init(count: 2 + 1) }", with: ""), declarationNamed: "CounterWithDefault")
        #expect(try model.render().tlaBundle == reference.render().tlaBundle)
    }
}
