import SwiftTLA
import SwiftTLAMacros

/// Each `poke` arms the model once, and two strongly fair processes race to take the arm. Strong fairness promises
/// that `steal` takes it infinitely often, so the app keeps the oldest-first order across every input, whichever
/// way it runs the model.
@TLAModel
struct FairFlip {
    @Outputs enum Output: Hashable, Sendable { case took, stole }
    private(set) var armed = false
    private(set) var stoleLast = false

    @Fair @Action mutating func poke() throws {
        try #when(!armed)
        armed = true
    }

    @Fair(.strong) @Process private static func taker() async throws {
        while true { try await take() }
    }

    @Fair(.strong) @Process private static func stealer() async throws {
        while true { try await steal() }
    }

    @Step private mutating func take() -> Progress<Void> {
        guard armed else { return .pending }
        armed = false
        stoleLast = false
        outputs.took()
        return .completed()
    }

    @Step private mutating func steal() -> Progress<Void> {
        guard armed else { return .pending }
        armed = false
        stoleLast = true
        outputs.stole()
        return .completed()
    }

    @AlwaysEventually var stealsAgain: Bool { stoleLast }
}

/// The same race inside an owned member: the holder's `send` runs the member's turns, and keeps their order too.
@TLAModel
struct FairFlipHolder {
    @Owned private(set) var flip = FairFlip()

    @Fair @Action mutating func poke() throws {
        try flip.poke()
    }

    @Outputs(of: \Self.flip)
    private mutating func heard(_ output: FairFlip.Output) {
        switch output {
        case .took, .stole: break
        }
    }

    @AlwaysEventually var stealsAgain: Bool { flip.stoleLast }
}
