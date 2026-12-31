import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ReadinessWitness {
    private(set) var armed = false
    private(set) var failAt = 2

    @Action mutating func arm(@In(0...3) failAt: Int) {
        self.failAt = failAt
        armed = true
    }

    @Process private static func run() async throws {
        while true { try await poll() }
    }

    // Same location, no write, no publication. The two raw alternatives
    // are visited in order by a probe, independently of the live picker.
    @Step private mutating func poll() throws {
        try #when(armed)
        let branch = try #oneOf(0...1)
        assert(branch != failAt)
        if failAt == 3 {
            assert(branch != 0)
            assert(branch != 1)
        }
    }
}

@TLAModel
struct ReadinessBranch {
    @Owned private(set) var witness = ReadinessWitness()

    @Action mutating func arm(@In(0...3) failAt: Int) { witness.arm(failAt: failAt) }
}

@TLAModel
struct ReadinessTree {
    @Owned private(set) var left = ReadinessBranch()
    @Owned private(set) var right = ReadinessBranch()

    @Action mutating func arm(@In(0...3) failAt: Int) { left.arm(failAt: failAt) }

    @Action mutating func both() {
        left.arm(failAt: 2)
        right.arm(failAt: 0)
    }
}

@TLAModel
struct ReadinessClaims {
    @Owned private(set) var worker = ReadinessWitness()

    @Action mutating func arm() { worker.arm(failAt: 0) }

    @Temporal var armed: TemporalProperty { .eventually(worker.armed) }
    @Eventually var marked: Bool { worker.armed }

    @AlwaysEventually var byID: TotalMap<Int, Bool> {
        TotalMap(keys: 1...2) { id in worker.failAt == id }
    }
}

@TLAModel
struct ReadinessQuestions {
    @Owned private(set) var worker = ReadinessWitness()

    // Fix the selected failing arm for the entire poll. An outside input can
    // otherwise reconfigure the worker before exploration resumes its next choice.
    @Action mutating func arm(@In(0...2) failAt: Int) throws {
        try #when(!worker.armed)
        worker.arm(failAt: failAt)
    }

    private var readyToPoll: Bool { isEnabled(.action(.poll)) }
    @Eventually var canPoll: Bool { readyToPoll }
    @LeadsTo(from: \Self.readyToPoll) var pollingWhileArmed: Bool { worker.armed }
    @Invariant var guarded: Bool { worker.failAt == 0 || isEnabled(.action(.poll)) }
    @Invariant var twice: Bool { isEnabled(.action(.poll)) && isEnabled(.action(.poll)) }
}

@TLAModel
struct NestedReadinessQuestions {
    @Owned private(set) var inner = ReadinessBranch()

    @Action mutating func arm() { inner.arm(failAt: 1) }

    @Invariant var twice: Bool {
        !inner.witness.armed || (isEnabled(.action(.poll)) && isEnabled(.action(.poll)))
    }
}

@TLAModel
struct LastChoicePasses {
    private(set) var accepted = -1

    @Process private static func run() async throws {
        try await poll()
    }

    @Step private mutating func poll() throws {
        let branch = try #oneOf(0...2)
        assert(branch == 2)
        accepted = branch
    }
}

@TLAModel
struct HoldsLastChoice {
    @Owned private(set) var worker = LastChoicePasses()
}

@TLAModel
struct LinkedOwnerPoll {
    @Linked var lamp = OS_OwnLamp()
    private(set) var armed = false
    private(set) var posted = false
    private(set) var finished = false

    @Action mutating func arm(post: Bool) throws {
        try #when(!armed)
        armed = true
        if post { try $lamp.send(.toggle) }
        posted = post
    }

    @Process private static func run() async throws {
        while true { try await poll() }
    }

    @Step private mutating func poll() throws {
        try #when(armed && !finished)
        if posted { finished = true }
    }
}
