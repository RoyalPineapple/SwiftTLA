import SwiftTLA
import SwiftTLAMacros

@Outputs enum CountdownOut: Hashable, Sendable { case began }

/// `go` sets a countdown from the configuration; the process then ticks it to zero, one inside step per tick.
@TLAModel(outputs: CountdownOut.self)
struct BudgetCountdown {
    let start: Int
    private(set) var remaining = 0

    @Action mutating func go() throws {
        try #when(remaining == 0)
        remaining = start
        outputs.began()
    }

    @Process private static func run() async throws {
        while true {
            try await tick()
        }
    }

    @Step private mutating func tick() throws {
        try #when(remaining > 0)
        remaining -= 1
    }
}

@Outputs enum WriterOut: Hashable, Sendable { case startWriter }

/// At startup the process asks for a writer, then in a second turn gets ready to hear that it started. The reply is
/// taken only once both startup turns have run.
@TLAModel(outputs: WriterOut.self)
struct StartupWriter {
    private(set) var asked = false
    private(set) var ready = false
    private(set) var started = false

    @Action mutating func writerStarted() throws {
        try #when(ready && !started)
        started = true
    }

    @Process private static func run() async throws {
        try await ask()
        try await prepare()
    }

    @Step private mutating func ask() {
        asked = true
        outputs.startWriter()
    }

    @Step private mutating func prepare() {
        ready = true
    }
}

/// At startup the process asks for a writer and then counts down from the configuration, which can run past the
/// step budget.
@TLAModel(outputs: WriterOut.self)
struct StartupCountdown {
    let start: Int
    private(set) var remaining = 0
    private(set) var started = false

    @Action mutating func writerStarted() throws {
        try #when(!started)
        started = true
    }

    @Process private static func run() async throws {
        try await ask()
        while true {
            try await tick()
        }
    }

    @Step private mutating func ask() {
        remaining = start
        outputs.startWriter()
    }

    @Step private mutating func tick() throws {
        try #when(remaining > 0)
        remaining -= 1
    }
}

/// One input with a parameter domain.
@TLAModel
struct DomainCounter {
    private(set) var total = 0

    @Action mutating func add(@In(1...3) amount: Int) {
        total += amount
    }
}
