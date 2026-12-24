import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct OnceSvcC {
    @Outputs enum Output: Hashable, Sendable { case pong }
    private(set) var asked = false
    @Action mutating func ask() -> Bool {
        let first = !asked
        asked = true
        return first
    }
}

/// A copy with one required link. Its process asks svc once; the first asker of a service gets true.
@Fair @TLAModel
struct AskerC {
    @Outputs enum Output: Hashable, Sendable { case done }
    private(set) var reply = false
    private(set) var finished = false
    private(set) var poked = false
    @Linked var svc: OnceSvcC
    @Process private static func run() async throws {
        let answer = try await svc.ask()
        try await finish(answer)
    }
    @Step private mutating func finish(_ answer: Bool) throws {
        reply = answer
        finished = true
        outputs.done()
    }
    @Action mutating func poke() { poked = true }
}

/// A linked copy with one required link that reports the answer it got.
@Fair @TLAModel
struct AskerL {
    @Outputs enum Output: Hashable, Sendable { case done(answer: Bool) }
    private(set) var finished = false
    @Linked var svc: OnceSvcC
    @Process private static func run() async throws {
        let answer = try await svc.ask()
        try await finish(answer)
    }
    @Step private mutating func finish(_ answer: Bool) throws {
        finished = true
        outputs.done(answer: answer)
    }
}

