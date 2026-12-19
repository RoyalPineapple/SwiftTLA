import Foundation
import SwiftTLACompiler
import SwiftTLA
import SwiftTLAMacros

@TLAName("Devices") @TLAModel
struct DeviceContract {
    enum DeviceID: String, CaseIterable, FiniteTLAValueDomain {
        case east, west
        static var defaultValue: Self { .east }
        static let finiteValues = allCases
    }

    @In(Set<Set<DeviceID>>([[.east], [.west], [.east, .west]])) let devices: Set<DeviceID>
    private(set) var phase: TotalMap<DeviceID, Int>

    init(devices: Set<DeviceID>) {
        self.devices = devices
        phase = TotalMap(keys: devices, repeating: 0)
    }

    @TLAName("advance") @Process
    private static func advanceDevices(@In(\Self.devices) device: DeviceID) async throws {
        while true { try await advance(device) }
    }

    @TLAName("advance") @Step private mutating func advance(_ device: DeviceID) {
        phase[device] += 1
    }

    @TLAName("NonnegativePhase") @Invariant var nonnegativePhase: Bool {
        devices.allSatisfy { device in phase[device] >= 0 }
    }
}

private func initialMachine<M: ModelDefinition>(_ model: M.Type, configuration: M.Configuration) throws -> M.Machine
    where M.Effects == Never, M.Machine: ConfiguredGeneratedModel {
    guard let machine = try M.Machine.initialMachines(configuration: configuration).first else {
        throw FixtureError.invalidInitialState
    }
    return machine
}

do {
    _ = try DeviceContract.Configuration(devices: [])
    throw FixtureError.acceptedEmptyDevices
} catch GeneratedMachineStateDiagnostic.typeMismatch(let path, _, _) where path == "configuration.devices" {
}
let configuration = try DeviceContract.Configuration(devices: [.east, .west])
var machine = try initialMachine(DeviceContract.self, configuration: configuration)
guard machine.state.phase == TotalMap([.east: 0, .west: 0]), try !machine.isEnabled(.Terminating),
      try machine.formalCall(for: .Terminating) == FormalActionCall(name: "Terminating", arguments: []) else {
    throw FixtureError.invalidInitialState
}
try machine.step(.advance(process: .east))
guard machine.state.phase == TotalMap([.east: 1, .west: 0]) else {
    throw FixtureError.invalidTransition
}
guard try machine.formalCall(for: .advance(process: .east)) ==
        FormalActionCall(name: "advance", arguments: [DeviceContract.DeviceID.east.tlaValue]),
      let phaseToken = TLAStateProjection.Token(validating: "phase"),
      try machine.formalProjection(of: machine.snapshot).value(for: phaseToken) ==
        TLAValue.function([
            DeviceContract.DeviceID.east.tlaValue: .int(1),
            DeviceContract.DeviceID.west.tlaValue: .int(0)
        ]) else {
    throw FixtureError.invalidFormalProjection
}
// The devices' processes never wait, so the model never becomes quiet: the actor's startup run takes the step
// budget and stops, and the actor is never handed out.
do {
    _ = try await DeviceContract.Machine.Actor(configuration: configuration)
    throw FixtureError.invalidActorTransition
} catch MachineActorError.stopped(.stillRunning) {
}
let singletonConfiguration = try DeviceContract.Configuration(devices: [.east])
var singleton = try DeviceContract.Machine.makeMachine(configuration: singletonConfiguration)
let otherSingleton = try DeviceContract.Machine.makeMachine(
    configuration: .init(devices: [.west]))
guard singleton.state.phase != otherSingleton.state.phase,
      !singleton.hasSameConfiguration(as: otherSingleton) else {
    throw FixtureError.mergedDistinctPopulations
}
do {
    _ = try ReachabilityGraph(
        initialMachines: [singleton, otherSingleton], maximumStates: 10)
    throw FixtureError.mergedDistinctPopulations
} catch ExplorationError.configurationMismatch {
}
do {
    try singleton.step(.advance(process: .west))
    throw FixtureError.acceptedAbsentMember
} catch GeneratedMachineError.noMatchingSuccessor {
    guard singleton.state.phase == TotalMap([.east: 0]) else {
        throw FixtureError.invalidRejectedAction
    }
}
let scenario = DeviceContract.Machine.ValidationScenario.run("twoDevices", configuration: configuration,
                                                           checking: [.NonnegativePhase])
let compiled = try CompiledModel(contentsOf: URL(fileURLWithPath: #filePath), declarationNamed: "DeviceContract")
let rendered = try compiled.render(validation: scenario)
guard scenario.checking.properties == [.NonnegativePhase],
      rendered.tlaBundle.root.name == "Devices",
      rendered.tlaBundle.cfg.contains("CONSTANT devices") else {
    throw FixtureError.invalidScenario
}

private enum FixtureError: Error {
    case invalidInitialState
    case invalidTransition
    case invalidFormalProjection
    case invalidActorTransition
    case acceptedEmptyDevices
    case acceptedAbsentMember
    case invalidRejectedAction
    case mergedDistinctPopulations
    case invalidScenario
}
