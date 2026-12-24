@testable import SwiftTLA

// The linked-copies shapes (T_LC, WO_LC, WL_LC), wired by hand as the macro will wire them: the holder of
// `@Linked var ms: [MemberID<M_xyz>: M_xyz]` says each send to a copy with the copy's id, and each copy's outbox
// carries its outputs to the holder's `memberSaid(_:from:)` with the copy's id. The copies are `Member<Shape>`.

/// `MemberID<M_xyz>`: the export writes copy n of M_xyz as the constant `M_xyzn`.
struct CopyID: Hashable, Sendable, TLAValueConvertible {
    let model: String
    let number: Int
    var tlaValue: TLAValue { .constant("\(model)\(number)") }
}

/// What the copies holder takes: its action `add(_ id:)`, and a copy's output with the copy's id.
enum CopiesInput: Hashable, Sendable, TLAValueConvertible, CustomStringConvertible {
    case add(CopyID)
    /// T_LC_Reopen's `reopen(_ id:)`.
    case reopen(CopyID)
    case ms(CopyID, Done)
    var tlaValue: TLAValue {
        switch self {
        case .add(let id): message("add", .record(["id": id.tlaValue]))
        case .reopen(let id): message("reopen", .record(["id": id.tlaValue]))
        case .ms(_, .done): message("done")
        }
    }
    var description: String {
        switch self {
        case .add: "add"
        case .reopen: "reopen"
        case .ms: "memberSaid"
        }
    }
}

/// What the copies holder says: its outputs (port 0) and its sends to a copy (port 1).
enum CopiesSaid: Hashable, Sendable {
    case output(Heard)
    case ms(CopyID, MemberInput)
    /// `$ms.removeValue(forKey: id)`: the copy leaves, with its mailboxes.
    case removed(CopyID)
}

/// T_LC_xyz and P_WO_LC_xyz, P_WL_LC_xyz: `@Linked var ms: [MemberID<M_xyz>: M_xyz] = [:]`,
/// `@Fair @Action add(_ id:) { try #when($ms[id] == nil); $ms.insert(M_xyz(), forKey: id); try $ms[id]?.send(.ring) }`,
/// `@Outputs(of: \Self.$ms) memberSaid(.done, from: id) { heard.insert(id); outputs.heard() }`.
struct CopiesHolder<Shape: MemberShape>: _LinkedModel, Hashable, TLAValueConvertible {
    typealias Input = CopiesInput
    typealias Said = CopiesSaid
    /// The copies as inserted: from then on each copy's value is its own, in the composer's state.
    private(set) var ms: [CopyID: Member<Shape>] = [:]
    private(set) var heard: Set<CopyID> = []
    var _said: [CopiesSaid] = []

    func _turns<E: Error>(_ visit: (Never) throws(E) -> Void) throws(E) {}
    static var _strong: Bool { false }
    static func _sends(_ turn: Never) -> LinkSlots {}
    static func _sends(_ input: CopiesInput) -> LinkSlots {
        switch input {
        case .add, .reopen: LinkSlots([0, 1])
        case .ms: LinkSlots([1])
        }
    }
    static func _port(_ said: CopiesSaid) -> Int {
        switch said {
        case .output: 0
        case .ms, .removed: 1
        }
    }
    mutating func _take(_ turn: Never) -> Bool {}
    mutating func _apply(_ input: CopiesInput) -> Bool {
        switch input {
        case .add(let id):
            guard ms[id] == nil else { return false }
            ms[id] = Member()
            _said.append(.ms(id, .ring))
        case .reopen: preconditionFailure("T_LC_NNN has no reopen.")
        case .ms(let id, .done):
            heard.insert(id)
            _said.append(.output(.heard))
        }
        return true
    }
    var tlaValue: TLAValue { .record(["heard": .set(Set(heard.map(\.tlaValue)))]) }
}

/// T_LC_Reopen (Tests/Fixtures/LinkedCopies): T_LC_NNN with `reopen(_ id:)`, once: `try #when($ms[id] != nil &&
/// !reopened); $ms.removeValue(forKey: id); $ms.insert(M_NNN(), forKey: id); try $ms[id]?.send(.ring); reopened = true`.
struct ReopeningHolder<Shape: MemberShape>: _LinkedModel, Hashable, TLAValueConvertible {
    typealias Input = CopiesInput
    typealias Said = CopiesSaid
    private(set) var ms: [CopyID: Member<Shape>] = [:]
    private(set) var heard: Set<CopyID> = []
    private(set) var reopened = false
    var _said: [CopiesSaid] = []

