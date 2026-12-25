@testable import SwiftTLA

// The members and holders of the linked shapes, composed the way scripts/composition-shapes.py composes their Swift:
// one member, M_xyz, whose three letters say whether it has a process (x: N, P), what it holds inside (y: nothing, an
// owned Bell, a linked Bell) and its link to Svc (z: none, a send from `ring`, an await from its process). Each letter
// is a static flag of the member's `MemberShape`, and each flag adds exactly the lines the generator adds for it, so
// one conformance stands for the fifteen members (and their `_Q` variants, with an awaited `ask() -> Bool`). The
// holders are the generator's three: the one-member holder (T_L1, and P_ inside WL_L1), the wrapper (WL_L1) and the
// awaiter (AW). Authored lines are kept as written: `outputs.done()` is `_said.append(.output(.done))`,
// `try $svc.send(.ping)` is `_said.append(.svc(.ping))`, `try #when(c)` is a guard before any write.

/// What a member holds inside: the generator's middle letter.
enum InnerBell: Hashable, Sendable { case none, owned, linked }
/// The member's link to Svc: the generator's last letter.
enum SvcLink: Hashable, Sendable { case none, send, await }

/// One member variant, M_xyz (and M_xyz_Q when `asks`).
protocol MemberShape: Sendable {
    /// `@Fair` and `@Process static func run()`, with `@Step finish`.
    static var process: Bool { get }
    static var inner: InnerBell { get }
    static var svc: SvcLink { get }
    /// The `_Q` variant: an `@Action ask() -> Bool` that the AW shapes' holder awaits.
    static var asks: Bool { get }
}

extension MemberShape {
    static var asks: Bool { false }
}

enum NNN: MemberShape { static let process = false, inner = InnerBell.none, svc = SvcLink.none }
enum NNS: MemberShape { static let process = false, inner = InnerBell.none, svc = SvcLink.send }
enum NON: MemberShape { static let process = false, inner = InnerBell.owned, svc = SvcLink.none }
enum NOS: MemberShape { static let process = false, inner = InnerBell.owned, svc = SvcLink.send }
enum NLN: MemberShape { static let process = false, inner = InnerBell.linked, svc = SvcLink.none }
enum NLS: MemberShape { static let process = false, inner = InnerBell.linked, svc = SvcLink.send }
enum PNN: MemberShape { static let process = true, inner = InnerBell.none, svc = SvcLink.none }
enum PNS: MemberShape { static let process = true, inner = InnerBell.none, svc = SvcLink.send }
enum PNA: MemberShape { static let process = true, inner = InnerBell.none, svc = SvcLink.await }
enum PON: MemberShape { static let process = true, inner = InnerBell.owned, svc = SvcLink.none }
enum POS: MemberShape { static let process = true, inner = InnerBell.owned, svc = SvcLink.send }
enum POA: MemberShape { static let process = true, inner = InnerBell.owned, svc = SvcLink.await }
enum PLN: MemberShape { static let process = true, inner = InnerBell.linked, svc = SvcLink.none }
enum PLS: MemberShape { static let process = true, inner = InnerBell.linked, svc = SvcLink.send }
enum PLA: MemberShape { static let process = true, inner = InnerBell.linked, svc = SvcLink.await }

/// M_xyz_Q: the member with `@Action ask() -> Bool { asked = true; return true }` added.
enum Asking<Base: MemberShape>: MemberShape {
    static var process: Bool { Base.process }
    static var inner: InnerBell { Base.inner }
    static var svc: SvcLink { Base.svc }
    static var asks: Bool { true }
}

// MARK: - The member

/// Every member says `done`.
enum Done: Hashable, Sendable { case done }

