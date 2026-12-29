import SharedTypeFixtures
import SwiftTLA
import SwiftTLAMacros

@attached(member, names: arbitrary)
@attached(memberAttribute)
@attached(extension, conformances: ModelDefinition, StateMachine, ConfiguredGeneratedModel, SystemMemberModel, _SaysOutputs,
          _LinkedModel, _LinkedComposable, SwiftTLA.Model, _HeldFields, names: named(init))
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
