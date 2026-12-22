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

@TLAModel struct KeptValueGuard {
    private(set) var count = 0

    @Process private static func run() async throws {
        while true {
            let open = try await serve()
            guard open else { return }
        }
    }

    @Step private mutating func serve() -> Bool {
        count += 1
        return count < 2
    }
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

@TLAModel struct ImplicitDecline {
    private(set) var accepted = true
    private(set) var score = 9
    private(set) var answered = false

    @Process private mutating func run() async throws {
        let decision = try await decline()
        accepted = decision
        let amount = try await quote()
        score = 1
        score = amount
        answered = true
    }

    @Step private func decline() -> Bool { false }
    @Step private func quote() -> Int { 0 }
    @TLAName("Consistent") @Invariant var consistent: Bool {
        answered ? !accepted && score == 0 : score == 9
    }

    @TLAName("AlwaysPositive") @Invariant var alwaysPositive: Bool { score > 0 }
}

@TLAModel struct ImplicitSettlement {
    private(set) var count = 3
    private(set) var observed = 0

    @Process private mutating func run() async throws {
        count += 1
        observed = count
        count += observed
    }

    @Invariant var atomic: Bool { (count == 3 && observed == 0) || (count == 8 && observed == 4) }
}

@TLAModel struct NamedSettlement {
    private(set) var count = 3
    private(set) var observed = 0

    @Process private static func run() async throws { try await settle() }

    @Step private mutating func settle() {
        count += 1
        observed = count
        count += observed
    }

    @Invariant var atomic: Bool { (count == 3 && observed == 0) || (count == 8 && observed == 4) }
}
