// Written by hand by DESIGN.md's rules from Register in Senders.swift and the wall `@Linked(capacity: 1) var register`
// in Reader. R5: the register is held `@Linked` with the wall's capacity; the harness is the any-sender environment
// (one message a step, R6) and takes every output.
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct RegisterHarness {
    @Linked(capacity: 1) var register = Register()
    /// Flips on every output the harness takes. A handler case that only breaks drops the output at the member, so
    /// it never waits in the outbox; flipping a bit keeps it, so the member's output steps wait for room as they do
    /// at the real holder (R6: the environment may drain outputs late).
    private(set) var tookOutput = false

    @Action mutating func sendSet(v: Bool) throws {
        try $register.send(.set(v: v))
    }

    @Action mutating func sendGet() throws {
        try $register.send(.get)
    }

    @Outputs(of: \Self.$register)
    private mutating func registerSaid(_ output: Register.Output) {
        switch output {
        case .value: tookOutput = !tookOutput
        }
    }
}
