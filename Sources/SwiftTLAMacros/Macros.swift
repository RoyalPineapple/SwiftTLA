@_exported import SwiftTLADeclarations
@_exported import SwiftTLAStandardLibraries
import SwiftTLA

/// Generates a typed Swift state machine from a struct's source model.
///
/// The generated surface includes `State`, `Action`, direct
/// execution, and a typed actor that owns the generated machine.
/// Supply `named:` to use a different formal module name while keeping the Swift type name.
/// A struct with independent actions can declare its `@TLAEffects` family with `effects:`.
@attached(member, names: arbitrary)
@attached(memberAttribute)
@attached(extension, conformances: ModelDefinition, StateMachine, ConfiguredGeneratedModel)
public macro TLAModel(refinementTarget: Bool = false, named: StaticString? = nil, effects: Any.Type? = nil) =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "ModelMacro")

/// Sets the published TLA identifier of a state field, action case or struct model helper.
@attached(peer)
public macro TLAName(_ name: StaticString) = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// Keeps a stored variable of a struct model in its execution snapshot and formal model only.
/// A refinement target may accept checked formal string labels for an enum-valued dictionary.
@attached(peer)
public macro Control(refinementLabels: Bool = false) = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// Names the record field that holds the case of an enum whose cases carry payloads: `@TLATag("type")` makes
/// its values `[type |-> "phase1a", ...]`. Without it the field is `tag`. `@TLAName` on a case sets its tag.
@attached(peer)
public macro TLATag(_ field: StaticString) = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// Marks a mutating method of a `@TLAModel` struct as the action with this TLA+ name. Each parameter ranges over a
/// domain: a Bool over both values, a finite enum over its cases, and any other over the values written on it:
/// `@Action("Phase2a") mutating func propose(@In(1...1) ballot: Int, manager: Manager)`.
@attached(peer)
public macro Action(_ name: StaticString) = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")
/// An action the behaviours must be fair to: `@Action("Receive", fairness: .weak)`.
@attached(peer)
public macro Action(_ name: StaticString, fairness: ActionFairness) =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")
/// Fair only to steps that change `value`: `@Action("Get", fairness: .weak, on: \Self.op)`, TLA+ `WF_op(Get)`.
@attached(peer)
public macro Action(_ name: StaticString, fairness: ActionFairness, on value: AnyKeyPath) =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// A fairness obligation that is not one action or one process: the whole next step, a group of actions taken
/// together, or a selectable profile, optionally quantified over one method parameter.
/// `@Fairness var progress: FairnessRule<Action> { .weak(.next) }`
@attached(peer)
public macro Fairness() = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// Marks a Boolean property of a `@TLAModel` struct as the invariant with this TLA+ name.
@attached(peer)
public macro Invariant(_ name: StaticString) = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// Uses this computed @Invariant to select initial states. The invariant remains available for checking.
@attached(peer)
public macro Initial() = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// A named condition on the completed validation summary. Select it in `Machine.ValidationScenario.run`.
@attached(peer)
public macro Postcondition(_ name: StaticString) = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// A state predicate the checker should try to reach.
@attached(peer)
public macro Reachable(_ name: StaticString) = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// A requirement on configuration inputs and constants. A model with only assumptions
/// evaluates them without generating a state machine.
@attached(peer)
public macro Assumption() = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// Limits which states the checker explores. The action remains available to public dispatch.
@attached(peer)
public macro Constraint() = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// Filters checker transitions with a method that receives the projected value before and after the step.
/// Public action execution still uses the original transition.
@attached(peer)
public macro ActionConstraint(on value: AnyKeyPath) =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// Names a computed state projection that a check can use as its search identity.
@attached(peer)
public macro StateView(_ name: StaticString) = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// Permutes a finite set or independently permutes the two configuration sets in a pair.
@attached(peer)
public macro Symmetry(_ name: StaticString) = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// A temporal property of a struct model, named by its TLA+ operator.
/// A method checks the whole formula separately for each argument in its domain.
/// `@Temporal("Served") func served(@In(\Self.seats) seat: Int) -> TemporalProperty { .alwaysEventually(eating[seat]!) }`
/// `@Temporal("Liveness") var liveness: TemporalProperty { .leadsTo(terminated, terminationDetected) }`.
@attached(peer)
public macro Temporal(_ name: StaticString) = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// Gives an authored State or Configuration field a report label.
@attached(peer)
public macro TLAName(label: StaticString) = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// Binds a model's computed property to a linked formal module or to one typed instance of it.
@attached(peer)
public macro TLAInstance() = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// Restricts a Configuration field to an explicit formal set of allowed values.
@attached(peer)
public macro TLADomain<Domain: FormalSetValue, Expression: TypedExpression<Domain>>(_ domain: Expression) =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "ConfigurationDomainMacro")

