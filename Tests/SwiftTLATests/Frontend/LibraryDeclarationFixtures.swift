import SharedTypeFixtures
import SwiftTLA
import SwiftTLAMacros

@attached(member, names: arbitrary)
@attached(memberAttribute)
@attached(extension, conformances: ModelDefinition, StateMachine, ConfiguredGeneratedModel)
private macro LinkedModel(named: StaticString? = nil) = #externalMacro(module: "LibraryFixturePlugin", type: "LibraryFixturePlugin.ModelMacro")

@LinkedModel
struct LibraryCounterModel {
    var count: Int = oneOf(Set([0, Int.max]))

    @Action("advance") mutating func advance() { count = CounterLibrary.advance(count) }
}

@LinkedModel
struct NestedLibraryModel {
    var flag = false

    @Action("advance") mutating func advance() {
        require(!flag)
        flag = NestedOuterLibrary.outer(flag)
    }
}

@LinkedModel
struct ConfiguredLibraryModel {
    let amount: Int
    var count = 0

    @Action("advance") mutating func advance() { count = CounterLibrary.advance(amount) }
}

@LinkedModel(named: "CountedLibrary")
struct NamedLibraryModel {
    var count = 0

    @Action("add") mutating func add(@In(1...2) amount: Int) {
        require(count == 0)
        count = CounterLibrary.advance(amount)
    }

    @Invariant("small") var small: Bool { count <= 2 }
}
