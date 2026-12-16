import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel(.fixture)
enum BoundStateNamesModel {
    @_FixtureState struct State {
        @TLAName(label: "Current text") var text: FormalString = "payload"
        @TLAName(label: "Current text") var Init: Int
    }

    enum Action: Hashable, Sendable {
        case visit(process: Int)
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "BoundStateNames") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope, Init: .oneOf(IntRange(0, through: 1)))
            Algorithm("workers", label: "Workers") {
                Each(Set<Int>([1]), scoped: { member, process in
                    let seen = process.localVar(label: "Visited?", initial: false)
                    Do(Action.Label.visit) {
                        state.Init.set(state.Init + member)
                        state.text.set("visited")
                        seen.set(true)
                        Stop()
                    }
                })
            }
        }
    }
}

@TLAModel(.fixture)
enum EscapedStateNamesModel {
    @_FixtureState struct State {
        var `repeat`: FormalString = "payload"
        var `default`: Int
    }
    @_FixtureConfiguration struct Configuration {
        @TLADomain(IntRange(0, through: 1)) let `switch`: Int
    }
    enum Action: Hashable, Sendable {
        case visit(process: Int)
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "EscapedStateNames") { (initialScope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: initialScope, default: .value(config.`switch`))
            Algorithm("workers", label: "Workers") {
                Each(Set<Int>([1]), scoped: { member, process in
                    let `case` = process.localVar(initial: false)
                    Do(Action.Label.visit) {
                        state.`default`.set(state.`default` + member)
                        state.`repeat`.set("visited")
                        `case`.set(true)
                        Stop()
                    }
                })
                let `defer` = Invariant { state.`default` <= 2 }
                Validation("one", label: "One") { Bind(config.`switch`, to: 1) }.checking(only: [`defer`])
            }
        }
    }
}
