/// A model the gate has accepted: every name resolved, every expression typed, every node with
/// a span, and nothing in it that the export cannot write.
///
/// A `Model` can only be made by `init(...)` below, which checks that the parts agree with each
/// other. Code that holds a `Model` does no checking of its own.
public struct Model: Hashable, Sendable, Codable {
    public let name: Name
    public let span: SourceSpan
    public let constants: [Constant]
    public let keyParameters: [String]
    public private(set) var settings: [Setting]

    /// Bind one run's typed values without reading the source again. Preserve
    /// every other declaration and check the values against their declared types.
    package func bindingSettings(_ value: (Setting) throws -> Expr) throws -> Self {
        var result = self
        result.settings = try settings.map {
            Setting(name: $0.name, type: $0.type, value: try value($0), span: $0.span, domain: $0.domain)
        }
        try result.checkAgreement()
        return result
    }
    public let fields: [Field]
    /// Membership in Int or Seq(S) is meaningful even when Init cannot be enumerated.
    public var hasUnboundedInitialDomain: Bool {
        fields.contains { field in
            guard case .anyOf(let choices) = field.start, case .apply(let operation, _) = choices.kind else { return false }
            return operation == .sequences || operation == .integerDomain
        }
    }

    /// The ids of copies of a member, one pool for each member model: `MemberID<Light>` values are `Light1`, `Light2`,
    /// and so on.
    public let pools: [Pool]

    /// The ids a check takes `MemberID<model>` over. `size` is what one export was told, as `#check` is told
    /// `copies: [\.lights: 3]`; `nil` leaves it to whoever runs the check.
    public struct Pool: Hashable, Sendable, Codable {
        public let model: String, size: Int?
        public init(model: String, size: Int?) { self.model = model; self.size = size }
        /// The ids, as model values: `Light1`, `Light2`.
        public var ids: [String] { size.map { count in (0..<count).map { "\(model)\($0 + 1)" } } ?? [] }
    }

    /// A value the model is made with (`let size: Int`, set by `init`). `value` is what one
    /// export was told to use for it, if anything; it reads no state and no other setting.
    public struct Setting: Hashable, Sendable, Codable {
        public let name: Name, type: ModelType, value: Expr?, span: SourceSpan
        public let domain: Expr?
        public init(name: Name, type: ModelType, value: Expr?, span: SourceSpan, domain: Expr? = nil) {
            self.domain = domain
            self.name = name; self.type = type; self.value = value; self.span = span
        }
    }
    /// Every `let` and every bound variable in the model. A `LocalID` is a position here.
    public let locals: [Local]
    public let helpers: [Helper]
    public let actions: [Action]
    /// Local enabledness relations only. They are never scheduled by the holder.
    package let memberOffers: [Action]
    public let nextFairness: Fairness
    public let fairnessGroups: [FairnessGroup]

    /// A named promise, or a separately selectable specification that omits some promises.
    public struct FairnessGroup: Hashable, Sendable, Codable {
        public let name: Name, strong: Bool, actions: [Int], span: SourceSpan

        public enum Target: Hashable, Sendable, Codable {
            case families
            case each(Parameter)
            case projected(parameter: Parameter?, on: Expr?, preserving: Expr?)
            case excluding
        }
        public let target: Target

        package init(name: Name, strong: Bool, actions: [Int], span: SourceSpan, target: Target = .families) {
            self.target = target
            self.name = name
            self.strong = strong
            self.actions = actions
            self.span = span
        }
    }

    public let claims: [Claim]
    public let temporals: [Temporal]
    /// The step that takes the message at the front of each queue, without the room check. A message waits for
    /// good when its step is not possible: the built-in claim `NoUnacceptedMessage` says each nonempty queue's step is.
    public let takes: [Take]

    /// The step that takes the front message of a queue, as its receiver runs it. The queue is
    /// `field`, or a property inside it along `path`, for a queue of a member that is a record.
    public struct Take: Hashable, Sendable, Codable {
        public let name: Name, field: FieldID, path: [Int], body: [Stmt], span: SourceSpan
        /// A copy's take receives the same id as the delivery whose enabledness it checks.
        public let address: Parameter?
        public init(
            name: Name, field: FieldID, path: [Int], address: Parameter? = nil, body: [Stmt], span: SourceSpan
        ) {
            self.address = address
            self.name = name; self.field = field; self.path = path; self.body = body; self.span = span
        }
    }

