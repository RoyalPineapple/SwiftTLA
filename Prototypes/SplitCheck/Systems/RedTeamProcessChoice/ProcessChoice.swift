import SwiftTLA
import SwiftTLAMacros

// R7 in a system that compiles: the lamp's process body branches on `wired`, which never leaves the lamp, so the
// stand-in drops it and the branch becomes a free choice. The gate refuses a branch on a fresh `#oneOf` in a process
// body, so split-gen puts the choice in a step of its own (`splitChoice1`), `@Unfair` by R4, and the body branches on
// the Bool the step returns. The branches give outputs only (no await), which the gate allows in a process body.

@TLAModel
struct Lamp {
    @Outputs
    enum Output: Hashable, Sendable {
        case lit
        case dark
    }

    private(set) var wired = false

    @Action mutating func wire() {
        wired = true
    }

    @Process private mutating func run() async throws {
        try await settle()
        if wired {
            outputs.lit()
        } else {
            outputs.dark()
        }
    }

    @Step private mutating func settle() {
    }
}

@TLAModel
struct Room {
    @Linked var lamp = Lamp()
    private(set) var flipped = false
    private(set) var sawLight = false

    @Action mutating func flip() throws {
        try #when(!flipped)
        flipped = true
        try $lamp.send(.wire)
    }

    @Outputs(of: \Self.$lamp)
    private mutating func lampSaid(_ output: Lamp.Output) {
        switch output {
        case .lit: sawLight = true
        case .dark: break
        }
    }

    /// Holds in full (the lamp lights only once wired, and only the room wires it); the stand-in may light without
    /// the wire, so the room's side finds a run that replay must reject.
    @Invariant var litOnlyAfterFlip: Bool { !sawLight || flipped }
}
