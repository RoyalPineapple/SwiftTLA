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

/// Two instance processes, each one synchronous region. Each region is its own turn.
@TLAModel
struct TwoRegions {
    private(set) var x = 0
    private(set) var y = 0

    @Process private mutating func left() async throws {
        x = 1
    }

    @Process private mutating func right() async throws {
        y = 1
    }

    @Invariant var eachWritesItsOwn: Bool {
        (position.left == .finished) == (x == 1) && (position.right == .finished) == (y == 1)
    }
}

/// A process that spins for ever beside one that has one step to take. Each process is fair on its own, so the spinner
/// cannot keep the finisher waiting. One promise for the whole model would let it.
@TLAModel
struct SpinnerAndFinisher {
    private(set) var ticked = false

    @Process private static func spinner() async throws {
        while true {
            try await spin()
        }
    }

    @Process private static func finisher() async throws {
        try await finish()
    }

    @Step private mutating func spin() {
        ticked.toggle()
    }

    @Step private mutating func finish() {}

    @Temporal var finisherFinishes: TemporalProperty {
        .eventually(position.finisher == .finished)
    }
}

/// `SpinnerAndFinisher` with the finisher's step marked `@Unfair`: the spinner may now run for ever.
@TLAModel
struct SpinnerAndUnfairFinisher {
    private(set) var ticked = false

    @Process private static func spinner() async throws {
        while true {
            try await spin()
        }
    }

    @Process private static func finisher() async throws {
        try await finish()
    }

    @Step private mutating func spin() {
        ticked.toggle()
    }

    @Unfair @Step private mutating func finish() {}

    @Temporal var finisherFinishes: TemporalProperty {
        .eventually(position.finisher == .finished)
    }
}

/// `left` finishes; `right` waits for a value no step writes. Nothing can run and `right` has not finished.
@TLAModel
struct StuckBesideFinished {
    private(set) var x = 0

    @Process private static func left() async throws {
        try await set()
    }

    @Process private static func right() async throws {
        try await wait()
    }

    @Step private mutating func set() {
        x = 1
    }

    @Step private mutating func wait() throws {
        try #when(x == 2)
    }
}

/// `right` waits for `left`, then both have finished: an end, not a stop.
@TLAModel
struct WaitThenFinish {
    private(set) var x = 0

    @Process private static func left() async throws {
        try await set()
    }

    @Process private static func right() async throws {
        try await wait()
    }

    @Step private mutating func set() {
        x = 1
    }

    @Step private mutating func wait() throws {
        try #when(x == 1)
    }

    @Reachable var bothFinished: Bool {
        position.left == .finished && position.right == .finished
    }
}

/// A family whose members come from a setting, beside a single process that waits for all of them.
@TLAModel
struct ConfiguredWorkers {
    let workers: Set<Int>
    private(set) var done: Set<Int> = []

    @Process private static func worker(@In(\Self.workers) id: Int) async throws {
        try await work(id)
    }

    @Process private static func auditor() async throws {
        try await audit()
    }

    @Step private mutating func work(_ id: Int) {
        done.insert(id)
    }

    @Step private mutating func audit() throws {
        try #when(done == workers)
    }

    @Invariant var auditsAfterTheWork: Bool {
        position.auditor != .finished || done == workers
    }
}

@Outputs enum DoorOut: Hashable, Sendable {
    case rang(door: Int)
}

/// Two processes that each make an output.
@TLAModel(outputs: DoorOut.self)
struct TwoDoors {
    private(set) var rung = 0

    @Process private static func front() async throws {
        try await ringFront()
    }

    @Process private static func back() async throws {
        try await ringBack()
    }

    @Step private mutating func ringFront() {
        rung += 1
        outputs.rang(door: 0)
    }

    @Step private mutating func ringBack() {
        rung += 1
        outputs.rang(door: 1)
    }
}

/// A model that holds a model with several processes.
@TLAModel
struct CommitHolder {
    @Owned private(set) var commit = Commit()

    @Invariant var decidesAfterEveryonePrepared: Bool {
        !commit.decided || commit.prepared == Commit.participants
    }
}
