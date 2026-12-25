@testable import SwiftTLA

// Hand-wired, as Tests/LinkedCompositionTests/LinkedCopiesRunTests wires its holders: a holder whose input
// poke(id) sends one ring to copy id (like H_Poke.poke), and a copy that answers each ring.
enum Ring704: Hashable, Sendable { case ring }
enum Done704: Hashable, Sendable { case done }
struct Copy704: _LinkedModel, Hashable {
    var rung = 0
    var _said: [Done704] = []
    func _turns<E: Error>(_ visit: (Never) throws(E) -> Void) throws(E) {}
    static var _strong: Bool { false }
    static func _sends(_ turn: Never) -> LinkSlots {}
    static func _sends(_ input: Ring704) -> LinkSlots { LinkSlots([1]) }
    static func _port(_ said: Done704) -> Int { 0 }
    mutating func _take(_ turn: Never) -> Bool {}
    mutating func _apply(_ input: Ring704) -> Bool { rung += 1; _said.append(.done); return true }
}
enum HIn704: Hashable, Sendable { case add(Int), poke(Int), done(Int) }
enum HSaid704: Hashable, Sendable { case send(Int, Ring704), removed(Int) }
struct Holder704: _LinkedModel, Hashable {
    var ms: [Int: Copy704] = [:]
    var heard = 0
    var _said: [HSaid704] = []
    func _turns<E: Error>(_ visit: (Never) throws(E) -> Void) throws(E) {}
    static var _strong: Bool { false }
    static func _sends(_ turn: Never) -> LinkSlots {}
    static func _sends(_ input: HIn704) -> LinkSlots {
        switch input { case .add: .none; case .poke: LinkSlots([0, 1]); case .done: .none }
    }
    static func _port(_ said: HSaid704) -> Int { 1 }
    mutating func _take(_ turn: Never) -> Bool {}
    mutating func _apply(_ input: HIn704) -> Bool {
        switch input {
        case .add(let id): guard ms[id] == nil else { return false }; ms[id] = Copy704()
        case .poke(let id): guard ms[id] != nil else { return false }; _said.append(.send(id, .ring))
        case .done: heard += 1
        }
        return true
    }
}

func appRun704(_ inputs: [HIn704]) async -> String {
    let system = LinkSystem()
    let actor = LinkedActor(Holder704(), name: "top", system: system)
    let app = Mailbox<HIn704>(capacity: inputs.count, in: system)
    var woken = LinkWoken()
    for input in inputs { app.commit(input, into: &woken) }
    let away = Mailbox<HSaid704>(capacity: 16, in: system)
    let copies = LinkCopies<Holder704>(
        port: 1, role: "ms", capacity: 1, in: system, held: { $0.ms },
        carries: { said in
            switch said {
            case .send(let id, let r): .send(id, r)
            case .removed(let id): .remove(id)
            }
        },
        delivers: { id, _ in HIn704.done(id) })
    await actor.connect(inboxes: [LinkInbox(app)], ports: [LinkPort(away) { $0 }, .copies(in: system)], copies: [copies])
    actor.start()
    do throws(LinkStop) { try await system.settle() } catch { return "STOP \(error)" }
    return "settled heard=\(await actor.model.heard)"
}
