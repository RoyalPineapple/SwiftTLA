/// A model whose members are all `@Owned`, as `_LinkedModel` drives it: the author's struct is the model's value, and
/// each step is the system machine's step on the state that struct holds, loaded back into the struct. The macro writes
/// the conformance's members onto the author's struct and calls these.
///
/// This is the slow form of the one model protocol for holders: every step stores the struct into a machine and loads
/// it back. The macro writes the fast form, the author's methods called on the struct in place, for every step it can
/// (`SwiftBackend.inPlaceStepSource`); only the steps it cannot write yet come here.
@_documentation(visibility: internal)
public enum _OwnedHolding<Spec: SystemSpecification> {
    typealias Machine = SystemMachine<Spec>

    /// The most a step says, on the model's one link (to its holder). A member's turn says what the holder's
    /// `@Outputs(of:)` method makes of the member's outputs, and the holder's macro sees neither the member's steps nor
    /// their counts, so no bound is known yet: every step reports more than any mailbox holds. Run as the top model,
    /// whose outputs leave the system, that bound is never asked for room; held on a link, such a model would never
    /// step, so no holder links one until the gate's counts reach the macro.
    public static var sends: LinkSlots { LinkSlots([Int(Int32.max)]) }

    /// The machine at the state `model` holds: the model's start, with every member stored from the struct. A holder
    /// of owned members has the same boxes in every state, so any start gives the shape.
    static func machine(_ model: Spec.Model) throws -> Machine {
        try start(Spec._refinementConfiguration(of: model))._systemStored(model)
    }

    /// The model's first start for `configuration`, worked out once: building the starts checks the whole system's
    /// wiring, which costs far more than a step.
    private static func start(_ configuration: Spec.Configuration) throws -> Machine {
        let type = ObjectIdentifier(Spec.self)
        let cached = _ownedStarts.withLock { $0[type] } as? [(Spec.Configuration, Machine)] ?? []
        if let found = cached.first(where: { $0.0 == configuration }) { return found.1 }
        guard let start = try Machine.initialMachines(configuration: configuration).first else {
            preconditionFailure("A model with owned members has a start.")
        }
        _ownedStarts.withLock { $0[type] = cached + [(configuration, start)] }
        return start
    }

    /// Every inside step of the model, numbered as the system machine numbers them, in the order it tries them. Steps
    /// that run on a linked member's actor (`SystemStepLayout.exempt`) are not the model's own turns.
    @inlinable
    public static func turns<E: Error>(of model: Spec.Model, _ visit: (Int) throws(E) -> Void) throws(E) {
        for number in numbers { try visit(number) }
    }

    /// The model's turns. Worked out from the system's layout, so the struct keeps them (`_swiftTLATurnNumbers`).
    public static var numbers: [Int] {
        let layout = Machine.initialLayout
        return (1..<layout.count + 1).filter { !layout.exempt.contains($0) }
    }

    /// The model's turns (`numbers`), each with the member box that takes it and the member's own turn number. A
    /// holder of owned members has no wires, so every inside step is a member's turn.
    public static var turns: [_OwnedTurn] {
        let places = Machine.initialLayout.memberCounts.enumerated().flatMap { box, count in (0..<count).map { (box, $0 + 1) } }
        return numbers.map { _OwnedTurn(number: $0, box: places[$0 - 1].0, turn: places[$0 - 1].1) }
    }

    /// Takes inside step `turn` on `model`: the model after it and what left it, or nil, with `model` unchanged, when
    /// the step can't run. A step with several outcomes takes the run's pick (`ChoicePicker`).
    public static func take(_ turn: Int, on model: inout Spec.Model) -> [Spec.Output]? {
        step(&model, turn: true) { try $0._systemInsideSteps(turn).map { ($0.member, $0.requests) } }
    }

    /// Takes `input` on `model`, as a message the model is sent: it does not wait for the model's own turns.
    public static func apply(_ input: Spec.Action, on model: inout Spec.Model) -> [Spec.Output]? {
        step(&model, turn: false) { try $0._systemSteps(for: input).map { ($0.member, $0.requests) } }
    }

