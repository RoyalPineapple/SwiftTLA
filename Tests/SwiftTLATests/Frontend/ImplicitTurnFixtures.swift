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
