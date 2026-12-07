import Foundation
import SwiftTLANativeCompiler
import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum DeviceContract {
    enum DeviceID: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case east, west
        static var defaultValue: Self { .east }
        static let finiteValues = allCases
    }

    struct Configuration {
        @TLADomain(NonEmptySubsets(of: DeviceID.all.assuming(FormalSet<DeviceID>.self)))
        let devices: FormalSet<DeviceID>
    }
    struct State { var phase: FormalDictionary<DeviceID, Int> }
    enum Action: Hashable, Sendable {
        case advance(on: DeviceID)
        @TLAName("Terminating") case terminated
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "Devices") { (scope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: scope,
                phase: .value(FormalDictionary<DeviceID, Int>.mapping(over: config.devices) { _ in 0 }))
            Algorithm("advance") {
                Each(config.devices) { device in
                    Do(Action.Label.advance) {
                        state.phase[device] += 1
                        Goto(Action.Label.advance)
                    }
                }
            }
            Invariant("NonnegativePhase") {
                config.devices.allSatisfy { device in state.phase[device] >= 0 }
            }
        }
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
guard machine.state.phase == [.east: 0, .west: 0], try !machine.isEnabled(.terminated),
      try machine.formalCall(for: .terminated) == FormalActionCall(name: "Terminating", arguments: []) else {
    throw FixtureError.invalidInitialState
}
try machine.send(.advance(on: .east))
guard machine.state.phase == [.east: 1, .west: 0] else {
    throw FixtureError.invalidTransition
}
guard try machine.formalCall(for: .advance(on: .east)) ==
        FormalActionCall(name: "advance", arguments: [DeviceContract.DeviceID.east.tlaValue]),
      let phaseToken = TLAStateProjection.Token(validating: "phase"),
      try machine.formalProjection(of: machine.snapshot).value(for: phaseToken) ==
        TLAValue.function([
            DeviceContract.DeviceID.east.tlaValue: .int(1),
            DeviceContract.DeviceID.west.tlaValue: .int(0)
        ]) else {
    throw FixtureError.invalidFormalProjection
}
let actor = try DeviceContract.Machine.Actor(configuration: configuration)
try await actor.send(.advance(on: .east))
guard await actor.state == machine.state else {
    throw FixtureError.invalidActorTransition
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
    try singleton.send(.advance(on: .west))
    throw FixtureError.acceptedAbsentMember
} catch GeneratedMachineError.noMatchingSuccessor {
    guard singleton.state.phase == [.east: 0] else {
        throw FixtureError.invalidRejectedAction
    }
}
let scenario = DeviceContract.Machine.ValidationScenario.run("twoDevices", configuration: configuration,
                                                           checking: [.NonnegativePhase])
let compiled = try CompiledModel(contentsOf: URL(fileURLWithPath: #filePath), declarationNamed: "DeviceContract")
guard scenario.checking.properties == [.NonnegativePhase],
      try compiled.render(validation: scenario).tlaBundle.cfg.contains("CONSTANT devices") else {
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
