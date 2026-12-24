import SwiftTLA
import SwiftTLAMacros

// Attack on soundness steps 2 and 3 through a refusal.
// The turnstile refuses a push while locked. `unlocked` never leaves it, so the stand-in drops the field and
// removes the guard: the stand-in takes every push, so the walker's side finds no unaccepted message. The harness
// sets the refused push aside and stops, which is not a finding. The real system refuses the walker's push.

@TLAModel
struct Turnstile {
    private(set) var unlocked = false

    @Action mutating func push() throws {
        try #when(unlocked)
    }
}

@TLAModel
struct Walker {
    @Linked var turnstile = Turnstile()
    private(set) var walked = false

    @Action mutating func walk() throws {
        try #when(!walked)
        walked = true
        try $turnstile.send(.push)
    }
}
