// Two kinds of process on one state: each participant prepares and then learns the decision,
// and the coordinator decides once every participant has prepared.
@TLAModel struct Commit {
    static let participants: Set<Int> = Set(0...1)
    private(set) var prepared: Set<Int> = []
    private(set) var decided = false

    @Process private static func participant(@In(participants) id: Int) async throws {
        try await prepare(id)
        try await learn(id)
    }

    @Process private static func coordinator() async throws {
        try await decide()
    }

    @Step private mutating func prepare(_ id: Int) {
        prepared.insert(id)
    }

    @Step private mutating func learn(_ id: Int) throws {
        try #when(decided)
    }

    @Step private mutating func decide() throws {
        try #when(prepared == Self.participants)
        decided = true
    }

    @Invariant var decidesAfterEveryonePrepared: Bool {
        position.coordinator != .finished || prepared == Self.participants
    }

    @Invariant var learnsOnlyADecision: Bool {
        Self.participants.allSatisfy { position.participant[$0] != .finished || decided }
    }

    @Temporal var everyoneLearns: TemporalProperty {
        .eventually(Self.participants.allSatisfy { position.participant[$0] == .finished })
    }
}
