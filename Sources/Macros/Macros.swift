@_exported import SwiftTLADeclarations
@_exported import SwiftTLAStandardLibraries
import SwiftTLA

/// Generates a typed Swift state machine from a struct's source model.
///
/// The model runs directly. Its generated surface includes `Action`
/// and a typed actor that owns the model.
/// The TLA+ module is named by the struct. `@TLAName("Name") @TLAModel struct Counter` gives it another name.
/// A model with outputs declares them on one `@Outputs` enum inside its struct.
@attached(member, names: arbitrary)
@attached(memberAttribute)
@attached(extension, conformances: CheckableModel, ModelDefinition, StateMachine, ConfiguredGeneratedModel, SystemMemberModel,
          AssumptionModel, _SaysOutputs,
          Hashable, Equatable, GeneratedModelFields, GeneratedModelMachine, PublicDispatchMachine,
          ParameterlessGeneratedModel, LiveMachine, ActorMachine, UnconfiguredActorMachine, ConfiguredActorMachine,
          _PublicActionChecking,
          ServiceMachine, UnconfiguredSystemMemberMachine, SystemMemberMachine,
          _LinkedModel, _LinkedComposable, SwiftTLA.Model, _HeldFields, _AuthoredStepAssertions, Swift.Sendable,
          names: named(init), named(_heldFields))
public macro TLAModel(refinementTarget: Bool = false) =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "ModelMacro")

/// The old spelling of a module name. It is an error that shows the new one.
@available(*, unavailable, message: "Write @TLAName(\"Name\") @TLAModel to give the module another TLA+ name.")
@attached(member, names: arbitrary)
@attached(memberAttribute)
@attached(extension, conformances: CheckableModel, ModelDefinition, StateMachine, ConfiguredGeneratedModel, SystemMemberModel,
          AssumptionModel, _SaysOutputs,
          Hashable, Equatable, GeneratedModelFields, GeneratedModelMachine, PublicDispatchMachine,
          ParameterlessGeneratedModel, LiveMachine, ActorMachine, UnconfiguredActorMachine, ConfiguredActorMachine,
          _PublicActionChecking,
          ServiceMachine, UnconfiguredSystemMemberMachine, SystemMemberMachine,
          _LinkedModel, _LinkedComposable, SwiftTLA.Model, _HeldFields, _AuthoredStepAssertions, Swift.Sendable,
          names: named(init), named(_heldFields))
public macro TLAModel(refinementTarget: Bool = false, named: StaticString?) =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "ModelMacro")

/// The old way to name a model's outputs. It is an error that says where the enum goes now.
@available(*, unavailable, message: "Move the @Outputs enum inside the @TLAModel struct and remove outputs:.")
@attached(member, names: arbitrary)
@attached(memberAttribute)
@attached(extension, conformances: CheckableModel, ModelDefinition, StateMachine, ConfiguredGeneratedModel, SystemMemberModel,
          AssumptionModel, _SaysOutputs,
          Hashable, Equatable, GeneratedModelFields, GeneratedModelMachine, PublicDispatchMachine,
          ParameterlessGeneratedModel, LiveMachine, ActorMachine, UnconfiguredActorMachine, ConfiguredActorMachine,
          _PublicActionChecking,
          ServiceMachine, UnconfiguredSystemMemberMachine, SystemMemberMachine,
          _LinkedModel, _LinkedComposable, SwiftTLA.Model, _HeldFields, _AuthoredStepAssertions, Swift.Sendable,
          names: named(init), named(_heldFields))
public macro TLAModel(refinementTarget: Bool = false, outputs: Any.Type?) =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "ModelMacro")