    private static func step(
        _ model: inout Spec.Model, turn: Bool, _ outcomes: (Machine) throws -> [(Machine, [TransitionEffectObservation])]
    ) -> [Spec.Output]? {
        guard let machine = try? machine(model), var found = try? outcomes(machine) else { return nil }
        // A turn that changes nothing and says nothing, such as a finished process's, is no step: the check sees no
        // move there either. An input that changes nothing was still taken.
        if turn { found.removeAll { $0.1.isEmpty && $0.0.snapshot == machine.snapshot } }
        guard !found.isEmpty else { return nil }
        let (after, requests) = found[_heldPick(below: found.count)]
        guard let next = try? after._systemModel(), let said = try? requests.map(Spec.output) else { return nil }
        model = next
        return said
    }
}

/// What the composer reads of a model whose members are all `@Owned` (`_LinkedComposable`): the system machine's state
/// and export at the state the struct holds. Owned members live inside their holder, so its state and its export are
/// the whole system's.
extension _OwnedHolding {
    /// The model's state, for telling states apart.
    public static func key(_ model: Spec.Model) -> AnyHashable {
        guard let machine = try? machine(model) else { preconditionFailure("A model with owned members loads its machine.") }
        return AnyHashable(machine.snapshot)
    }

    /// The model's state as the export writes it, its members' fields included.
    public static func formal(_ model: Spec.Model) -> TLAValue {
        let machine = try? machine(model)
        return _LinkedFormal.record(machine.flatMap { try? $0.formalProjection(of: $0.snapshot) })
    }

    /// A message the model takes, as a `@Linked` door names it.
    public static func formal(_ input: Spec.Action) -> TLAValue {
        _LinkedFormal.message(try? Machine._systemFormalCall(for: input))
    }

    /// The export's name of a step that takes `input` from outside.
    public static func name(_ input: Spec.Action) -> String {
        (try? Machine._systemFormalCall(for: input).name) ?? "\(input)"
    }

    /// A turn's name: the member that takes it and the member's own turn number.
    public static func name(_ turn: _OwnedTurn) -> String {
        "\(Spec.members[turn.box].role).\(turn.turn)"
    }
}

/// Each owned holder's first start for each configuration, by its system (`_OwnedHolding.start`).
private let _ownedStarts = Locked<[ObjectIdentifier: any Sendable]>([:])

/// Runs one step the struct takes in place: its answer, false when a `#when` refused it before any write, nil when the
/// step is not in place.
@_documentation(visibility: internal)
@inlinable
public func _stepInPlace(_ step: () throws -> Bool?) -> Bool? {
    do {
        return try step()
    } catch let error {
        if _isRefusal(error) { return false }
        _failInPlaceStep(error)
    }
}

/// Whether `error` is a refusal. It compares the error's type rather than casting it: a refused step is the common
/// case of a run that tries every turn, and a dynamic cast costs more than the step's own work.
@inlinable
func _isRefusal(_ error: any Error) -> Bool { type(of: error) == Refused.self }

/// A step the struct took in place threw an error that is not a refusal: an author's `throw`, or a failed `@Outputs`
/// method. `_LinkedModel`'s steps cannot throw yet, and the struct may be half written, so the run stops here.
@_documentation(visibility: internal)
public func _failInPlaceStep(_ error: any Error) -> Never {
    preconditionFailure("A step of the model failed: \(error)")
}

/// A turn of a holder's own process whose `@Step` uses a member, and which the own part's machine cannot take in place:
/// that machine holds the step with an empty body, so the slow path would take a different step. The macro lets such a
/// step through only when its turn runs in place.
@_documentation(visibility: internal)
public func _ownStepNotInPlace(_ turn: Int) -> Never {
    preconditionFailure("The process turn \(turn) uses a member and does not run in place")
}

/// One turn of a model that holds owned members (`_LinkedModel._Turn`): its number, as the system machine numbers its
/// inside steps, and the member box and member turn that take it, so the step finds its member without a lookup.
public struct _OwnedTurn: Hashable, Sendable, CustomStringConvertible {
    public let number: Int
    public let box: Int
    public let turn: Int

    init(number: Int, box: Int, turn: Int) {
        self.number = number
        self.box = box
        self.turn = turn
    }

    public var description: String { String(number) }
}
