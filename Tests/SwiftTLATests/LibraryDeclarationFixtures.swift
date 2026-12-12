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
            let state = State.initially(in: scope, count: .oneOf(SetExpr<Int>.literal(0, 9_223_372_036_854_775_807)))
            Do(Action.advance) { state.count.set(CounterLibrary.advance(state.count)) }
        }
    }
}

@LibraryFixtureModel
enum NestedLibraryModel {
    struct State { var flag: Bool }
    enum Action: String, CaseIterable, Sendable { case advance }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { (scope: SpecificationScope) in
            let state = State.initially(in: scope, flag: .value(false))
            Do(Action.advance) {
                Guard(state.flag == false)
                state.flag.set(NestedOuterLibrary.outer(state.flag))
            }
        }
    }
}