    /// A claim about each complete run. A parameter makes it one claim for every value.
    public struct Temporal: Hashable, Sendable, Codable {
        public enum Shape: Hashable, Sendable, Codable {
            case always(Expr), eventually(Expr), alwaysEventually(Expr), eventuallyAlways(Expr)
            case leadsTo(Expr, Expr)
            case all([Shape])
            /// If the first holds in some state, the second holds in some state: `(<>first) => <>second`. A claim per
            /// id over ids read from state: the id is present, then the id is present and its Bool is true.
            case eventuallyIfEver(Expr, Expr)
            /// The initial state chooses one temporal obligation for the entire run.
            indirect case conditional(Expr, then: Shape, else: Shape)
            /// Test the two selected values only on steps where the value changes.
            case alwaysStep(on: Expr, before: LocalID, after: LocalID, predicate: Expr)

            /// The Boolean predicates, in the order the authored property evaluates them.
            public var conditions: [Expr] { expressions(includingSelections: false) }

            /// Includes the selected value of a move, which need not be Boolean.
            package var observations: [Expr] { expressions(includingSelections: true) }

            private func expressions(includingSelections: Bool) -> [Expr] {
                switch self {
                case .always(let one), .eventually(let one), .alwaysEventually(let one), .eventuallyAlways(let one): [one]
                case .leadsTo(let from, let to), .eventuallyIfEver(let from, let to): [from, to]
                case .all(let claims): claims.flatMap { $0.expressions(includingSelections: includingSelections) }
                case .conditional(let test, let yes, let no):
                    [test] + yes.expressions(includingSelections: includingSelections) + no.expressions(includingSelections: includingSelections)
                case .alwaysStep(let selected, _, _, let predicate): includingSelections ? [selected, predicate] : [predicate]
                }
            }
        }
        public let name: Name, parameters: [Parameter], shape: Shape, span: SourceSpan
        public init(name: Name, parameters: [Parameter], shape: Shape, span: SourceSpan) {
            self.name = name; self.parameters = parameters; self.shape = shape; self.span = span
        }
    }

    /// A value computed from the state and its parameters. It changes nothing. Inside its
    /// `value`, a `ParameterID` is a position in `parameters`. Self-calls need a finite path,
    /// checked by `recursion(at:)`.
    public struct Helper: Hashable, Sendable, Codable {
        public struct Parameter: Hashable, Sendable, Codable {
            public let name: Name, type: ModelType
            public init(name: Name, type: ModelType) { self.name = name; self.type = type }
        }
        public let name: Name, parameters: [Parameter], value: Expr, span: SourceSpan
        /// A named projection available for an explicitly selected check.
        public let isStateView: Bool
        public init(name: Name, parameters: [Parameter], value: Expr, span: SourceSpan, isStateView: Bool = false) {
            self.isStateView = isStateView
            self.name = name; self.parameters = parameters; self.value = value; self.span = span
        }
    }

    public struct Constant: Hashable, Sendable, Codable {
        public let name: Name, value: Expr, span: SourceSpan
        public var type: ModelType { value.type }
        public init(name: Name, value: Expr, span: SourceSpan) { self.name = name; self.value = value; self.span = span }
    }

    public struct Field: Hashable, Sendable, Codable {
        /// Kept through composition, where a child field becomes a record component.
        package enum Storage: Hashable, Sendable, Codable {
            case state, position, carried, effects, queue, linked
            case owned([Storage])
        }
        package private(set) var storage = Storage.state
        /// Whether this field is the door of the `@Linked` member `role`, which Swift spells `$role`.
        package func isDoor(of role: String) -> Bool { storage == .linked && name.swift == "$" + role }
        package init(name: Name, type: ModelType, start: Start, span: SourceSpan, preferred: Expr? = nil, storage: Storage) {
            self.init(name: name, type: type, start: start, span: span, preferred: preferred)
            self.storage = storage
        }
        public let name: Name, type: ModelType, start: Start, span: SourceSpan
        /// The application may prefer one of the checked starts. This never narrows Init.
        public let preferred: Expr?
        public init(name: Name, type: ModelType, start: Start, span: SourceSpan, preferred: Expr? = nil) {
            self.preferred = preferred
            self.name = name; self.type = type; self.start = start; self.span = span
        }
    }

    /// How a field begins: one value, or any member of a collection (`#anyOf`).
    public enum Start: Hashable, Sendable, Codable {
        case value(Expr)
        case anyOf(Expr)
    }

    public struct Local: Hashable, Sendable, Codable {
        public let name: Name, type: ModelType, span: SourceSpan
        public init(name: Name, type: ModelType, span: SourceSpan) { self.name = name; self.type = type; self.span = span }
    }

    /// An `@In` parameter. Whoever calls the action picks the value; the checker tries each one.
    public struct Parameter: Hashable, Sendable, Codable {
        public let name: Name, type: ModelType, domain: Domain, span: SourceSpan
        public init(name: Name, type: ModelType, domain: Domain, span: SourceSpan) {
            self.name = name; self.type = type; self.domain = domain; self.span = span
        }
    }

