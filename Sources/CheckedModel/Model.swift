/// A model the gate has accepted: every name resolved, every expression typed, every node with
/// a span, and nothing in it that the export cannot write.
///
/// A `Model` can only be made by `init(...)` below, which checks that the parts agree with each
/// other. Code that holds a `Model` does no checking of its own.
public struct Model: Hashable, Sendable {
    public let name: Name
    public let span: SourceSpan
    public let constants: [Constant]
    public let settings: [Setting]
    public let fields: [Field]
    /// The ids of copies of a member, one pool for each member model: `MemberID<Light>` values are `Light1`, `Light2`,
    /// and so on.
    public let pools: [Pool]

    /// The ids a check takes `MemberID<model>` over. `size` is what one export was told, as `#check` is told
    /// `copies: [\.lights: 3]`; `nil` leaves it to whoever runs the check.
    public struct Pool: Hashable, Sendable {
        public let model: String, size: Int?
        public init(model: String, size: Int?) { self.model = model; self.size = size }
        /// The ids, as model values: `Light1`, `Light2`.
        public var ids: [String] { size.map { count in (0..<count).map { "\(model)\($0 + 1)" } } ?? [] }
    }

    /// A value the model is made with (`let size: Int`, set by `init`). `value` is what one
    /// export was told to use for it, if anything; it reads no state and no other setting.
    public struct Setting: Hashable, Sendable {
        public let name: Name, type: ModelType, value: Expr?, span: SourceSpan
        public init(name: Name, type: ModelType, value: Expr?, span: SourceSpan) {
            self.name = name; self.type = type; self.value = value; self.span = span
        }
    }
    /// Every `let` and every bound variable in the model. A `LocalID` is a position here.
    public let locals: [Local]
    public let helpers: [Helper]
    public let actions: [Action]
    public let claims: [Claim]
    public let temporals: [Temporal]
    /// The step that takes the message at the front of each queue, without the room check. A message waits for
    /// good when its step is not possible: the built-in claim `NoUnacceptedMessage` says each nonempty queue's step is.
    public let takes: [Take]

    /// The step that takes the front message of a queue, as its receiver runs it. The queue is
    /// `field`, or a property inside it along `path`, for a queue of a member that is a record.
    public struct Take: Hashable, Sendable {
        public let name: Name, field: FieldID, path: [Int], body: [Stmt], span: SourceSpan
        /// A copy's take receives the same id as the delivery whose enabledness it checks.
        public let address: Parameter?
        public init(name: Name, field: FieldID, path: [Int], address: Parameter? = nil, body: [Stmt], span: SourceSpan) {
            self.address = address
            self.name = name; self.field = field; self.path = path; self.body = body; self.span = span
        }
    }

    /// A claim about each complete run. A parameter makes it one claim for every value.
    public struct Temporal: Hashable, Sendable {
        public enum Shape: Hashable, Sendable {
            case always(Expr), eventually(Expr), alwaysEventually(Expr), eventuallyAlways(Expr)
            case leadsTo(Expr, Expr)

            public var conditions: [Expr] {
                switch self {
                case .always(let one), .eventually(let one), .alwaysEventually(let one), .eventuallyAlways(let one): [one]
                case .leadsTo(let from, let to): [from, to]
                }
            }
        }
        public let name: Name, parameters: [Parameter], shape: Shape, span: SourceSpan
        public init(name: Name, parameters: [Parameter], shape: Shape, span: SourceSpan) {
            self.name = name; self.parameters = parameters; self.shape = shape; self.span = span
        }
    }

    /// A value computed from the state and its parameters. It changes nothing. Inside its
    /// `value`, a `ParameterID` is a position in `parameters`. No helper calls itself, directly
    /// or through another.
    public struct Helper: Hashable, Sendable {
        public struct Parameter: Hashable, Sendable {
            public let name: Name, type: ModelType
            public init(name: Name, type: ModelType) { self.name = name; self.type = type }
        }
        public let name: Name, parameters: [Parameter], value: Expr, span: SourceSpan
        public init(name: Name, parameters: [Parameter], value: Expr, span: SourceSpan) {
            self.name = name; self.parameters = parameters; self.value = value; self.span = span
        }
    }

    public struct Constant: Hashable, Sendable {
        public let name: Name, value: Expr, span: SourceSpan
        public var type: ModelType { value.type }
        public init(name: Name, value: Expr, span: SourceSpan) { self.name = name; self.value = value; self.span = span }
    }

    public struct Field: Hashable, Sendable {
        public let name: Name, type: ModelType, start: Start, span: SourceSpan
        public init(name: Name, type: ModelType, start: Start, span: SourceSpan) {
            self.name = name; self.type = type; self.start = start; self.span = span
        }
    }

    /// How a field begins: one value, or any member of a collection (`#anyOf`).
    public enum Start: Hashable, Sendable {
        case value(Expr)
        case anyOf(Expr)
    }

    public struct Local: Hashable, Sendable {
        public let name: Name, type: ModelType, span: SourceSpan
        public init(name: Name, type: ModelType, span: SourceSpan) { self.name = name; self.type = type; self.span = span }
    }

    /// An `@In` parameter. Whoever calls the action picks the value; the checker tries each one.
    public struct Parameter: Hashable, Sendable {
        public let name: Name, type: ModelType, domain: Domain, span: SourceSpan
        public init(name: Name, type: ModelType, domain: Domain, span: SourceSpan) {
            self.name = name; self.type = type; self.domain = domain; self.span = span
        }
    }

    public enum Domain: Hashable, Sendable {
        /// Every value of the type, for a type with finitely many (`Bool`).
        case wholeType
        /// The members of a collection.
        case members(Expr)
    }

    public enum Fairness: String, Hashable, Sendable { case none, weak, strong, weakEach, strongEach }

    public struct Action: Hashable, Sendable {
        public let name: Name, parameters: [Parameter], fairness: Fairness, body: [Stmt], span: SourceSpan
        public init(name: Name, parameters: [Parameter], fairness: Fairness, body: [Stmt], span: SourceSpan) {
            self.name = name; self.parameters = parameters; self.fairness = fairness; self.body = body; self.span = span
        }
    }

    public struct Claim: Hashable, Sendable {
        /// An invariant holds in every state. A constraint tells the checker which states to
        /// go on from; it says nothing about the app.
        public enum Role: String, Hashable, Sendable { case invariant, constraint, assumption }
        public let name: Name, role: Role, condition: Expr, span: SourceSpan
        public init(name: Name, role: Role, condition: Expr, span: SourceSpan) {
            self.name = name; self.role = role; self.condition = condition; self.span = span
        }
    }

    package init(
        name: Name, span: SourceSpan, constants: [Constant], fields: [Field], locals: [Local], helpers: [Helper] = [],
        actions: [Action], claims: [Claim], temporals: [Temporal] = [], settings: [Setting] = [], takes: [Take] = [],
        pools: [Pool] = []
    ) throws(Expr.Malformed) {
        self.takes = takes
        self.pools = pools
        self.settings = settings
        self.temporals = temporals
        self.helpers = helpers
        self.name = name
        self.span = span
        self.constants = constants
        self.fields = fields
        self.locals = locals
        self.actions = actions
        self.claims = claims
        try checkAgreement()
    }
}
