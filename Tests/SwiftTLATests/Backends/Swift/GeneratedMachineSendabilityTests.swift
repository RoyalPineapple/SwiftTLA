import Testing
import SwiftTLA
import SwiftTLAMacros

// Public, non-frozen structs do not gain implicit Sendable conformance.
@TLAModel(named: "TransferableCounter")
public struct TransferableCounter {
    private(set) public var count: Int = 0

    @Process("transferableCounter", label: "TransferableCounter")
    private static func run() async throws {
        try await advance()
    }

    @Step private mutating func advance() {
        count += 1
    }
}

@TLAModel(named: "ExplicitlyTransferableCounter")
public struct ExplicitlyTransferableCounter: Sendable {
    private(set) public var count: Int = 0

    @Process("explicitlyTransferableCounter", label: "ExplicitlyTransferableCounter")
    private static func run() async throws {
        try await advance()
    }

    @Step private mutating func advance() {
        count += 1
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
