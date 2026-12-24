import SwiftTLA
import SwiftTLAMacros

// Attack on the process position. The lamp's process chooses its next step from `wired`. The gate only lets a process
// branch on a Bool the process keeps ("A branch that contains an await tests a Bool kept by the process"), so the
// lamp reads `wired` in a step and returns it. The position then depends on `wired`, but `wired` is never read in an
// output, a send or a kept field: by the rules it is dropped, and no rule says what becomes of `return wired`.
// (A first version wrote `if wired { ... }` in the process body; the gate refuses it, and so it refuses the rule's
// `if try #oneOf([true, false]) { ... }` there too.)

@TLAModel
struct Lamp {
    @Outputs
    enum Output: Hashable, Sendable {
        case lit
        case dark
    }

    private(set) var wired = false

    @Process private static func run() async throws {
        while true {
            let on = try await look()
            if on {
                try await shine()
            } else {
                try await rest()
            }
        }
    }

    @Step private mutating func look() -> Bool {
        wired
    }

    @Step private mutating func shine() {
        outputs.lit()
    }

    @Step private mutating func rest() {
        outputs.dark()
    }
}

@TLAModel
struct Room {
    @Linked var lamp = Lamp()
    private(set) var sawLight = false

    @Outputs(of: \Self.$lamp)
    private mutating func lampSaid(_ output: Lamp.Output) {
        switch output {
        case .lit: sawLight = true
        case .dark: break
        }
    }

    /// Holds in full; the stand-in breaks it, and replay must catch the false finding.
    @Invariant var neverLit: Bool { !sawLight }
}
