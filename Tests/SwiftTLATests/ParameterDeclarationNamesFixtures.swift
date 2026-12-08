import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum LabeledParametersModel {
    struct Configuration {
        @TLAName(label: "Visit limit") @TLADomain(IntRange(0, through: 2)) package let limit: Int
        let enabled: Bool
    }

    struct State {
        var count: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case visit
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "LabeledParameters") { state, config in
            let visits = Algorithm(label: "Visits") {
                Do(Action.visit, when: config.enabled && state.count < config.limit) {
                    Assign(state.count, to: state.count + 1)
                }
            }
            visits
            let oneVisit = SwiftTLA.Validation(label: "One visit") {
                Bind(config.limit, to: 1)
                Bind(config.enabled, to: true)
            }
            oneVisit
        }
    }
}

@TLAModel
enum UpstreamDeclarationNames {
    struct Configuration {
        @TLAName("Writers") @TLADomain(Set<Set<Int>>([[1, 2]])) let writers: Set<Int>
    }
    struct State {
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
            SwiftTLA.Validation("TwoWriters") { Bind(config.writers, to: Set<Int>([1, 2])) }
        }
    }
}

@TLAModel
enum ParameterAndModelValueNames {
    enum Node: String, CaseIterable, FiniteTLAValueDomain {
        case leader = "Leader", other = "Other"
        static let finiteValues = allCases
        static var defaultValue: Self { .leader }
        var tlaValue: TLAValue { .constant(rawValue) }
    }

    struct Configuration {
        @TLAName("Leader") let leader: Node
    }
    struct State {
        var fixed: Node = Node.leader
        var selected: Node
    }
    enum Action: Hashable, Sendable {}

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "ParameterAndModelValueNames") { (initialScope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: initialScope, selected: .value(config.leader))
            Invariant("Fixed") { state.fixed == Node.leader }
            Invariant("Selected") { state.selected == config.leader }
            SwiftTLA.Validation("Same") { Bind(config.leader, to: Node.leader) }
            SwiftTLA.Validation("Different") { Bind(config.leader, to: Node.other) }
        }
    }
}