    /// An action takes a value only its holder sends (`Domain.sentByHolder`), so the model has no check or module of
    /// its own: it is checked and written out inside the model that holds it.
    public var checkedOnlyInHolder: Bool {
        actions.contains { $0.parameters.contains { $0.domain == .sentByHolder } }
    }

    public enum Domain: Hashable, Sendable, Codable {
        /// Every value of the type, for a type with finitely many (`Bool`).
        case wholeType
        /// The members of a collection.
        case members(Expr)
        /// No `@In`: only the model's holder calls the action, and inside the holder the parameter takes the values the
        /// holder sends. The model alone has no inputs to try here, so it is checked only inside a holder.
        case sentByHolder
    }

    /// `weakEach` and `strongEach` make one promise for each value of the parameters, as a
    /// process family does for each of its members: `\A p \in D : WF_vars(A(p))`.
    public enum Fairness: String, Hashable, Sendable, Codable { case none, weak, strong, weakEach, strongEach }

    public struct Action: Hashable, Sendable, Codable {
        public let name: Name, parameters: [Parameter], fairness: Fairness, body: [Stmt], span: SourceSpan
        /// This checked process action consumes a service reply, including a silent one.
        package private(set) var isServiceReply = false
        package init(name: Name, parameters: [Parameter], fairness: Fairness, body: [Stmt], span: SourceSpan,
                     fairnessProjection: Expr? = nil, result: Expr? = nil, isServiceReply: Bool) {
            self.init(name: name, parameters: parameters, fairness: fairness, body: body, span: span,
                fairnessProjection: fairnessProjection, result: result)
            self.isServiceReply = isServiceReply
        }
        public let fairnessProjection: Expr?
        /// A synchronous action returns this expression after the accepted body, in its local scope.
        public let result: Expr?
        public init(name: Name, parameters: [Parameter], fairness: Fairness, body: [Stmt], span: SourceSpan,
                    fairnessProjection: Expr? = nil, result: Expr? = nil) {
            self.result = result
            self.fairnessProjection = fairnessProjection
            self.name = name; self.parameters = parameters; self.fairness = fairness; self.body = body; self.span = span
        }
    }

    public struct Claim: Hashable, Sendable, Codable {
        package enum Origin: Hashable, Sendable, Codable {
            case authored, scheduler
            indirect case member(field: FieldID, owner: Name, claim: Int, origin: Origin)
        }
        package private(set) var origin = Origin.authored
        package init(name: Name, role: Role, condition: Expr, span: SourceSpan, origin: Origin) {
            self.init(name: name, role: role, condition: condition, span: span)
            self.origin = origin
        }
        /// An invariant holds in every state. A constraint tells the checker which states to
        /// go on from; it says nothing about the app.
        /// `step` is an `@Invariant` that reads `previous`: a claim about every move. Like an `actionConstraint`, its
        /// condition reads the state before the move as fields and the state after it as parameters.
        public enum Role: String, Hashable, Sendable, Codable {
            case invariant, constraint, assumption, actionConstraint, reachable, step

            /// Whether the condition reads the state after a move as its parameters.
            /// A move invariant is called on the arrival. Its arguments may read either endpoint.
            /// An action constraint is called on the source with the arrival as its argument.
            package var postStateReceiver: Bool { self == .step }
            public var readsMove: Bool { self == .actionConstraint || self == .step }
        }
        public let name: Name, role: Role, condition: Expr, span: SourceSpan
        public init(name: Name, role: Role, condition: Expr, span: SourceSpan) {
            self.name = name; self.role = role; self.condition = condition; self.span = span
        }
    }

    /// `@Refinement` claims: every run of this model, seen through a mapping, is a run of
    /// `target`.
    public let refinements: [Refinement]

    /// Candidate permutations. A run must explicitly select a symmetry.
    public let symmetries: [Symmetry]
    public struct Symmetry: Hashable, Sendable, Codable {
        public let name: Name, domains: [Expr], span: SourceSpan
        package init(name: Name, domains: [Expr], span: SourceSpan) {
            self.name = name
            self.domains = domains
            self.span = span
        }
    }

    public struct Refinement: Hashable, Sendable, Codable {
        /// The model refined, as it was read on its own.
        public let name: Name, target: Model
        /// What this model's state gives for each of `target`'s settings and fields, in order.
        public enum Behavior: String, Hashable, Sendable, Codable { case specification, initialAndNext }
        public let behavior: Behavior
        public let settings: [Expr], fields: [Expr]
        /// The author maps the target's process position with `position:`, so the target takes the positions as given
        /// instead of carrying this model's own.
        public let mapsPosition: Bool
        public let span: SourceSpan
        public init(
            name: Name, target: Model, settings: [Expr], fields: [Expr], behavior: Behavior = .specification,
            mapsPosition: Bool = false, span: SourceSpan
        ) {
            self.behavior = behavior
            self.mapsPosition = mapsPosition
            self.name = name; self.target = target; self.settings = settings; self.fields = fields; self.span = span
        }
    }

