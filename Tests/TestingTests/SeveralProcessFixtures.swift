import SwiftTLA
import SwiftTLAMacros

/// Two participants prepare, then a coordinator decides, then each participant learns the decision. Each process has
/// its own position: `position.coordinator`, and `position.participant[id]` for each member of the family.
@TLAModel
struct Commit {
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

/// `Commit` with a coordinator that decides as soon as one participant has prepared.
@TLAModel
struct CommitBeforeEveryonePrepared {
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
        try #when(prepared.count >= 1)
        decided = true
    }

    @Invariant var decidesAfterEveryonePrepared: Bool {
        position.coordinator != .finished || prepared == Self.participants
    }
}

/// Two single processes beside an input: the reader waits for a request and keeps what it read for its next step;
/// the ticker runs once on its own.
@TLAModel
struct RequestRelay {
    private(set) var requested = false
    private(set) var copied = 0
    private(set) var ticks = 0

    @Action mutating func request() throws {
        try #when(!requested)
        requested = true
    }

    @Process private static func reader() async throws {
        let value = try await read()
        try await write(value)
    }

    @Process private static func ticker() async throws {
        try await tick()
    }

    @Step private mutating func read() throws -> Int {
        try #when(requested)
        return 3
    }

    @Step private mutating func write(_ value: Int) {
        copied = value
    }

    @Step private mutating func tick() {
        ticks += 1
    }

    @Invariant var copiesWhatItRead: Bool { copied == 0 || copied == 3 }

    @Invariant var readsOnlyARequest: Bool { position.reader == .read || requested }

    @Temporal var copiesARequest: TemporalProperty { .leadsTo(requested, copied == 3) }
}
