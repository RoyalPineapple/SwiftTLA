import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel(.fixture)
enum LabeledParametersModel {
    @_FixtureConfiguration struct Configuration {
        @TLAName(label: "Visit limit") @TLADomain(IntRange(0, through: 2)) package let limit: Int
        let enabled: Bool
    }

    @_FixtureState struct State {
        var count: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case visit
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "LabeledParameters") { state, config in
            Algorithm("visits", label: "Visits") {
                Do(Action.visit, when: config.enabled && state.count < config.limit) {
                    Assign(state.count, to: state.count + 1)
                }
            }
            Validation("oneVisit", label: "One visit") {
                Bind(config.limit, to: 1)
                Bind(config.enabled, to: true)
            }
        }
    }
}

@TLAModel(.fixture)
enum UpstreamDeclarationNames {
    @_FixtureConfiguration struct Configuration {
        @TLAName("Writers") @TLADomain(Set<Set<Int>>([[1, 2]])) let writers: Set<Int>
    }
    @_FixtureState struct State {
        var published = -1
        @TLAName("next_sequence") var nextSequence = 0
    }
    enum Action: String, CaseIterable, Sendable { case publish }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "UpstreamDeclarationNames") { (state: State.Fields, config: Configuration.Fields) in
            Do(Action.publish) {
                Guard(config.writers.contains(1) && state.nextSequence == 0)
                state.published.set(state.nextSequence)
                state.nextSequence.set(state.nextSequence + 1)
            }
            Invariant("Unpublished") { state.nextSequence == 0 }
            Validation("TwoWriters") { Bind(config.writers, to: Set<Int>([1, 2])) }
        }
    }
}

@TLAModel(.fixture)
enum ParameterAndModelValueNames {
    enum Node: CaseIterable {
        @TLAName("Leader") case leader
        @TLAName("Other") case other
    }

    @_FixtureConfiguration struct Configuration {
        @TLAName("Leader") let leader: Node
    }
    @_FixtureState struct State {
        var fixed: Node = Node.leader
        var selected: Node
    }
    enum Action: Hashable, Sendable {}

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "ParameterAndModelValueNames") { (initialScope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: initialScope, selected: .value(config.leader))
            Invariant("Fixed") { state.fixed == Node.leader }
            Invariant("Selected") { state.selected == config.leader }
            Validation("Same") { Bind(config.leader, to: Node.leader) }
            Validation("Different") { Bind(config.leader, to: Node.other) }
        }
    }
}
