import SwiftTLA
import SwiftTLAMacros

// Catalog SS4 (soundness/attack-safety/models/a3/Senders.tla): one linked register with two senders into its inbox.
// The reader asks twice; the writer, an owned member bound to the same register, writes `true` once. The reader's
// claim: it only ever hears `false` (it believes it is the register's only writer).
// SwiftTLA has one way to give a linked member two senders: bind the holder's role to an owned member
// (`Writer(register: \Self.$register)`), so the second sender is inside the holder, not a third model beside it.

@TLAModel
struct Register {
    @Outputs
    enum Output: Hashable, Sendable {
        case value(v: Bool)
    }

    private(set) var value = false

    @Action mutating func set(v: Bool) {
        value = v
    }

    @Action mutating func get() {
        outputs.value(v: value)
    }
}

@TLAModel
struct Writer {
    @Linked var register: Register
    private(set) var wrote = false

    @Action mutating func write() throws {
        try #when(!wrote)
        wrote = true
        try $register.send(.set(v: true))
    }
}

@TLAModel
struct Reader {
    @Linked(capacity: 1) var register = Register()
    @Owned private(set) var writer = Writer(register: \Self.$register)
    private(set) var asked = 0
    private(set) var heardTrue = false

    /// The writer's turn (a process in the TLA+; SwiftTLA sends from an action of a model with members).
    @Action mutating func write() throws {
        try writer.write()
    }

    @Action mutating func ask() throws {
        try #when(asked < 2)
        asked += 1
        try $register.send(.get)
    }

    @Outputs(of: \Self.$register)
    private mutating func registerSaid(_ output: Register.Output) {
        switch output {
        case .value(let v):
            if v {
                heardTrue = true
            }
        }
    }

    @Invariant var onlyFalse: Bool { !heardTrue }
}