    /// The model's `@Process`. Its steps are ordinary actions, each possible only where the
    /// process waits for it; `position` is the field that says where that is.
    public let processes: [Process]

    public struct Process: Hashable, Sendable, Codable {
        /// The formal name of the position where the process has returned. No step or action takes it.
        package static let finished = "Done"

        package static func finishedNameTaken(by role: String) -> String {
            "`\(finished)` is the position of a finished process. Give this \(role) another formal name with `@TLAName(\"…\")`."
        }

        /// One copy for each value of `family`, or a single process.
        public let name: Name, family: Parameter?, position: FieldID
        /// Record fields from a held member down to its position. Empty for this model's own process.
        public let path: [Int]
        /// An optional dictionary address precedes the process's own family parameter.
        public let copy: Parameter?
        /// Linked processes run independently and do not hold back the parent's inputs.
        public let linked: Bool
        /// The case of the position that each step waits at, in reading order, and the case
        /// that means the process has returned.
        public let positions: ModelType.Enumeration
        /// The actions that are its steps, in reading order: step `i` waits at case `i`.
        public let steps: [Int]
        package var plan: Plan?
        /// True when every copy has returned. It reads only `position`.
        public let finished: Expr
        public let span: SourceSpan
        public init(
            name: Name, family: Parameter?, position: FieldID, path: [Int] = [],
            copy: Parameter? = nil, linked: Bool = false, positions: ModelType.Enumeration,
            steps: [Int], finished: Expr, span: SourceSpan
        ) {
            self.name = name; self.family = family; self.position = position; self.path = path; self.positions = positions; self.steps = steps
            self.copy = copy
            self.linked = linked
            self.finished = finished; self.span = span
        }
    }

    package init(
        name: Name, span: SourceSpan, constants: [Constant], fields: [Field], locals: [Local], helpers: [Helper] = [],
        actions: [Action], claims: [Claim], temporals: [Temporal] = [], settings: [Setting] = [], takes: [Take] = [],
        processes: [Process] = [], refinements: [Refinement] = [], symmetries: [Symmetry] = [],
        nextFairness: Fairness = .none, fairnessGroups: [FairnessGroup] = [], pools: [Pool] = [], keyParameters: [String] = [],
        memberOffers: [Action] = []
    ) throws(Expr.Malformed) {
        self.nextFairness = nextFairness
        self.fairnessGroups = fairnessGroups
        self.processes = processes
        self.symmetries = symmetries
        self.refinements = refinements
        self.takes = takes
        self.pools = pools
        self.keyParameters = keyParameters
        self.settings = settings
        self.temporals = temporals
        self.helpers = helpers
        self.name = name
        self.span = span
        self.constants = constants
        self.fields = fields
        self.locals = locals
        self.actions = actions
        self.memberOffers = memberOffers
        self.claims = claims
        try checkAgreement()
    }
}

extension Model {
    /// Importing a compiled model goes through the same structural checks as
    /// building one. Synthesis alone would bypass the checked initializer.
    public init(from decoder: any Decoder) throws {
        let data = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            name: data.decode(Name.self, forKey: .name), span: data.decode(SourceSpan.self, forKey: .span),
            constants: data.decode([Constant].self, forKey: .constants), fields: data.decode([Field].self, forKey: .fields),
            locals: data.decode([Local].self, forKey: .locals), helpers: data.decode([Helper].self, forKey: .helpers),
            actions: data.decode([Action].self, forKey: .actions), claims: data.decode([Claim].self, forKey: .claims),
            temporals: data.decode([Temporal].self, forKey: .temporals), settings: data.decode([Setting].self, forKey: .settings),
            takes: data.decode([Take].self, forKey: .takes), processes: data.decode([Process].self, forKey: .processes),
            refinements: data.decode([Refinement].self, forKey: .refinements), symmetries: data.decode([Symmetry].self, forKey: .symmetries),
            nextFairness: data.decode(Fairness.self, forKey: .nextFairness),
            fairnessGroups: data.decode([FairnessGroup].self, forKey: .fairnessGroups),
            pools: data.decode([Pool].self, forKey: .pools), keyParameters: data.decode([String].self, forKey: .keyParameters),
            memberOffers: data.decodeIfPresent([Action].self, forKey: .memberOffers) ?? [])
    }
}