/// The one way to give something a TLA+ name other than its Swift name. Everything is named by its Swift name: a model
/// by its struct, a process by its function, an action or step by its method, a claim by its property, a field by its
/// name. `@TLAName("TypeOK") @Invariant var typeOK: Bool` names a claim again, `@TLAName("Clock") @TLAModel struct M`
/// names the module and `@TLAName("Bakery") @Process private static func run()` names the process.
@attached(peer)
public macro TLAName(_ name: StaticString) = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// Names the record field that holds the case of an enum whose cases carry payloads: `@TLATag("type")` makes
/// its values `[type |-> "phase1a", ...]`. Without it the field is `tag`. `@TLAName` on a case sets its tag.
@attached(peer)
public macro TLATag(_ field: StaticString) = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// Marks a mutating method of a `@TLAModel` struct as an action, named by the method. `@TLAName("Name")` gives it
/// another TLA+ name. Each parameter ranges over a domain: a Bool over both values, a finite enum over its cases, and
/// any other over the values written on it:
/// `@TLAName("Phase2a") @Action mutating func propose(@In(1...1) ballot: Int, manager: Manager)`.
@attached(peer)
public macro Action() = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// Marks a step of the model's `@Process`: a private synchronous instance method that the process function, or an
/// async procedure it awaits, awaits. Each await is one atomic turn. Only the process and its procedures may call a
/// step: `@Step private mutating func take() throws { try #when(!inbox.isEmpty); current = inbox.removeFirst() }`.
/// `@TLAName("Name")` gives the step another TLA+ label, and `@Unfair @Step` lets it wait forever.
@attached(peer)
public macro Step() = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// Adds fairness to an action or a model. A process is weakly fair by default.
///
/// - On an `@Action` method: `@Fair @Action mutating func receive()` is TLA+ `WF_vars(receive)`.
/// - On `@Process`, use `@Fair(.strong)` for strong fairness. A plain `@Fair` is an error.
/// - On the `@TLAModel` struct: `@Fair @TLAModel struct M` is `WF_vars(Next)`.
@attached(peer)
public macro Fair() = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")
/// Strong fairness: `@Fair(.strong)` is `SF_vars(...)`, or a PlusCal `fair+ process` on a family.
@attached(peer)
public macro Fair(_ strength: FairStrength) = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")
/// Fair to each choice of an action's parameters: `@Fair(.each)` is `\A p: WF_vars(A(p))`.
@attached(peer)
public macro Fair(_ scope: FairScope) = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")
/// Strongly fair to each choice of an action's parameters: `@Fair(.strong, .each)` is `\A p: SF_vars(A(p))`.
@attached(peer)
public macro Fair(_ strength: FairStrength, _ scope: FairScope) =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")
/// An action fair only to steps that change `value`: `@Fair(on: \Self.op)` is TLA+ `WF_op(Get)`.
@attached(peer)
public macro Fair(on value: AnyKeyPath) = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")
/// `@Fair(.strong, on: \Self.op)` is TLA+ `SF_op(Get)`.
@attached(peer)
public macro Fair(_ strength: FairStrength, on value: AnyKeyPath) =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")
/// `@Fair(.each, on: \Self.op)`: fair to each choice of the parameters, counting only steps that change `value`.
@attached(peer)
public macro Fair(_ scope: FairScope, on value: AnyKeyPath) =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")
/// `@Fair(.strong, .each, on: \Self.op)`: strongly fair to each choice, counting only steps that change `value`.
@attached(peer)
public macro Fair(_ strength: FairStrength, _ scope: FairScope, on value: AnyKeyPath) =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// A fairness obligation that no single declaration carries: a group of actions taken together, a selectable
/// profile, or the next step counted only by a projection, optionally quantified over one method parameter.
/// `@Fairness var serve: FairnessRule<Action> { .weak(anyOf: [.request, .reply]) }`. Fairness of one action
/// or the whole model is `@Fair` on that declaration.
@attached(peer)
public macro Fairness() = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// Marks a Boolean property of a `@TLAModel` struct as an invariant, named by the property.
@attached(peer)
public macro Invariant() = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// A state predicate the checker should try to reach, named by its property.
@attached(peer)
public macro Reachable() = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// A requirement on configuration inputs and constants. A model with only assumptions
/// evaluates them without generating a state machine.
@attached(peer)
public macro Assumption() = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// Limits which states the checker explores. The action remains available to public dispatch.
@attached(peer)
public macro Constraint() = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// Limits which steps the checker follows, named by its method: `self` is the state before the step, `next` the state
/// after it. The checker does not follow a step for which the method returns false; the machine's `send` is not limited.
/// `@ActionConstraint func allowed(next: Self) -> Bool { next.sent <= sent + 1 }`
@attached(peer)
public macro ActionConstraint() = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// Marks a computed state projection that a check can use as its search identity, named by the property.
@attached(peer)
public macro StateView() = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// Permutes a finite set or independently permutes the two configuration sets in a pair. Named by its property.
@attached(peer)
public macro Symmetry() = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// A condition every complete run must reach, named by its property: `@Eventually var finishes: Bool { position == .finished }`.
/// The checker reports a run that never makes it true, with the loop or the stop where the run gets stuck.
@attached(peer)
public macro Eventually() = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// A condition every complete run keeps coming back to, named by its property:
/// `@AlwaysEventually var isServing: Bool { queue.isEmpty || serving != nil }`. No run may end with it false forever.
@attached(peer)
public macro AlwaysEventually() = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// A condition every complete run settles into for good, named by its property:
/// `@EventuallyAlways var settled: Bool { phase == .closed }`. No run may keep leaving it.
@attached(peer)
public macro EventuallyAlways() = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// A condition that follows another every time: whenever the `from` property is true, the marked property is true then
/// or later. `@LeadsTo(from: \Self.isWaiting) var isServed: Bool { ticket != nil }`. Swift needs the key path's root
/// spelled out: `\Self.isWaiting`.
@attached(peer)
public macro LeadsTo<Root>(from source: KeyPath<Root, Bool>) = #externalMacro(module: "SwiftTLAModelPlugin",
    type: "FormalNameMacro")