/// Every message a member takes, across the variants. A variant only ever receives its own cases.
enum MemberInput: Hashable, Sendable, TLAValueConvertible {
    /// `@Action ring()`, from its holder.
    case ring
    /// `@Action ask() -> Bool`, awaited by its holder (the `_Q` variants).
    case ask(Caller)
    /// Its linked Bell's output, to `@Outputs(of: \Self.$inner) innerSaid`.
    case inner(Bell.Output)
    /// Svc's answer to the member's own `try await svc.ask()`.
    case svcAnsweredAsk(Caller, Bool)

    var tlaValue: TLAValue {
        switch self {
        case .ring: message("ring")
        case .ask(let caller): request("ask", caller)
        case .inner(.rang): message("rang")
        case .svcAnsweredAsk(let caller, let result): answered("ask", caller, .bool(result))
        }
    }
}

/// Everything a member says. Ports: 0 its outbox (outputs and answers, to its holder or caller), 1 Svc's inbox,
/// 2 its linked Bell's inbox.
enum MemberSaid: Hashable, Sendable {
    case output(Done)
    case answerAsk(Caller, Bool)
    case svc(Svc.Input)
    case inner(Bell.Input)
}

/// M_xyz, as the macro will write it for each variant.
struct Member<Shape: MemberShape>: _LinkedModel, Hashable, TLAValueConvertible {
    typealias Input = MemberInput
    typealias Said = MemberSaid
    /// The process's turns: `askOfSvc` sends the awaited request and waits (the await variants only); `finish` is the
    /// `@Step`.
    enum Turn: Hashable, Sendable { case askOfSvc, finish }
    enum Position: String, Hashable, Sendable { case askOfSvc, finish, Done }

    private(set) var rung = false
    private(set) var asked = false
    private(set) var innerHeard = false
    private(set) var reply = false
    /// `@Owned private(set) var inner = Bell()`: the owned Bell lives in the member's value.
    private(set) var inner = Bell()
    var position = Shape.svc == .await ? Position.askOfSvc : .finish
    /// The process's `answer`, once Svc's answer is delivered.
    var answer: Bool?
    var waiting = false
    var _said: [MemberSaid] = []

    // The authored methods.

    mutating func ring() {
        switch Shape.inner {
        case .none: break
        case .owned:
            // `inner.ring()`: an owned member's outputs reach `innerSaid` within the same step.
            inner.ring()
            let rang = inner._said
            inner._said.removeAll()
            for output in rang { innerSaid(output) }
        case .linked: _said.append(.inner(.ring))
        }
        if Shape.svc == .send { _said.append(.svc(.ping)) }
        rung = true
        if !Shape.process && Shape.inner == .none { _said.append(.output(.done)) }
    }

    mutating func ask() -> Bool {
        asked = true
        return true
    }

    mutating func innerSaid(_ output: Bell.Output) {
        switch output {
        case .rang:
            innerHeard = true
            if !Shape.process { _said.append(.output(.done)) }
        }
    }

    /// `@Step finish(_ answer: Bool)` (or `finish()`): `try #when(rung && innerHeard)`, `reply = answer`, `outputs.done()`.
    mutating func finish(_ answer: Bool?) -> Bool {
        guard rung, Shape.inner == .none || innerHeard else { return false }
        if let answer { reply = answer }
        _said.append(.output(.done))
        return true
    }

    // The conformance.

