// A process: a loop that a step's Bool ends, then one more step, then the end.
@TLAModel struct Countdown {
    var left = 3
    var rung = false

    @Fair @Process static func run() async throws {
        while try await tick() {}
        try await ring()
    }

    @Step private mutating func tick() -> Bool {
        guard left > 0 else { return false }
        left -= 1
        return true
    }

    @Step private mutating func ring() {
        rung = true
    }

    @Invariant var ringsOnlyAtZero: Bool { !rung || left == 0 }
    @Temporal var ringsAtLast: TemporalProperty { .eventually(rung) }
}

// The process waits for a step that can never run: TLC reports the deadlock.
@TLAModel struct Stuck {
    var ready = false

    @Process static func run() async throws {
        try await go()
    }

    @Step private mutating func go() throws {
        try #when(ready)
        ready = false
    }
}
