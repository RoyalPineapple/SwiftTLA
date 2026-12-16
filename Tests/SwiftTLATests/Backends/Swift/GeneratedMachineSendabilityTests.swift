import CompilerFixtures
import Testing
import SwiftTLA
import SwiftTLAMacros

// Public, non-frozen structs do not gain implicit Sendable conformance.
@TLAModel(.fixture)
public enum TransferableCounter {

    @_FixtureState public struct State {
        public var count: Int = 0
    }

    public enum Action: String, CaseIterable, Sendable {
        case advance
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "TransferableCounter") { state in
            Algorithm("transferableCounter", label: "TransferableCounter") {
                Do(Action.advance) { Assign(state.count, to: state.count + 1) }
            }
        }
    }
}

@TLAModel(.fixture)
public enum ExplicitlyTransferableCounter: Sendable {

    @_FixtureState public struct State {
        public var count: Int = 0
    }

    public enum Action: String, CaseIterable, Sendable {
        case advance
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "ExplicitlyTransferableCounter") { state in
            Algorithm("explicitlyTransferableCounter", label: "ExplicitlyTransferableCounter") {
                Do(Action.advance) { Assign(state.count, to: state.count + 1) }
            }
        }
    }
}

@Suite struct GeneratedMachineSendabilityTests {
    @Test("generated machine and scenario values have compiler-checked Sendable conformance")
    func generatedValueConformance() throws {
        func requireSendable<Value: Sendable>(_: Value.Type) {}
        requireSendable(TransferableCounter.Machine.self)
        requireSendable(TransferableCounter.State.self)
        requireSendable(TransferableCounter.Action.self)
        requireSendable(TransferableCounter.Machine.Snapshot.self)
        requireSendable(TransferableCounter.Machine.CheckingRegisters.self)
        requireSendable(TransferableCounter.Machine.Property.self)
        requireSendable(TransferableCounter.Machine.Actor.self)
        requireSendable(ExplicitlyTransferableCounter.Machine.self)
        requireSendable(ScenarioExpectations.Configuration.self)
        requireSendable(ScenarioExpectations.Machine.ValidationScenario.self)
        var machine = try TransferableCounter.Machine.makeMachine()
        try machine.send(.advance)
        #expect(machine.state.count == 1)
    }
}