    func _turns<E: Error>(_ visit: (Turn) throws(E) -> Void) throws(E) {
        guard Shape.process else { return }
        if Shape.svc == .await { try visit(.askOfSvc) }
        try visit(.finish)
    }
    static var _strong: Bool { false }
    static func _sends(_ turn: Turn) -> LinkSlots {
        switch turn {
        case .askOfSvc: LinkSlots([0, 1])
        case .finish: LinkSlots([1])
        }
    }
    static func _sends(_ input: MemberInput) -> LinkSlots {
        switch input {
        case .ring:
            LinkSlots([!Shape.process && Shape.inner != .linked ? 1 : 0, Shape.svc == .send ? 1 : 0,
                       Shape.inner == .linked ? 1 : 0])
        case .ask: LinkSlots([1])
        case .inner: LinkSlots([Shape.process ? 0 : 1])
        case .svcAnsweredAsk: .none
        }
    }
    static func _port(_ said: MemberSaid) -> Int {
        switch said {
        case .output, .answerAsk: 0
        case .svc: 1
        case .inner: 2
        }
    }
    mutating func _take(_ turn: Turn) -> Bool {
        switch turn {
        case .askOfSvc:
            guard position == .askOfSvc, !waiting else { return false }
            _said.append(.svc(.ask(Caller())))
            waiting = true
        case .finish:
            guard position == .finish else { return false }
            if Shape.svc == .await {
                guard let answer, finish(answer) else { return false }
            } else {
                guard finish(nil) else { return false }
            }
            position = .Done
        }
        return true
    }
    mutating func _apply(_ input: MemberInput) -> Bool {
        switch input {
        case .ring: ring()
        case .ask(let caller):
            precondition(Shape.asks, "Only a _Q member has ask().")
            _said.append(.answerAsk(caller, ask()))
        case .inner(let output): innerSaid(output)
        case .svcAnsweredAsk(let caller, let result):
            guard waiting, position == .askOfSvc, caller.site == 0, !caller.retired else { return false }
            answer = result
            waiting = false
            position = .finish
        }
        return true
    }

    var tlaValue: TLAValue {
        var fields: [TLARecord.Field] = [.init("rung", .bool(rung))]
        if Shape.asks { fields.append(.init("asked", .bool(asked))) }
        if Shape.inner != .none { fields.append(.init("innerHeard", .bool(innerHeard))) }
        if Shape.inner == .owned { fields.append(.init("inner", inner.tlaValue)) }
        if Shape.process { fields.append(.init("position", .string(position.rawValue))) }
        if Shape.svc == .await {
            fields.append(.init("reply", .bool(reply)))
            fields.append(.init("answer", answer.map(TLAValue.bool) ?? .constant("None")))
            fields.append(.init("process_waiting", .bool(waiting)))
        }
        return .record(TLARecord(fields))
    }
}

// MARK: - The holders

enum Heard: Hashable, Sendable { case heard }

/// What the one-member holder takes: its action, and its members' outputs.
enum HolderInput: Hashable, Sendable, TLAValueConvertible {
    case ring
    case m(Done)
    case svc(Svc.Output)
    var tlaValue: TLAValue {
        switch self {
        case .ring: message("ring")
        case .m(.done): message("done")
        case .svc(.pong): message("pong")
        }
    }
}

/// What the one-member holder says: its outputs (port 0) and its sends to the member (port 1).
enum HolderSaid: Hashable, Sendable {
    case output(Heard)
    case member(MemberInput)
}

/// The one-member holder: the T_L1 shapes' top, and P_WL_L1_xyz inside WL_L1. `@Linked var svc = Svc()` beside `m`
/// when the member has a link (its requirement binds to it).
/// `@Fair @Action ring() { try #when(!sent); try $m.send(.ring); sent = true }`,
/// `@Outputs(of: \Self.$m) memberSaid(.done) { heard = true; outputs.heard() }`,
/// `@Outputs(of: \Self.$svc) svcSaid(.pong) { ponged = true }` (a send) or `{ break }` (an await).
struct Holder<Shape: MemberShape>: _LinkedModel, Hashable, TLAValueConvertible {
    typealias Input = HolderInput
    typealias Said = HolderSaid
    private(set) var sent = false
    private(set) var heard = false
    private(set) var ponged = false
    var _said: [HolderSaid] = []

    mutating func ring() -> Bool {
        guard !sent else { return false }
        _said.append(.member(.ring))
        sent = true
        return true
    }
    mutating func memberSaid(_ output: Done) {
        switch output {
        case .done:
            heard = true
            _said.append(.output(.heard))
        }
    }
    mutating func svcSaid(_ output: Svc.Output) {
        switch output {
        case .pong: if Shape.svc == .send { ponged = true }
        }
    }

