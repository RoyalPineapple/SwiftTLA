import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "LabeledParameters")
struct LabeledParametersModel {
    @TLAName(label: "Visit limit") package let limit: Int
    let enabled: Bool

    private(set) var count: Int = 0

    @Process("visits", label: "Visits")
    private static func run() async throws {
        try await visit()
    }

    @Step private mutating func visit() throws {
        try #when(enabled && count < limit)
        count += 1
    }

    static func scenarios() throws -> [Machine.ValidationScenario] {
        [.run("oneVisit", label: "One visit", configuration: try .init(limit: 1, enabled: true), checking: [])]
    }
}

@TLAModel
struct UpstreamDeclarationNames {
    @TLAName("Writers") let writers: Set<Int>

    private(set) var published = -1
    @TLAName("next_sequence") private(set) var nextSequence = 0

    @Action mutating func publish() throws {
        try #when(writers.contains(1) && nextSequence == 0)
        published = nextSequence
        nextSequence += 1
    }

    @TLAName("Unpublished") @Invariant var unpublished: Bool { nextSequence == 0 }

    static func scenarios() throws -> [Machine.ValidationScenario] {
        [.run("TwoWriters", configuration: try .init(writers: [1, 2]), checking: Set(Machine.Property.allCases))]
    }
}

@TLAModel(.fixture)
enum ParameterAndModelValueNames {
    enum Node: CaseIterable {
        @TLAName("Leader") case leader
        @TLAName("Other") case other
    }

    @_FixtureConfiguration struct Configuration {
        @TLAName("Leader") @In(Set<Node>([Node.leader, Node.other])) let leader: Node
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