    func _turns<E: Error>(_ visit: (Never) throws(E) -> Void) throws(E) {}
    static var _strong: Bool { false }
    static func _sends(_ turn: Never) -> LinkSlots {}
    static func _sends(_ input: CopiesInput) -> LinkSlots { CopiesHolder<Shape>._sends(input) }
    static func _port(_ said: CopiesSaid) -> Int { CopiesHolder<Shape>._port(said) }
    mutating func _take(_ turn: Never) -> Bool {}
    mutating func _apply(_ input: CopiesInput) -> Bool {
        switch input {
        case .add(let id):
            guard ms[id] == nil else { return false }
            ms[id] = Member()
            _said.append(.ms(id, .ring))
        case .reopen(let id):
            guard ms[id] != nil && !reopened else { return false }
            ms[id] = nil
            _said.append(.removed(id))
            ms[id] = Member()
            _said.append(.ms(id, .ring))
            reopened = true
        case .ms(let id, .done):
            heard.insert(id)
            _said.append(.output(.heard))
        }
        return true
    }
    var tlaValue: TLAValue { .record(["heard": .set(Set(heard.map(\.tlaValue))), "reopened": .bool(reopened)]) }
}

/// WO_LC_xyz: `@Owned private(set) var p = P_WO_LC_xyz()`, `@Fair @Action add(_ id:) { try #when(!sentIDs.contains(id));
/// try p.add(id); sentIDs.insert(id) }`, `@Outputs(of: \Self.p) parentSaid(.heard) { heard = true }`.
struct OwnedCopiesWrapper<Shape: MemberShape>: _LinkedModel, Hashable, TLAValueConvertible {
    typealias Input = CopiesInput
    typealias Said = CopiesSaid
    private(set) var p = CopiesHolder<Shape>()
    private(set) var heard = false
    private(set) var sentIDs: Set<CopyID> = []
    var _said: [CopiesSaid] = []

    func _turns<E: Error>(_ visit: (Never) throws(E) -> Void) throws(E) {}
    static var _strong: Bool { false }
    static func _sends(_ turn: Never) -> LinkSlots {}
    static func _sends(_ input: CopiesInput) -> LinkSlots {
        switch input {
        case .add, .reopen: LinkSlots([0, 1])
        case .ms: .none
        }
    }
    static func _port(_ said: CopiesSaid) -> Int { CopiesHolder<Shape>._port(said) }
    mutating func _take(_ turn: Never) -> Bool {}
    mutating func _apply(_ input: CopiesInput) -> Bool {
        if case .add(let id) = input {
            guard !sentIDs.contains(id) else { return false }
            var held = p
            guard held._apply(input) else { return false }
            p = held
            sentIDs.insert(id)
        } else {
            guard p._apply(input) else { return false }
        }
        // p's outputs go to `parentSaid` in the same step; its sends are the wrapper's.
        for said in p._said {
            switch said {
            case .output(.heard): heard = true
            case .ms, .removed: _said.append(said)
            }
        }
        p._said.removeAll()
        return true
    }
    var tlaValue: TLAValue {
        .record(["p": p.tlaValue, "heard": .bool(heard), "sentIDs": .set(Set(sentIDs.map(\.tlaValue)))])
    }
}

/// WL_LC_xyz: `@Linked var p = P_WL_LC_xyz()`, `@Fair @Action add(_ id:) { try #when(!sentIDs.contains(id));
/// try $p.send(.add(id: id)); sentIDs.insert(id) }`, `@Outputs(of: \Self.$p) parentSaid(.heard) { heard = true }`.
struct CopiesWrapper: _LinkedModel, Hashable, TLAValueConvertible {
    enum Input: Hashable, Sendable, TLAValueConvertible, CustomStringConvertible {
        case add(CopyID)
        case p(Heard)
        var tlaValue: TLAValue {
            switch self {
            case .add(let id): message("add", .record(["id": id.tlaValue]))
            case .p(.heard): message("heard")
            }
        }
        var description: String {
            switch self {
            case .add: "add"
            case .p: "parentSaid"
            }
        }
    }
    private(set) var heard = false
    private(set) var sentIDs: Set<CopyID> = []
    var _said: [CopiesInput] = []

    func _turns<E: Error>(_ visit: (Never) throws(E) -> Void) throws(E) {}
    static var _strong: Bool { false }
    static func _sends(_ turn: Never) -> LinkSlots {}
    static func _sends(_ input: Input) -> LinkSlots {
        switch input {
        case .add: LinkSlots([1])
        case .p: .none
        }
    }
    static func _port(_ said: CopiesInput) -> Int { 0 }
    mutating func _take(_ turn: Never) -> Bool {}
    mutating func _apply(_ input: Input) -> Bool {
        switch input {
        case .add(let id):
            guard !sentIDs.contains(id) else { return false }
            _said.append(.add(id))
            sentIDs.insert(id)
        case .p(.heard): heard = true
        }
        return true
    }
    var tlaValue: TLAValue { .record(["heard": .bool(heard), "sentIDs": .set(Set(sentIDs.map(\.tlaValue)))]) }
}