/// Computes a domain from the formal value of an earlier Configuration field.
@attached(peer)
public macro TLADomain<Root, Input: TLAValueType, Domain: FormalSetValue, Expression: TypedExpression<Domain>>(
    from input: KeyPath<Root, Input>, _ domain: (ModelParameter<Input>) -> Expression
) = #externalMacro(module: "SwiftTLAModelPlugin", type: "ConfigurationDomainMacro")

/// A total dictionary whose keys are exactly the members of an earlier Configuration field.
@attached(peer)
public macro TLADomain<Root, Keys: FormalSetValue, Values: FormalSetValue, Expression: TypedExpression<Values>>(
    keys: KeyPath<Root, Keys>, values: Expression
) = #externalMacro(module: "SwiftTLAModelPlugin", type: "ConfigurationDomainMacro")

@attached(memberAttribute)
@attached(member, names: arbitrary)
public macro _TLAActionPayloads(
    _ names: String..., formalIdentityPayloads: [String: [Int]] = [:], implicitTerminal: String? = nil,
    deliveryActions: [String] = []
) =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "ModelMacro")

@attached(member, names: arbitrary)
@attached(extension, conformances: _AuthoredModelState)
public macro _TLAState(effectsType: String? = nil, formalIdentityFields: [String] = [], fieldProjections: [String: String]? = nil) =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "AuthoredStateMacro")

@attached(member, names: arbitrary)
@attached(extension, conformances: GeneratedModelConfiguration)
public macro _TLAConfiguration(_ owner: Any.Type, formalIdentityFields: [String] = []) =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "AuthoredConfigurationMacro")


/// Declares one family of transition effects using protocol methods or enum cases.
@attached(peer, names: suffixed(Requests))
public macro TLAEffects() = #externalMacro(module: "SwiftTLAModelPlugin", type: "EffectsMacro")

/// A computed projection into another model's State. Include its Configuration as
/// the first element of a (configuration: ..., state: ...) tuple for a configured model.
@attached(peer)
public macro Refinement(_ name: StaticString? = nil, behavior: ModelBehavior = .specification) =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// Each awaited method owns one atomic turn. Give a process family an `@In` parameter.
/// An explicit algorithm name preserves the spelling in an existing PlusCal specification.
@attached(peer)
public macro Process(_ name: StaticString? = nil, label: StaticString? = nil) = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")
/// A process family whose every member is fair: `@Process("Bakery", fairness: .weak)`.
@attached(peer)
public macro Process(_ name: StaticString? = nil, label: StaticString? = nil, fairness: ProcessFamilyFairness) =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// A turn of a fair process where a member may stop forever, like PlusCal's `ncs:-` label. The process's fairness does
/// not promise that this turn is taken.
@attached(peer)
public macro Unfair() = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// A framed procedure called at the end of a process turn. A synchronous method supplies one turn.
/// An asynchronous method awaits its labeled turns. `@TLAName` preserves a turn's formal label.
@attached(peer)
public macro Procedure(_ name: StaticString? = nil) = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")