/// A temporal property of a struct model, named by its property or method.
/// A method checks the whole formula separately for each argument in its domain.
/// `@TLAName("Served") @Temporal func served(@In(\Self.seats) seat: Int) -> TemporalProperty { .alwaysEventually(eating[seat]!) }`
/// `@Temporal var liveness: TemporalProperty { .leadsTo(terminated, terminationDetected) }`.
@attached(peer)
public macro Temporal() = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// Marks a stored property of a model as a member the model owns: enveloped by it. The model's own code may call its
/// actions and read its state, and its steps run inside the same run as the input that caused them. The model's
/// `@Outputs(of:)` method takes the outputs of a call into the member right after the call returns, before the
/// caller's next line. `@Owned private(set) var phone = Phone()`. Every member carries `@Owned` or `@Linked`.
@attached(accessor, names: named(init), named(get), named(set), named(_modify))
@attached(peer, names: prefixed(_))
public macro Owned() = #externalMacro(module: "SwiftTLAModelPlugin", type: "OwnedMacro")

/// Marks a stored property of a model as a member that runs on its own, reached only through its front door:
/// `@Linked var chime = Chime()`. The property's getter is locked, so the model's own code cannot call the member or
/// read it. `$chime.send(.hear)` sends it an action: it waits on the member's wire, and the member takes it later.
/// Handle replies in `@Outputs(of: \Self.$chime)`. Claims can use the replies received so far.
/// Check private state in the member itself. The checker explores every delivery order and
/// delivery is weakly fair, kept by the actor's round-robin scheduler.
///
/// The member has two queues, each holding one message: its inbox (what `$chime.send` sends) and its outbox (its
/// outputs on their way to the `@Outputs` method). A step that would overfill one is held back until there is room.
/// `@Linked(capacity: 2) var chime = Chime()` lets each hold two.
/// `@Linked(capacity: 2, outboxCapacity: 1)` gives two incoming slots and one shared output or reply slot.
@attached(accessor, names: named(init), named(get))
@attached(peer, names: prefixed(_), prefixed(`$`))
public macro Linked(capacity: Int = 1, outboxCapacity: Int? = nil) = #externalMacro(module: "SwiftTLAModelPlugin", type: "LinkedMacro")

/// `@Service var payments: any PaymentProcessor`: something outside the model that its processes call, through a protocol the model
/// declares. `let receipt = await payments.charge(total)` in a `@Process` is a service call. A check tries every answer the
/// call's return type allows; a running actor asks the app's gateway, the value it was started with (`services:`), which
/// conforms to `Model.Services`. `@Service @Fair` promises that each call is answered: the report lists that promise
/// as an assumption about the service.
@attached(accessor, names: named(get))
public macro Service() = #externalMacro(module: "SwiftTLAModelPlugin", type: "ServiceMacro")