extension LinkedShapes {
    /// The ids `#check(copies: 2)` gives a copies link of M_xyz.
    static func copyIDs(_ model: String) -> [CopyID] { [1, 2].map { CopyID(model: model, number: $0) } }

    /// The copies shape `name` (T_LC_xyz, WO_LC_xyz or WL_LC_xyz) as the composer composes it.
    static func copiesComposition(_ name: String) -> LinkedComposition {
        // T_LC_Reopen holds M_NNN.
        let (kind, letters) = name == "T_LC_Reopen" ? (name, "NNN") : (String(name.dropLast(4)), String(name.suffix(3)))
        guard let shape = variants[letters] else { preconditionFailure("No member for \(name).") }
        func composed<Shape: MemberShape>(_: Shape.Type) -> LinkedComposition {
            let model = "M_" + letters
            let ids = copyIDs(model)
            /// The copies holder's port to its copies.
            let toCopies = LinkedPort<CopiesSaid>.toCopies { said in
                switch said {
                case .ms(let id, let input): return LinkedMessage(toCopy: AnyHashable(id), of: 0, input)
                case .removed(let id): return LinkedMessage(removing: AnyHashable(id), of: 0)
                case .output: notOnThisPort()
                }
            }
            switch kind {
            case "T_LC":
                var composition = LinkedComposition(CopiesHolder<Shape>(), inputs: ids.map(CopiesInput.add),
                                                    ports: [.leaves, toCopies])
                composition.linkCopies(role: "ms", heldBy: 0, outputsHandler: "memberSaid",
                                       held: { (holder: CopiesHolder<Shape>) in holder.ms },
                                       outbox: { id, said in Self.copyOutput(id, said, to: 0) }, formalID: \.tlaValue)
                return composition
            case "T_LC_Reopen":
                var composition = LinkedComposition(ReopeningHolder<Shape>(),
                                                    inputs: ids.map(CopiesInput.add) + ids.map(CopiesInput.reopen),
                                                    ports: [.leaves, toCopies])
                composition.linkCopies(role: "ms", heldBy: 0, outputsHandler: "memberSaid",
                                       held: { (holder: ReopeningHolder<Shape>) in holder.ms },
                                       outbox: { id, said in Self.copyOutput(id, said, to: 0) }, formalID: \.tlaValue)
                return composition
            case "WO_LC":
                var composition = LinkedComposition(OwnedCopiesWrapper<Shape>(), inputs: ids.map(CopiesInput.add),
                                                    ports: [.leaves, toCopies])
                composition.linkCopies(role: "ms", heldBy: 0, within: ["p"], outputsHandler: "memberSaid",
                                       held: { (holder: OwnedCopiesWrapper<Shape>) in holder.p.ms },
                                       outbox: { id, said in Self.copyOutput(id, said, to: 0) }, formalID: \.tlaValue)
                return composition
            case "WL_LC":
                var composition = LinkedComposition(CopiesWrapper(), inputs: ids.map(CopiesWrapper.Input.add), ports: [
                    .to(.inbox(of: 1)) { LinkedMessage(to: 1, $0) }
                ])
                composition.link(CopiesHolder<Shape>(), role: "p", heldBy: 0, outputsHandler: "parentSaid", ports: [
                    .to(.outbox(of: 1)) { said in
                        guard case .output(let heard) = said else { notOnThisPort() }
                        return LinkedMessage(to: 0, CopiesWrapper.Input.p(heard))
                    },
                    toCopies,
                ])
                composition.linkCopies(role: "ms", heldBy: 1, outputsHandler: "memberSaid",
                                       held: { (holder: CopiesHolder<Shape>) in holder.ms },
                                       outbox: { id, said in Self.copyOutput(id, said, to: 1) }, formalID: \.tlaValue)
                return composition
            default: preconditionFailure("No wiring for \(name).")
            }
        }
        return composed(shape)
    }

    /// A copy's output, to its holder `holder`'s `memberSaid(_:from:)`.
    static func copyOutput(_ id: CopyID, _ said: MemberSaid, to holder: Int) -> LinkedMessage {
        guard case .output(let done) = said else { notOnThisPort() }
        return LinkedMessage(to: holder, CopiesInput.ms(id, done))
    }
}
