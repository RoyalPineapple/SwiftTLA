import SwiftTLA
import SwiftTLAMacros

@Outputs
enum LampCommand: Hashable, Sendable {
    case light(level: Int)
}

@TLAModel(outputs: LampCommand.self)
struct Lamp {
    private(set) var level: Int = 0

    @Action mutating func brighten() {
        level += 1
        outputs.light(level: level)
    }
}

typealias LampSession = MachineSession<Lamp.Machine>

actor LampOwner {
    var session: LampSession?

    // Valid: the session is made on this actor and stays here.
    func connect() throws {
        session = try Lamp.Machine.makeMachine().connect { _, _ in }
    }
}

// Invalid: a session cannot leave the actor that made it.
func takeSession(from owner: LampOwner) async -> LampSession? {
    await owner.session
}

// Invalid: code with no actor cannot connect a session.
func connectWithNoActor() throws -> LampSession {
    try Lamp.Machine.makeMachine().connect { _, _ in }
}

// Invalid: a session is not Sendable.
func requireSendable<Value: Sendable>(_: Value.Type) {}
requireSendable(LampSession.self)
