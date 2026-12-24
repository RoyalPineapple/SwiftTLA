// Written by hand by the DESIGN.md rules from Turnstile in Refusal.swift.
//   dropped unlocked: never leaves in an output; tested at Refusal.swift:14 -> `#when` removed
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct TurnstileStandIn {
    @Action mutating func push() throws {
        // Refusal.swift:14 try #when(unlocked) -- removed
    }
}
