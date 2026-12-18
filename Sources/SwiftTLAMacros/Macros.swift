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

/// Makes the thing it marks fair. With no mark there is no fairness.
///
/// - On an `@Action` method: `@Fair @Action("Receive")` is TLA+ `WF_vars(Receive)`.
/// - On the `@Process` function of a family: `@Fair @Process("Bakery")` is a PlusCal `fair process`.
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
/// `@Fairness var serve: FairnessRule<Action> { .weak(anyOf: [.request, .reply]) }`. Fairness of one action, one
/// process family or the whole model is `@Fair` on that declaration.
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

/// A step of a `@Fair` process family where a member may stop forever, like PlusCal's `ncs:-` label:
/// `@Unfair func outside(_ id: ID) {}`. The family's fairness does not promise that this step is taken.
@attached(peer)
public macro Unfair() = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// A framed procedure called at the end of a process turn. A synchronous method supplies one turn.
/// An asynchronous method awaits its labeled turns. `@TLAName` preserves a turn's formal label.
@attached(peer)
public macro Procedure(_ name: StaticString? = nil) = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")
