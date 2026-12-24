// Written by hand by the DESIGN.md rules from Caller in Quiet.swift, with Echo replaced by EchoStandIn.
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct CallerWithEchoStandIn {
    @Linked var echo = EchoStandIn()
    private(set) var sent = false
    private(set) var heard = false

    @Action mutating func call() throws {
        try #when(!sent)
        sent = true
        try $echo.send(.ping)
    }

    @Outputs(of: \Self.$echo)
    private mutating func echoSaid(_ output: EchoStandIn.Output) {
        switch output {
        case .pong: heard = true
        }
    }

    @Invariant var neverHearsPong: Bool { !heard }

    // `@Invariant var neverIdle: Bool { !isIdle }` would attack through `isIdle` (the stand-in's worker can always run,
    // so the stand-in is never idle), but the SwiftTLAGate build plugin refuses `isIdle` in a claim: "`isIdle` is not
    // a property, parameter or `let` of this model." (a library finding; the docs allow it).
}
