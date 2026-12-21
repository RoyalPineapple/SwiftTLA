import SwiftTLA
import SwiftTLAMacros

@TLAName("LabeledParameters") @TLAModel
struct LabeledParametersModel {
    @TLAName(label: "Visit limit") package let limit: Int
    let enabled: Bool

    private(set) var count: Int = 0

    @TLAName("visits") @Process
    private static func run() async throws {
        try await visit()
    }

    @Step private mutating func visit() throws {
        try #when(enabled && count < limit)
        count += 1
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
}

/// A configured `leader` and the model value `Node.leader` are both written `Leader`. The model has no steps: it is
/// checked on its one start.
@TLAModel
struct ParameterAndModelValueNames {
    enum Node: CaseIterable {
        @TLAName("Leader") case leader
        @TLAName("Other") case other
    }

    @TLAName("Leader") @In(Set<Node>([Node.leader, Node.other])) let leader: Node

    private(set) var fixed: Node = Node.leader
    private(set) var selected: Node

    init(leader: Node) {
        self.leader = leader
        selected = leader
    }

    @TLAName("Fixed") @Invariant var fixedIsLeader: Bool { fixed == Node.leader }
    @TLAName("Selected") @Invariant var selectedIsConfigured: Bool { selected == leader }
}

extension LabeledParametersModel {
    static func scenarios() throws -> [CheckRequest<Machine>] {
        [.init("oneVisit", label: "One visit", configuration: .init(limit: 1, enabled: true), checking: [])]
    }
}

extension UpstreamDeclarationNames {
    static func scenarios() throws -> [CheckRequest<Machine>] {
        [.init("TwoWriters", configuration: .init(writers: [1, 2]), checking: Set(Machine.Property.allCases))]
    }
}

extension ParameterAndModelValueNames {
    static func scenarios() throws -> [CheckRequest<Machine>] {
        [
            .init("Same", configuration: try .init(leader: .leader), checking: Set(Machine.Property.allCases)),
            .init("Different", configuration: try .init(leader: .other), checking: Set(Machine.Property.allCases))
        ]
    }
}
