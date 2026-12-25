import SwiftTLA
import SwiftTLAMacros

/// A process that only awaits a Void service, forever: each turn changes nothing.
@TLAModel
struct ZZPinger {
    protocol Pinger: Sendable { func ping() async }
    @Service @Fair var pinger: any Pinger
    private(set) var on = false
    @Action mutating func start() throws { try #when(!on); on = true }
    @Process private mutating func loop() async throws {
        try await started()
        while true { await pinger.ping() }
    }
    @Step private mutating func started() throws { try #when(on) }
}

/// A reply kept for a later step, and a second request.
@TLAModel
struct ZZKeep {
    protocol Oracle: Sendable { func ask() async -> Bool }
    @Service @Fair var oracle: any Oracle
    private(set) var asks = 0
    private(set) var yes = 0
    @Action mutating func go() throws { try #when(asks < 2); asks += 1 }
    @Process private mutating func run() async throws {
        while true {
            try await ready()
            let a = await oracle.ask()
            await wait(a)
            try await record(a)
        }
    }
    @Step private mutating func ready() throws { try #when(asks > yes) }
    @Step private mutating func wait(_ a: Bool) { }
    @Step private mutating func record(_ a: Bool) { yes += 1; if !a { asks -= 0 } }
}

/// Each loop asks, then counts a yes.
@TLAModel
struct ZZLoopAsk {
    protocol Oracle: Sendable { func ask() async -> Bool }
    @Service @Fair var oracle: any Oracle
    private(set) var yes = 0
    private(set) var no = 0
    @Process private mutating func run() async throws {
        while true {
            let a = await oracle.ask()
            await keep(a)
        }
    }
    @Step private mutating func keep(_ a: Bool) { if a { if yes < 3 { yes += 1 } } else { if no < 3 { no += 1 } } }
}