    func _turns<E: Error>(_ visit: (Never) throws(E) -> Void) throws(E) {}
    static var _strong: Bool { false }
    static func _sends(_ turn: Never) -> LinkSlots {}
    static func _sends(_ input: HolderInput) -> LinkSlots {
        switch input {
        case .ring: LinkSlots([0, 1])
        case .m: LinkSlots([1])
        case .svc: .none
        }
    }
    static func _port(_ said: HolderSaid) -> Int {
        switch said {
        case .output: 0
        case .member: 1
        }
    }
    mutating func _take(_ turn: Never) -> Bool {}
    mutating func _apply(_ input: HolderInput) -> Bool {
        switch input {
        case .ring: return ring()
        case .m(let output): memberSaid(output)
        case .svc(let output): svcSaid(output)
        }
        return true
    }
    var tlaValue: TLAValue {
        var fields: [TLARecord.Field] = [.init("sent", .bool(sent)), .init("heard", .bool(heard))]
        if Shape.svc == .send { fields.append(.init("ponged", .bool(ponged))) }
        return .record(TLARecord(fields))
    }
}

/// WO_L1_xyz: `@Owned private(set) var p = P_WO_L1_xyz()`, `@Fair @Action ring() { try #when(!sent); try p.ring();
/// sent = true }`, `@Outputs(of: \Self.p) parentSaid(.heard) { heard = true }`. p is part of the wrapper's value: its
/// steps are the wrapper's, its outputs go to `parentSaid` in the same step, and what it sends on its links the wrapper
/// sends. So the wrapper's inputs and ports are p's, and nothing leaves by the wrapper's own outputs.
struct OwnedWrapper<Shape: MemberShape>: _LinkedModel, Hashable, TLAValueConvertible {
    typealias Input = HolderInput
    typealias Said = HolderSaid
    private(set) var p = Holder<Shape>()
    private(set) var heard = false
    private(set) var sent = false
    var _said: [HolderSaid] = []

    mutating func parentSaid(_ output: Heard) {
        switch output {
        case .heard: heard = true
        }
    }
    /// Takes what p said: its outputs go to `parentSaid`, its sends are the wrapper's.
    mutating func drainP() {
        for said in p._said {
            switch said {
            case .output(let heard): parentSaid(heard)
            case .member: _said.append(said)
            }
        }
        p._said.removeAll()
    }

    func _turns<E: Error>(_ visit: (Never) throws(E) -> Void) throws(E) {}
    static var _strong: Bool { false }
    static func _sends(_ turn: Never) -> LinkSlots {}
    static func _sends(_ input: HolderInput) -> LinkSlots {
        switch input {
        case .ring: LinkSlots([0, 1])
        case .m, .svc: .none
        }
    }
    static func _port(_ said: HolderSaid) -> Int { Holder<Shape>._port(said) }
    mutating func _take(_ turn: Never) -> Bool {}
    mutating func _apply(_ input: HolderInput) -> Bool {
        switch input {
        case .ring:
            guard !sent else { return false }
            var held = p
            guard held._apply(.ring) else { return false }
            p = held
            sent = true
        case .m, .svc:
            guard p._apply(input) else { return false }
        }
        drainP()
        return true
    }
    var tlaValue: TLAValue { .record(["p": p.tlaValue, "heard": .bool(heard), "sent": .bool(sent)]) }
}

