import Testing
import SwiftTLA
import SwiftTLAMacros

// Public, non-frozen structs do not gain implicit Sendable conformance.
@TLAModel
public enum TransferableCounter {

    public struct State {
        public var count: Int = 0
    }

    public enum Action: String, CaseIterable, Sendable {
        case advance
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "TransferableCounter") { state in
            let transferableCounter = Algorithm(label: "TransferableCounter") {
                Do(Action.advance) { Assign(state.count, to: state.count + 1) }
            }
            transferableCounter
        }
    }
}

@TLAModel
public enum ExplicitlyTransferableCounter: Sendable {

    public struct State {
        public var count: Int = 0
    }

    public enum Action: String, CaseIterable, Sendable {
        case advance
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "ExplicitlyTransferableCounter") { state in
            let explicitlyTransferableCounter = Algorithm(label: "ExplicitlyTransferableCounter") {
                Do(Action.advance) { Assign(state.count, to: state.count + 1) }
            }
            explicitlyTransferableCounter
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