/// Marks the method that takes every output of a member: `@Outputs(of: \Self.bell) mutating func bellSaid(_ output:
/// Bell.Output) { switch output { ... } }`. Swift checks that the switch covers every output; a case that only breaks
/// drops its outputs. The method runs on the whole model: for an `@Owned` member inside the step that makes the output,
/// for a `@Linked` member later, as a step of its own when the output arrives. A linked member is named by its door,
/// `\Self.$chime`, and its outputs wait in its outbox (`@Linked(capacity:)`). Swift needs the key path's root spelled
/// out: `\Self.bell`.
@attached(peer)
public macro Outputs<Root, Member>(of member: KeyPath<Root, Member>) = #externalMacro(module: "SwiftTLAModelPlugin",
    type: "FormalNameMacro")

/// Gives an authored State or Configuration field a report label.
@attached(peer)
public macro TLAName(label: StaticString) = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

// MARK: - The model words
//
// Each word is a macro, so it stands out from plain Swift, and each expands to one call of a SwiftTLA function, so a
// check or a machine runs it inside the author's compiled method. The macro also refuses a word in a place where it
// has no meaning, such as `#when` in a claim.

/// Enables the step only when `condition` holds: PlusCal's `when`. Write it with `try`: `try #when(seats > 0)`.
///
/// A false condition stops the step, and none of its writes lands. Use it in an `@Action`, a `@Step`, or a helper func
/// they call; not in a claim, an `init`, or the `@Process` function. An application that sends the step gets
/// `GeneratedMachineError.noMatchingSuccessor(reason: "seats > 0 does not hold")`; write `#when(seats > 0, "Sold out")`
/// to say it in your own words.
@freestanding(expression)
public macro when(_ condition: Bool) = #externalMacro(module: "SwiftTLAModelPlugin", type: "WhenMacro")

/// `#when` with the reason an application sees when the step is refused:
/// `try #when(ready[number] != .empty, "Sandwich isn’t ready")`.
///
/// `send` throws `GeneratedMachineError.noMatchingSuccessor(reason: "Sandwich isn’t ready")` when this `#when` says
/// no. The reason is optional and encouraged. It is a string literal with no interpolation, so it never reads the
/// state. It is not part of the model: a check and the TLA+ are the same with it or without it.
@freestanding(expression)
public macro when(_ condition: Bool, _ reason: StaticString) =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "WhenMacro")

/// Any one element of `elements`: `let buyer = try #oneOf(buyers)`. A check runs the step once for each element, so
/// the order of `elements` does not change its result. Use it where `#when` may stand.
@freestanding(expression)
public macro oneOf<Elements: Collection>(_ elements: Elements) -> Elements.Element =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "OneOfMacro")

/// The values a state property starts from: `private(set) var ready = #anyOf(0...1)`, or `ready = #anyOf(0...1)` in
/// the model's `init`. A check starts from each of them.
@freestanding(expression)
public macro anyOf<Elements: Collection>(_ elements: Elements) -> Elements.Element =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "AnyOfMacro")

/// A starting sequence from the finite arrays over an alphabet, TLA+ `Seq(S)`: `#anyOf(Array.all(of: alphabet))`.
/// The domain has no end, so only a supplied initial state can start from it.
@freestanding(expression)
public macro anyOf<Element: Hashable & Sendable>(_ domain: Array<Element>.UnboundedDomain) -> [Element] =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "AnyOfMacro")

/// One fixed member of `members` that passes `test`, TLA+'s `CHOOSE x \in members : test`:
/// `leader = #choose(from: nodes) { $0 > 1 }`. Equal collections give the same member in every run: the passing member
/// that comes first in the order of the formal values. Write this instead of `.first` on a `Set` or a `Dictionary`,
/// whose order can change between runs.
@freestanding(expression)
public macro choose<Members: Sequence>(from members: Members, _ test: (Members.Element) -> Bool) -> Members.Element =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "ChooseMacro") where Members.Element: TLAValueType

