import SwiftTLA
import SwiftTLAMacros

@TLAModel struct ImplicitReservation {
    private(set) var reserved = false
    private(set) var answered = false

    @Process private mutating func buy() async throws {
        reserved = available()
        if reserved { answered = true }
    }

    private func available() -> Bool { !answered }
    @Invariant var atomicAnswer: Bool { reserved == answered }
}

@TLAModel struct ImplicitTransfer {
    private(set) var balance = 10
    private(set) var done = false

    @Process private mutating func transfer() async throws {
        balance -= 3
        let amount = try await credit()
        balance += amount
        done = true
    }

    @Step private mutating func credit() -> Int {
        balance += 1
        return 2
    }
}

@TLAModel struct RefusedImplicitTransfer {
    private(set) var balance = 0

    @Process private mutating func transfer() async throws {
        balance += 1
        try #when(balance > 1)
    }
}

@TLAModel struct ImplicitJoin {
    private(set) var first = false
    private(set) var second = false

    @Process private mutating func run() async throws {
        let go = try await decide()
        if go {
            try await named()
            first = true
        }
        second = true
    }

    @Step private func decide() -> Bool { true }
    @Step private func named() {}
    @Invariant var joined: Bool { first == second }
}

@TLAModel struct ImplicitGuard {
    private(set) var count = 0

    @Process private mutating func run() async throws {
        let accepted = try await decide()
        count = 1
        guard accepted else { return }
        count = 2
    }

    @Step private func decide() -> Bool { true }
}

@TLAModel struct ImplicitShadow {
    private(set) var saved = 99
    private(set) var observed = 0

    @Process private mutating func run() async throws {
        let saved = 7
        observed = saved
        try await named()
        observed = saved + 1
    }

    @Step private func named() {}
}
