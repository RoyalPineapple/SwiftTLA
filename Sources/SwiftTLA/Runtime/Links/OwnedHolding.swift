/// A model whose members are all `@Owned`, as `_LinkedModel` drives it: the author's struct is the model's value, and
/// each step is the system machine's step on the state that struct holds, loaded back into the struct. The macro writes
/// the conformance's members onto the author's struct and calls these.
///
/// This is the first, slow form of the one model protocol for holders: every step stores the struct into a machine and
/// loads it back. The fast form calls the author's methods on the struct in place (`DirectRun`), and replaces this
/// body without changing what the protocol says.
@_documentation(visibility: internal)
public enum _OwnedHolding<Spec: SystemSpecification> where Spec.Configuration == EmptyModelConfiguration {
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
        guard let start = try Machine.initialMachines(configuration: EmptyModelConfiguration()).first else {
            preconditionFailure("A model with owned members has a start.")
        }
        return try start._systemStored(model)
    }

    /// Every inside step of the model, numbered as the system machine numbers them, in the order it tries them. Steps
    /// that run on a linked member's actor (`SystemStepLayout.exempt`) are not the model's own turns.
    @inlinable
    public static func turns<E: Error>(of model: Spec.Model, _ visit: (Int) throws(E) -> Void) throws(E) {
        for number in numbers { try visit(number) }
    }

    @usableFromInline static var numbers: [Int] {
        let layout = Machine.initialLayout
        return (1..<layout.count + 1).filter { !layout.exempt.contains($0) }
    }

    /// Takes inside step `turn` on `model`: the model after it and what left it, or nil, with `model` unchanged, when
    /// the step can't run. A step with several outcomes takes the run's pick (`ChoicePicker`).
    public static func take(_ turn: Int, on model: inout Spec.Model) -> [Spec.Output]? {
        step(&model) { try $0._systemInsideSteps(turn).map { ($0.member, $0.requests) } }
    }

    /// Takes `input` on `model`, as a message the model is sent: it does not wait for the model's own turns.
    public static func apply(_ input: Spec.Action, on model: inout Spec.Model) -> [Spec.Output]? {
        step(&model) { try $0._systemSteps(for: input).map { ($0.member, $0.requests) } }
    }

    private static func step(
        _ model: inout Spec.Model, _ outcomes: (Machine) throws -> [(Machine, [TransitionEffectObservation])]
    ) -> [Spec.Output]? {
        guard let machine = try? machine(model), let found = try? outcomes(machine), !found.isEmpty else { return nil }
        let (after, requests) = found[_heldPick(below: found.count)]
        guard let next = try? after._systemModel(), let said = try? requests.map(Spec.output) else { return nil }
        model = next
        return said
    }
}
