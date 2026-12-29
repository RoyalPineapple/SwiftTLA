import SharedTypeFixtures
import SwiftTLA
import SwiftTLAMacros

@attached(member, names: arbitrary)
@attached(memberAttribute)
@attached(extension, conformances: CheckableModel, ModelDefinition, StateMachine, ConfiguredGeneratedModel, SystemMemberModel, AssumptionModel, _SaysOutputs,
          Hashable, Equatable, GeneratedModelFields, GeneratedModelMachine, PublicDispatchMachine,
          ParameterlessGeneratedModel, LiveMachine, ActorMachine, UnconfiguredActorMachine, ConfiguredActorMachine,
          _PublicActionChecking,
          ServiceMachine, UnconfiguredSystemMemberMachine, SystemMemberMachine, _HeldMachine,
          _LinkedModel, _LinkedComposable, SwiftTLA.Model, _HeldFields, _AuthoredStepAssertions, Swift.Sendable,
          names: named(init), named(_heldFields))
private macro PortModel() = #externalMacro(module: "LibraryFixturePlugin", type: "LibraryFixturePlugin.ModelMacro")

@PortModel
struct LibraryCounterModel {
    private(set) var count = 0

    @Action mutating func advance() { count = CounterLibrary.advance(count) }
}

/// A model with an owned member under the plugin's own macro: it gets the same output graph as under @TLAModel.
@PortModel
struct LibraryHoldingModel {
    @Owned private(set) var counter = LibraryCounterModel()

    @Action mutating func advance() { counter.advance() }
}

@PortModel
struct NestedLibraryModel {
    private(set) var flag = false

    @Action mutating func advance() throws {
        try #when(!flag)
        flag = NestedOuterLibrary.outer(flag)
    }
}

@PortModel
struct ConfiguredLibraryModel {
    let amount: Int
    private(set) var count = 0

    @Action mutating func advance() { count = CounterLibrary.advance(amount) }
}
