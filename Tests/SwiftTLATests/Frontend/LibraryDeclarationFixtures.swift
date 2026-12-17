import SharedTypeFixtures
import SwiftTLA
import SwiftTLAMacros

@attached(member, names: arbitrary)
@attached(memberAttribute)
@attached(extension, conformances: ModelDefinition, StateMachine, ConfiguredGeneratedModel)
private macro PortModel() = #externalMacro(module: "LibraryFixturePlugin", type: "LibraryFixturePlugin.ModelMacro")

@PortModel
struct LibraryCounterModel {
    var count: Int = anyOf(Set([0, Int.max]))

    @Action("advance") mutating func advance() { count = CounterLibrary.advance(count) }
}

@PortModel
struct NestedLibraryModel {
    var flag = false

    @Action("advance") mutating func advance() throws {
        try require(!flag)
        flag = NestedOuterLibrary.outer(flag)
    }
}

@PortModel
struct ConfiguredLibraryModel {
    let amount: Int
    var count = 0

    @Action("advance") mutating func advance() { count = CounterLibrary.advance(amount) }
}
