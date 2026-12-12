import SharedTypeFixtures
import SwiftTLA
import SwiftTLAMacros

@attached(member, names: arbitrary)
@attached(memberAttribute)
@attached(extension, conformances: ModelDefinition, StateMachine, ConfiguredGeneratedModel)
private macro LibraryFixtureModel() = #externalMacro(module: "LibraryFixturePlugin", type: "LibraryFixturePlugin.ModelMacro")

@LibraryFixtureModel
enum LibraryCounterModel {
    struct State { var count: Int }
    enum Action: String, CaseIterable, Sendable { case advance }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { (scope: SpecificationScope) in
            let state = State.initially(in: scope, count: .oneOf(Set([0, Int.max])))
            Do(Action.advance) { state.count.set(CounterLibrary.advance(state.count)) }
        }
    }
}
