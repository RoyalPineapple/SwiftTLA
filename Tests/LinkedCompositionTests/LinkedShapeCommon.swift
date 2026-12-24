@testable import SwiftTLA

// The pieces every linked shape shares: Bell and Svc (Common.swift of Tests/CompositionShapeTests/Shapes) with their
// `_LinkedModel` conformances written by hand as the macro will write them, and the export's spelling of messages and
// callers. The members and holders are in LinkedShapeMembers.swift. Authored methods are kept as written
// (`outputs.rang()` is `_said.append(.rang)`). The formal values are the export's: records by the author's field
// names, a message as `[action |-> arguments]`.

/// `[name |-> payload]`: a message as the export writes it.
func message(_ name: String, _ payload: TLAValue = .tuple([])) -> TLAValue { .record([name: payload]) }

/// An awaited request's caller: the export's `LinkedReturnAddress`, one case per call route in the whole system
/// (`caller0`, `caller1`, ... in the order the export numbers them), each with its call site. The model that calls
/// knows only its site; the route is the system's, so the caller's link writes it (`LinkedShapes.routed`), as the
/// holder's wiring will.
struct Caller: Hashable, Sendable, TLAValueConvertible {
    var route = 0
    var site = 0
    var retired = false
    var tlaValue: TLAValue {
        .record(TLARecord([.init("caller\(route)", .record(["site": .int(site), "retired": .bool(retired)]))]))
    }
}

func request(_ action: String, _ caller: Caller) -> TLAValue { message(action, .record(["_caller": caller.tlaValue])) }
func answered(_ action: String, _ caller: Caller, _ result: TLAValue) -> TLAValue {
    message("_return_" + action, .record(["_caller": caller.tlaValue, "result": result]))
}

// MARK: - Members with no links

struct Bell: _LinkedModel, Hashable, TLAValueConvertible {
    enum Output: Hashable, Sendable { case rang }
    enum Input: Hashable, Sendable, TLAValueConvertible {
        case ring
        var tlaValue: TLAValue { message("ring") }
    }
    private(set) var rang = false
    var _said: [Output] = []

    mutating func ring() {
        rang = true
        _said.append(.rang)
    }

    static func _turns<E: Error>(_ visit: (Never) throws(E) -> Void) throws(E) {}
    static var _strong: Bool { false }
    static func _sends(_ turn: Never) -> LinkSlots {}
    static func _sends(_ input: Input) -> LinkSlots { LinkSlots([1]) }
    static func _port(_ said: Output) -> Int { 0 }
    mutating func _take(_ turn: Never) -> Bool {}
    mutating func _apply(_ input: Input) -> Bool {
        ring()
        return true
    }
    var tlaValue: TLAValue { .record(["rang": .bool(rang)]) }
}

struct Svc: _LinkedModel, Hashable, TLAValueConvertible {
    enum Output: Hashable, Sendable { case pong }
    enum Input: Hashable, Sendable, TLAValueConvertible {
        case ping
        case ask(Caller)
        var tlaValue: TLAValue {
            switch self {
            case .ping: message("ping")
            case .ask(let caller): request("ask", caller)
            }
        }
    }
    enum Said: Hashable, Sendable {
        case output(Output)
        case answerAsk(Caller, Bool)
    }
    private(set) var pinged = false
    private(set) var asked = false
    var _said: [Said] = []

    mutating func ping() {
        pinged = true
        _said.append(.output(.pong))
    }
    mutating func ask() -> Bool {
        asked = true
        return true
    }

    static func _turns<E: Error>(_ visit: (Never) throws(E) -> Void) throws(E) {}
    static var _strong: Bool { false }
    static func _sends(_ turn: Never) -> LinkSlots {}
    static func _sends(_ input: Input) -> LinkSlots { LinkSlots([1]) }
    static func _port(_ said: Said) -> Int { 0 }
    mutating func _take(_ turn: Never) -> Bool {}
    mutating func _apply(_ input: Input) -> Bool {
        switch input {
        case .ping: ping()
        case .ask(let caller): _said.append(.answerAsk(caller, ask()))
        }
        return true
    }
    var tlaValue: TLAValue { .record(["pinged": .bool(pinged), "asked": .bool(asked)]) }
}