/// WL_L1_xyz: `@Linked var p = P_WL_L1_xyz()`, `@Fair @Action ring() { try #when(!sent); try $p.send(.ring); sent = true }`,
/// `@Outputs(of: \Self.$p) parentSaid(.heard) { heard = true }`. No outputs, so its one port is `p`'s inbox.
struct Wrapper: _LinkedModel, Hashable, TLAValueConvertible {
    enum Input: Hashable, Sendable, TLAValueConvertible {
        case ring
        case p(Heard)
        var tlaValue: TLAValue {
            switch self {
            case .ring: message("ring")
            case .p(.heard): message("heard")
            }
        }
    }
    private(set) var heard = false
    private(set) var sent = false
    var _said: [HolderInput] = []

    func _turns<E: Error>(_ visit: (Never) throws(E) -> Void) throws(E) {}
    static var _strong: Bool { false }
    static func _sends(_ turn: Never) -> LinkSlots {}
    static func _sends(_ input: Input) -> LinkSlots {
        switch input {
        case .ring: LinkSlots([1])
        case .p: .none
        }
    }
    static func _port(_ said: HolderInput) -> Int { 0 }
    mutating func _take(_ turn: Never) -> Bool {}
    mutating func _apply(_ input: Input) -> Bool {
        switch input {
        case .ring:
            guard !sent else { return false }
            _said.append(.ring)
            sent = true
        case .p(.heard): heard = true
        }
        return true
    }
    var tlaValue: TLAValue { .record(["heard": .bool(heard), "sent": .bool(sent)]) }
}

/// AW_xyz: `@Linked var m = M_xyz_Q()` (and `@Linked var svc = Svc()` when m has a link),
/// `@Process mutating func go() { got = try await m.ask() }`, `memberSaid(.done) { break }`, `svcSaid(.pong) { break }`.
/// Its process is two turns: `askOfM` sends the request and waits; the answer's delivery (from m's outbox) stores it
/// and moves on; `afterAskOfM` writes `got`.
struct Awaiter: _LinkedModel, Hashable, TLAValueConvertible {
    enum Turn: Hashable, Sendable { case askOfM, afterAskOfM }
    enum Position: String, Hashable, Sendable { case askOfM, afterAskOfM, Done }
    enum Input: Hashable, Sendable, TLAValueConvertible {
        case m(Done)
        case mAnsweredAsk(Caller, Bool)
        case svc(Svc.Output)
        var tlaValue: TLAValue {
            switch self {
            case .m(.done): message("done")
            case .mAnsweredAsk(let caller, let result): answered("ask", caller, .bool(result))
            case .svc(.pong): message("pong")
            }
        }
    }
    private(set) var got = false
    var position = Position.askOfM
    var callValue: Bool?
    var waiting = false
    var _said: [MemberInput] = []

    func _turns<E: Error>(_ visit: (Turn) throws(E) -> Void) throws(E) {
        try visit(.askOfM)
        try visit(.afterAskOfM)
    }
    static var _strong: Bool { false }
    static func _sends(_ turn: Turn) -> LinkSlots { turn == .askOfM ? LinkSlots([1]) : .none }
    static func _sends(_ input: Input) -> LinkSlots { .none }
    static func _port(_ said: MemberInput) -> Int { 0 }
    mutating func _take(_ turn: Turn) -> Bool {
        switch turn {
        case .askOfM:
            guard position == .askOfM, !waiting else { return false }
            _said.append(.ask(Caller()))
            waiting = true
        case .afterAskOfM:
            guard position == .afterAskOfM, let callValue else { return false }
            got = callValue
            position = .Done
        }
        return true
    }
    mutating func _apply(_ input: Input) -> Bool {
        switch input {
        case .m(.done), .svc(.pong): break
        case .mAnsweredAsk(let caller, let result):
            guard waiting, position == .askOfM, caller.site == 0, !caller.retired else { return false }
            callValue = result
            waiting = false
            position = .afterAskOfM
        }
        return true
    }
    var tlaValue: TLAValue {
        .record(["got": .bool(got), "position": .string(position.rawValue),
                 "processCallValue_0": callValue.map(TLAValue.bool) ?? .constant("None"),
                 "process_waiting": .bool(waiting)])
    }
}