/// The values a configuration field may be given: `@In(0...2) let route: Int`, `@In(["a", "b"]) let name: String`, or an
/// earlier configuration field by key path, `@In(\Self.nodes) let leader: Int`. A parameter takes the same spelling
/// through the property wrapper `In`; on a stored property Swift picks this macro, which only marks the field.
@attached(peer)
public macro In<Domain: Sequence>(_ domain: Domain) =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "ConfigurationDomainMacro")

/// A configuration field whose values are the members of an earlier configuration field: `@In(\Self.nodes)`.
@attached(peer)
public macro In<Root, Domain: Sequence>(_ domain: KeyPath<Root, Domain>) =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "ConfigurationDomainMacro")

@attached(memberAttribute)
@attached(member, names: arbitrary)
public macro _TLAActionPayloads(
    _ names: String..., formalIdentityPayloads: [String: [Int]] = [:], implicitTerminal: String? = nil
) =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "ModelMacro")

@attached(member, names: arbitrary)
@attached(extension, conformances: GeneratedModelConfiguration)
public macro _TLAConfiguration(_ owner: Any.Type, formalIdentityFields: [String] = []) =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "AuthoredConfigurationMacro")

/// Declares a model's outputs on an enum nested inside its `@TLAModel` struct: each case is one output, and the model
/// makes one with `outputs.name(...)`. A model holding it takes the value as `Model.Output` (or whatever the enum is
/// named). On any other declaration, or on an enum outside a model, it is an error.
@attached(peer, names: suffixed(Requests))
public macro Outputs() = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// A computed property that returns the simpler model, giving every setting and state property
/// in declaration order. Use `.initialAndNext` to check the start and steps without fairness.
@attached(peer)
public macro Refinement(behavior: ModelBehavior = .specification) =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// Each synchronous region of an instance process and each awaited `@Step` method owns one atomic turn.
/// A static process orders its steps. Give a process family an `@In` parameter.
/// A procedure needs no mark: an async instance method that awaits steps is one. Await it after a step.
/// An enabled process runs under weak fairness. This applies to each member of a family.
/// Use `@Fair(.strong)` on the process for strong fairness or `@Unfair` on a step that can wait forever.
/// The process is named by its function; `@TLAName("Name") @Process` gives it another TLA+ name.
@attached(peer)
@attached(body)
public macro Process() = #externalMacro(module: "SwiftTLAModelPlugin", type: "ProcessMacro")

/// The model macro applies this internal witness to an async process procedure with linked calls.
@attached(body)
public macro _TLAProcessWitness() = #externalMacro(module: "SwiftTLAModelPlugin", type: "ProcessWitnessMacro")

/// The old spellings of a process name and label. Each is an error that shows the new spelling.
@available(*, unavailable, message: "Write @TLAName(\"Name\") @Process to give the process another TLA+ name.")
@attached(peer)
@attached(body)
public macro Process(_ name: StaticString?, label: StaticString? = nil) =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "ProcessMacro")
@available(*, unavailable, message: "Remove label: from @Process. The process is named by its function or by @TLAName.")
@attached(peer)
@attached(body)
public macro Process(label: StaticString?) = #externalMacro(module: "SwiftTLAModelPlugin", type: "ProcessMacro")

/// A step where a process may stop forever, like PlusCal's `ncs:-` label:
/// `@Unfair @Step private func outside(_ id: ID) {}`. The process can wait here forever.
@attached(peer)
public macro Unfair() = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

@_documentation(visibility: internal)
@attached(body)
public macro _TLAAttempt() = #externalMacro(module: "SwiftTLAModelPlugin", type: "AttemptMacro")

@_documentation(visibility: internal)
@attached(body)
public macro _TLAStartMembers(_ defaults: [String: String], selecting: [String]) =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "StartMembersMacro")

@_documentation(visibility: internal)
@attached(accessor, names: named(get), named(set), named(_modify))
public macro _TLAStateField() = #externalMacro(module: "SwiftTLAModelPlugin", type: "StateFieldMacro")
