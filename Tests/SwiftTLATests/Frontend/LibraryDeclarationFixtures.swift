import SharedTypeFixtures
import SwiftTLA
import SwiftTLAMacros

@attached(member, names: arbitrary)
@attached(memberAttribute)
@attached(extension, conformances: ModelDefinition, StateMachine, ConfiguredGeneratedModel)
private macro PortModel() = #externalMacro(module: "LibraryFixturePlugin", type: "LibraryFixturePlugin.ModelMacro")

@PortModel
struct LibraryCounterModel {
    private(set) var count = 0

    @Action("advance") mutating func advance() { count = CounterLibrary.advance(count) }
}

@PortModel
struct NestedLibraryModel {
    private(set) var flag = false

    @Action("advance") mutating func advance() throws {
        try require(!flag)
        flag = NestedOuterLibrary.outer(flag)
    }
}

@PortModel
struct ConfiguredLibraryModel {
    let amount: Int
    private(set) var count = 0

    @Action("advance") mutating func advance() { count = CounterLibrary.advance(amount) }
}
