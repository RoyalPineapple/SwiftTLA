import SwiftSyntax
import SwiftTLACheckedModel

extension Gate.Result {
    /// Concrete receiver and source spelling of each fixed field, in checked
    /// order. Payload roles remain distinct even when they share a declaration.
    package struct SuppliedRole: Sendable {
        package let type: String
        let payloads: [ModelType]
        package let settings: [(name: String, type: TypeSyntax)]
        /// A payload model without a machine witness can use its authored
        /// initializer exactly when that initializer is its entire start set.
        package let hasDirectStart: Bool
        package let children: [String: SuppliedRole]

        init(_ member: Member) {
            type = member.model.name.unescapedSwift
            payloads = member.payloadTypes
            settings = member.directSettings
            hasDirectStart = member.model.processes.isEmpty && member.suppliedRoles.isEmpty
                && !member.model.claims.contains { $0.role == .assumption }
                && member.model.fields.allSatisfy { field in
                    guard case .value = field.start, case .state = field.storage else { return false }
                    return true
                }
            children = member.suppliedRoles
        }

        func bind(_ argument: LabeledExprSyntax, at path: [String], in expressions: ExprReader,
                  to settings: inout [[String]: LabeledExprSyntax]) throws(Refusal) {
            let role = path.joined(separator: ".")
            guard let call = argument.expression.as(FunctionCallExprSyntax.self),
                  call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty else {
                throw expressions.refuse(argument, "Construct the supplied member `\(role)` with its settings.")
            }
            let callee = call.calledExpression
            let access = callee.as(MemberAccessExprSyntax.self)
            let target = access?.declName.baseName.text == "init" ? access?.base : callee
            if let target {
                let generic = target.as(GenericSpecializationExprSyntax.self)
                let named = (generic?.expression ?? target).as(DeclReferenceExprSyntax.self)
                guard let named, Name.unescaped(named.baseName.text) == type, named.argumentNames == nil else {
                    throw expressions.refuse(callee, "Construct the supplied member `\(role)` as `\(type)` or use `.init`.")
                }
                if let generic {
                    let actual = generic.genericArgumentClause.arguments
                    let reader = TypeReader(expressions: expressions)
                    guard actual.count == payloads.count else {
                        throw expressions.refuse(generic, "Use the bound payload types of `\(role)`.")
                    }
                    for (argument, expected) in zip(actual, payloads) {
                        guard case .type(let written) = argument.argument, try reader.read(written) == expected else {
                            throw expressions.refuse(argument, "Use the bound payload type of `\(role)`.")
                        }
                    }
                }
            }

            let expected = Set(self.settings.map(\.name)).union(children.keys)
            var remaining = expected
            for leaf in call.arguments {
                guard let label = leaf.label?.text, remaining.remove(label) != nil else {
                    let invalid = leaf.label?.text ?? "_"
                    let labels = expected.sorted().joined(separator: ", ")
                    throw expressions.refuse(leaf, "Invalid label '\(invalid)' for '\(role)'. Supply each of [\(labels)] once.")
                }
                if let child = children[label] {
                    try child.bind(leaf, at: path + [label], in: expressions, to: &settings)
                } else {
                    settings[path + [label]] = leaf
                }
            }
            if let missing = remaining.sorted().first {
                throw expressions.refuse(call, "Supply the `\(missing)` setting of `\(role)`.")
            }
        }
    }
}

/// A model as another model holds it: read once on its own, then carried into each holder.
///
/// The member's state is one field of the holder, a record with one property per stored property
/// of the member. Its outputs, which the member's own reading collects in `$effects`, are handed
/// to the holder's `@Outputs(of:)` method instead.
struct Member {
    /// The member as the gate read it, with its `$effects` field when it has outputs.
    let model: Model
    /// Retain the checked local admission of queried actions. The bodies in
    /// model.actions are instead admitted by the enclosing operation.
    private(set) var offers: [ActionID: Model.Action] = [:]

    mutating func bindObservations(of checked: Model) {
        func bind(_ value: Expr) {
            for id in value.queriedActions { offers[ActionID(id)] = checked.actions[id] }
        }
        for helper in checked.helpers { bind(helper.value) }
        for claim in checked.claims { bind(claim.condition) }
        for temporal in checked.temporals {
            for parameter in temporal.parameters {
                if case .members(let values) = parameter.domain { bind(values) }
            }
            temporal.shape.observations.forEach(bind)
        }
    }

    /// The `$effects` field, if the member has outputs.
    let outputs: FieldID?
    /// The member's state as one value.
    let record: ModelType.Record
    /// For each field of `model`, its property in `record`; `nil` for `$effects`.
    let positions: [Int?]
    /// What can be sent to it when it is linked: one case per action, its parameters the values.
    let inputs: ModelType.Enumeration
    let stepValueIssue: String?

    /// Generated Swift action enums use the same named fields as public actions.
    /// The linked queue uses a different message envelope.
    let requests: ModelType.Enumeration

    /// One answer for each input, even when the action returns void.
    var replies: ModelType.Enumeration {
        .init(name: model.name.swift + ".Reply", cases: inputs.cases.enumerated().map { index, input in
            let fields: [ModelType.Record.Field] = model.actions[index].result.map { [.init(name: "result", type: $0.type)] } ?? []
            return .init(name: input.name, text: input.text, fields: fields, tuplePayload: !fields.isEmpty)
        })
    }

    let returningInputs: [(index: Int, type: ModelType)]
    /// How many of its actions the author wrote; the rest move the messages of its own linked
    /// members, and run as steps of whatever holds it.
    var authored: Int { inputLabels.count }
    /// Swift call labels in the order of the explicitly authored actions.
    private let inputLabels: [[String?]]
    /// Owned arguments of this model’s initializer carry a complete machine.
    var ownedRoles: Set<String> = []
    /// The model's owned state alone rebuilds it: it has no settings, and neither has any member it holds, all the way down.
    var loadsOwnedState = true
    /// Generated guards on addressed sends, including sends carried from children.
    var roomWaits: Set<SourceSpan> = []
    var enabledSites: [Gate.EnabledSite] = []
    var queriedSites: [Gate.EnabledSite] = []
    /// Public instance observations, indexed by checked helper.
    enum Query {
        case property
        case function([String?])
    }
    var queries: [Int: Query] = [:]
    var memberSettings: [Gate.MemberSettings] = []
    var settingPaths: [Int: [String]] = [:]
    /// Preserve the concrete declaration at each supplied role, even for
    /// two different receivers whose constructor labels happen to coincide.
    var suppliedRoles: [String: SuppliedRole] = [:]
    var payloadTypes: [ModelType] = []

    typealias SuppliedRole = Gate.Result.SuppliedRole
    var directSettings: [(name: String, type: TypeSyntax)] = []

    var boundSurface: [String: ModelType] = [:]
    var requirements: [String: String] = [:]
    /// Invocations whose required link is bound by an enclosing model.
    var pendingCalls: [LinkedCalls.Invocation] = []
    /// Every queue in its state, at any depth: the path through its record, the room, and for a mailbox of another
    /// model, that model as this one's code names it.
    var queues: [(path: [Int], room: Int, link: String?, inbox: [Int]?)] = []
    /// Record paths of copy dictionaries whose claims observe a pair of continuing values.
    var pairedCopies: Set<[Int]> = []
    var comparesEndpoints: Bool { model.claims.contains { $0.role.readsMove } }
    /// What its actions say and its owned members' outputs cause, for the loop check of a model holding it.
    let outputGraph: OwnedOutputGraph
    var effects: OperationEffects?
    var publicationCounts: [PublicationCount] = []
    /// Handler rows belong to the checked member, even if a partial declaration
    /// lacks the process layout needed to expose an executable turn descriptor.
    var responses: [String: ResponseRow] = [:]
    // Only an open receiver needs to regroup checked alternatives on a later alias.
    var responseBodies: [String: [Stmt]] = [:]

    func input(named operation: String) -> (action: Model.Action, labels: [String?])? {
        let name = Name.unescaped(operation)
        guard let index = inputs.cases.firstIndex(where: { $0.name == name }) else { return nil }
        return (model.actions[index], inputLabels[index])
    }

    init(_ model: Model, actions headers: [Gate.ActionHeader], outputGraph: OwnedOutputGraph) {
        self.model = model
        inputLabels = headers.map { action in action.parameters.map { $0.callLabel.map(Name.unescaped) } }
        self.outputGraph = outputGraph
        let actions = model.actions.prefix(headers.count)
        returningInputs = actions.enumerated().compactMap { index, action in action.result.map { (index, $0.type) } }
        inputs = ModelType.Enumeration(name: model.name.swift + ".Input", cases: zip(actions, headers).map { action, header in
            .init(name: action.name.unescapedSwift, text: action.name.unescapedSwift,
                fields: zip(action.parameters, header.parameters).map { .init(name: Name.unescaped($1.label), type: $0.type) })
        }, effects: true)
        let requests = ModelType.Enumeration(name: inputs.name, cases: inputs.cases)
        self.requests = requests
        stepValueIssue = zip(requests.cases, headers).lazy.compactMap { input, header in
            let fields = input.fields.map { field in
                switch field.type {
                case .bool, .int, .string: return (field.name, true)
                default: return (field.name, false)
                }
            }
            return Gate.stepValueIssue(action: input.name, result: header.result?.trimmedDescription,
                tag: requests.tagField, fields: fields)
        }.first
        outputs = model.fields.firstIndex { $0.storage == .effects }.map { FieldID($0) }
        var fields: [ModelType.Record.Field] = []
        var positions: [Int?] = []
        for field in model.fields {
            if field.storage == .effects {
                positions.append(nil)
            } else {
                positions.append(fields.count)
                // A linked member's door and queues have no Swift name a holder can write; they
                // keep the names they have in TLA+.
                let swift = !field.name.swift.contains(".") && !field.name.swift.hasPrefix("$")
                fields.append(.init(name: swift ? field.name.swift : field.name.tla ?? field.name.swift, type: field.type))
            }
        }
        self.record = ModelType.Record(name: model.name.swift, fields: fields)
        self.positions = positions
    }
}

/// An `@Owned` or `@Linked` member of the model being read: the property and the member behind it.
struct Held {
    /// `bell` for an owned member, `$chime` for a linked one: how the holder's code names it.
    let name: String
    let field: FieldID
    let member: Member
    /// Where the member's helpers start in the holder's list.
    let helperBase: Int
    var offerBase = 0
    var offers: [ActionID: MemberOfferID] = [:]
    var readingOffer = false
    /// A linked member's messages in flight: what the holder sent it, and what it said back.
    var queues: Queues?
    /// Copies of the member in a dictionary keyed by `MemberID`, rather than one member.
    var copies: Copies?
    var bindings: [String: String] = [:]
    var aliasedResponses: [String: ResponseRow]?
    /// Immutable arguments in the holder's checked scope, in the member's setting order.
    var settings: [Expr] = []

    struct Copies {
        /// The id of the copy being read: a local the holder binds, for each id the dictionary holds in a claim, and for
        /// the id an action names when it is carried.
        var key: LocalID
        /// A new copy, as `Light()` makes it.
        var fresh: Expr?
        /// The id's type.
        var type: ModelType = .bool
    }

    struct Queues {
        var inbox: FieldID?
        /// `nil` when the member has no outputs.
        var outbox: FieldID?
        /// Aliases share the physical endpoint's two declaration-time bounds.
        let widths: Gate.LinkWidths
        let delivery: LinkedDelivery
    }

    /// The member's state: one copy's, for copies.
    var type: ModelType { .record(member.record) }
    /// The holder's field: the member's record, or the dictionary of copies.
    var fieldType: ModelType { copies.map { .dictionary($0.type, type) } ?? type }

    /// Next-state parameters use the same indices and types as the holder's stored fields.
    func whole(at span: SourceSpan, next: Bool = false) -> Expr {
        next ? .parameter(ParameterID(field.index), fieldType, at: span) : .field(field, fieldType, at: span)
    }

    /// The member's state, or the copy under the key being read.
    func state(at span: SourceSpan, next: Bool = false) -> Expr {
        let whole = whole(at: span, next: next)
        guard let copies else { return whole }
        // Built from the field's own types, so it cannot be malformed.
        // swiftlint:disable:next force_try
        return try! .apply(.dictValue, [whole, .local(copies.key, copies.type, at: span)], at: span)
    }

    /// The holder's field after the member's state becomes `value`.
    func storing(_ value: Expr, at span: SourceSpan) throws(Expr.Malformed) -> Expr {
        guard let copies else { return value }
        return try .apply(.dictSetting, [.field(field, fieldType, at: span), .local(copies.key, copies.type, at: span), value], at: span)
    }

    func carried(_ value: Expr, parameters: [Model.Helper.Parameter] = [], next: Bool = false,
                 initial: [Expr?]? = nil, _ scope: inout Scope) -> Expr {
        let locals = Held.fresh(Stmt.locals(in: [.when(value, value.span)]), of: member.model, &scope)
        var translation = move(parameter: { id, span in
            guard next else { return .parameter(id, parameters[id.index].type, at: span) }
            // swiftlint:disable:next force_try
            return try! .recordField(state(at: span, next: true), member.positions[id.index]!, at: span)
        }, local: { locals[$0]! })
        if let initial {
            // Ordered starts have already bound each field this expression reads.
            translation.field = { id, _ in initial[id.index]! }
        }
        return value.moved(translation)
    }

    /// Rebase only the relations selected by this member's predicates.
    /// The member's own room checks stand. Its parent neither routes the
    /// outputs nor runs a handler just to ask whether a local step can run.
    mutating func bindOffers(into bound: inout [Model.Action], using reader: StmtReader, _ scope: inout Scope) throws(Refusal) {
        let model = member.model
        guard !member.offers.isEmpty || !model.memberOffers.isEmpty else { return }
        guard copies == nil else {
            throw Refusal(message: "An enabledness query in a copy requires a fixed receiver.", span: model.span)
        }
        offerBase = bound.count
        let selected = member.offers.keys.sorted()
        for (index, action) in selected.enumerated() {
            offers[action] = MemberOfferID(offerBase + model.memberOffers.count + index)
        }
        try appendOffers(model.memberOffers + selected.map { member.offers[$0]! }, into: &bound, using: reader, &scope)
    }

    func appendOffers(_ actions: [Model.Action], into bound: inout [Model.Action], using reader: StmtReader,
                      _ scope: inout Scope) throws(Refusal) {
        var receiver = self
        receiver.queues = nil
        receiver.readingOffer = true
        for action in actions {
            let bindings = action.parameters.map { Model.Helper.Parameter(name: $0.name, type: $0.type) }
            let parameters = action.parameters.map { parameter -> Model.Parameter in
                guard case .members(let values) = parameter.domain else { return parameter }
                return .init(name: parameter.name, type: parameter.type,
                    domain: .members(carried(values, parameters: bindings, &scope)), span: parameter.span)
            }
            let body = try scope.block { (inner: inout Scope) throws(Refusal) -> [Stmt] in
                inner.parameters = parameters.map { ($0.name.swift, $0.type) }
                let moved = try reader.carry(action, of: receiver, arguments: nil,
                    returning: action.result.map { [$0] } ?? [], &inner)
                guard let result = moved.values.first else { return moved.statements }
                let local = inner.bind("offeredResult", result.type, at: result.span)
                return moved.statements + [.local(local, result, result.span)]
            }
            bound.append(.init(name: action.name, parameters: parameters, fairness: .none, body: body, span: action.span))
        }
    }

    /// Deliveries and process turns use the same address. An absent copy has no enabled turn.
    func addressed(_ action: Model.Action) throws(Refusal) -> Model.Action {
        guard let copies else { return action }
        let at = action.span
        let id = Expr.parameter(ParameterID(0), copies.type, at: at)
        let present: Expr
        do {
            let keys = try Expr.apply(.dictKeys, [whole(at: at)], at: at)
            present = try .apply(.setContains, [keys, id], at: at)
        } catch { throw Refusal(message: error.description, span: at) }
        let label = action.parameters.contains { $0.name.swift == "copyID" } ? "memberID" : "copyID"
        let parameter = Model.Parameter(name: Name(label), type: copies.type, domain: .wholeType, span: at)
        let fairness: Model.Fairness = switch action.fairness {
        case .none: .none
        case .strong, .strongEach: .strongEach
        case .weak, .weakEach: .weakEach
        }
        return .init(name: action.name, parameters: [parameter] + action.parameters, fairness: fairness,
            body: [.when(present, at), .local(copies.key, id, at)] + action.body, span: at, isServiceReply: action.isServiceReply)
    }

    /// Queue fields have the same domain as the member dictionary.
    func queue(_ id: FieldID, type: ModelType, at span: SourceSpan) throws(Expr.Malformed) -> Expr {
        guard let copies else { return .field(id, type, at: span) }
        let all = Expr.field(id, .dictionary(copies.type, type), at: span)
        return try .apply(.dictValue, [all, .local(copies.key, copies.type, at: span)], at: span)
    }

    func writing(_ value: Expr, to id: FieldID, at span: SourceSpan) throws(Expr.Malformed) -> Stmt {
        guard let copies else { return .assign(id, value, span) }
        let all = Expr.field(id, .dictionary(copies.type, value.type), at: span)
        return .assign(id, try .apply(.dictSetting, [all, .local(copies.key, copies.type, at: span), value], at: span), span)
    }

    /// How the member's code reads in the holder. `parameter` and `local` depend on where the
    /// code is carried: an action's parameters become `let`s of the holder, a helper keeps its own.
    func move(parameter: @escaping (ParameterID, SourceSpan) -> Expr, local: @escaping (LocalID) -> LocalID) -> Move {
        let model = member.model, positions = member.positions
        let base = helperBase, held = self
        // A constant of the member is read as its value; its value names only other constants.
        func constant(_ id: ConstantID, _: SourceSpan) -> Expr { model.constants[id.index].value.moved(make()) }
        func make() -> Move {
            Move(
                field: { id, span in
                    // Built from the member's own record, so it cannot be malformed.
                    // swiftlint:disable:next force_try
                    try! Expr.recordField(held.state(at: span), positions[id.index]!, at: span)
                },
                constant: constant, setting: { id, _ in held.settings[id.index] },
                parameter: parameter, local: local, helper: { HelperID(base + $0.index) },
                enabled: { held.offers[$0]! }, memberEnabled: { MemberOfferID(held.offerBase + $0.index) })
        }
        return make()
    }
}

/// What a body of the holder can reach: its owned members and the methods that take their outputs.
struct Holding {
    /// Owned members by property name, linked ones by `$name`.
    var owned: [String: Held] = [:]
    /// Only an unbound or bound Model role uses typed dispatch. Ordinary
    /// owned children can still declare an action named step.
    var modelRoles: Set<String> = []
    /// Required roles expose their action signatures without adding a field or queue.
    var requiredLinks: [String: Member] = [:]

    func service(_ role: String) -> Member? {
        requiredLinks[role] ?? owned["$" + role]?.member
    }

    /// `@Outputs(of: \\Self.name)` methods, by the member's property name.
    var handlers: [String: Gate.OutputHandler.Bound] = [:]
    /// A process step that awaits an owned member's answer (`let path = try await paths.find(...)`), by the member's
    /// property name: what the step does with the one output the member says, in place of an `@Outputs(of:)` method.
    var answers: [String: Answer] = [:]

    struct Answer {
        let keep: (Expr) throws(Refusal) -> [Stmt]
        let call: String
        let span: SourceSpan
    }
    /// Output methods in declaration order. The dictionary above also contains
    /// inline owned handlers, which have no queue.
    var linkedHandlers: [String] = []

    struct Wire {
        let route: LinkedWire
        var role: String { route.role }
        let field: FieldID
        let capacity: Int
    }

    /// A declaration can offer result-bearing inputs without any process calling
    /// them. Only allocate queues after resolving the actual calls and bindings.
    mutating func allocateWires(
        routes: LinkedWire.Routes, hasOwnSteps: Bool, calls: Set<String>, fields: inout [Model.Field], scope: inout Scope
    ) throws(Refusal) -> [Wire] {
        let linked = owned.values.filter { $0.queues != nil }.sorted { $0.field.index < $1.field.index }
        for held in linked where held.member.outputs != nil && handlers[held.name] == nil {
            throw Refusal(message: "`\(held.name)` has outputs: take them in an `@Outputs(of: \\Self.\(held.name))` method.",
                          span: fields[held.field.index].span)
        }
        let layout = LinkedWire.Layout(members: linked.map(\.name), handlers: linkedHandlers,
            hasOwnSteps: hasOwnSteps || !handlers.isEmpty, routes: routes, calls: calls)
        var result: [Wire] = []
        for wire in layout.wires {
            guard let held = owned[wire.role], var queues = held.queues else { continue }
            let at = fields[held.field.index].span
            let id = FieldID(fields.count)
            let element: ModelType, suffix: String
            switch wire {
            case .input:
                suffix = "inbox"
                element = .enumeration(queues.delivery.inputs)
                queues.inbox = id
            case .output, .reply:
                guard let outputs = queues.delivery.outputs else {
                    throw Refusal(message: "The linked service has no output cases.", span: at)
                }
                suffix = "outbox"
                element = .enumeration(outputs)
                queues.outbox = id
            }
            let name = Name("\(held.name).\(suffix)", tla: "\(held.name.dropFirst())_\(suffix)")
            let empty: Expr
            do {
                if let copies = held.copies {
                    empty = try .dictionaryLiteral([], key: copies.type, value: .array(element), at: at)
                } else {
                    empty = try .arrayLiteral([], of: element, at: at)
                }
            } catch { throw Refusal(message: error.description, span: at) }
            fields.append(.init(name: name, type: empty.type, start: .value(empty), span: at, storage: .queue))
            scope.declare(field: name.swift, empty.type, storage: .queue)
            owned[wire.role]?.queues = queues
            result.append(Wire(route: wire, field: id, capacity: queues.inbox == id ? queues.widths.inbox : queues.widths.outbox))
        }
        return result
    }

    /// The outputs being taken, outermost first, as `member.output`. `OwnedOutputGraph` has refused every loop
    /// before any body is read, so one met again is a defect here.
    var active: [String] = []
    /// The output a method's parameter holds, by local, when the call that made it names it: a `switch` over it
    /// carries only the case that takes it, as `OwnedOutputGraph` follows only that case.
    var known: [LocalID: Int] = [:]
    /// Before producing an event we need its handler's maximum. A queued
    /// delivery already has a body with the reachable handler arms inlined.
    enum Reservation {
        case operation, symbolicHandler, delivery
    }
    var reservation = Reservation.operation

    var reservesResponse: Bool {
        reservation == .symbolicHandler || (reservation == .operation && active.isEmpty)
    }

    var coveredByResponse: Bool {
        reservation == .operation && !active.isEmpty
    }

    /// The handler bound includes its nested sends. A queued delivery reserves its own body.
    func alreadyReserved(_ value: Expr) -> Bool {
        coveredByResponse || (reservation != .delivery && value.reservation == .covered)
    }

    /// The fields that hold members: changed only through the member's own actions.
    var memberFields: Set<Int> {
        Set(owned.values.flatMap { [$0.field.index] + [$0.queues?.inbox?.index, $0.queues?.outbox?.index].compactMap { $0 } })
    }
}

/// A reply local is bound inside the selected action, after its writes and before
/// the holder resumes. Keep the arms separate until the caller has read the suffix.
struct ReplyDispatch {
    let request: Stmt
    let type: ModelType
    let arms: [(test: Expr?, body: [Stmt])]
    let span: SourceSpan

    func followed(by suffix: [Stmt]) -> [Stmt] {
        var result: [Stmt] = []
        for arm in arms.reversed() {
            if let test = arm.test {
                result = [.branch(test, then: arm.body + suffix, else: result, span)]
            } else {
                result = arm.body + suffix
            }
        }
        return [request] + result
    }
}

extension StmtReader {
    /// `try bell.press(...)`: the member's action, carried into the holder's step, then the
    /// holder's `@Outputs(of:)` method once for each output, in the order the member made them.
    func memberCall(_ call: FunctionCallExprSyntax, _ scope: inout Scope) throws(Refusal) -> [Stmt]? {
        if let copy = try copy(call, &scope) { return copy }
        guard let access = call.calledExpression.as(MemberAccessExprSyntax.self) else { return nil }
        let target = held(call, scope)
        if let door = receiver(of: call), door.hasPrefix("$"), target?.copies == nil,
           let service = holding.service(String(door.dropFirst())) {
            guard access.declName.baseName.text == "send" else {
                throw expressions.refuse(access.declName, "A linked member is reached with `\(door).send(...)`.")
            }
            return try send(call, name: door, service: service, to: target, &scope)
        }
        guard let held = target else { return nil }
        if let copies = held.copies, let queues = held.queues {
            return try changeLinkedCopies(call, held, copies, queues, &scope)
        }
        guard held.copies == nil else {
            throw expressions.refuse(call, "Call a copy's action through its id: `\(held.name)[id]?.\(Self.method(of: call))()`.")
        }
        if access.declName.baseName.text == "step", holding.modelRoles.contains(held.name) {
            return try dispatch(call, on: held, binding: nil, &scope).followed(by: [])
        }
        return try invoke(call, access, on: held, &scope).statements
    }

    /// `let id = try ledger.admit(arrival)`: an owned member's action that returns a value, carried into the holder's
    /// step, then its value, read in the holder's scope after the member's body. Nil when `value` is not such a call.
    func memberValue(_ value: ExprSyntax, binding: String, reply: inout ReplyDispatch?,
                     _ scope: inout Scope) throws(Refusal) -> (statements: [Stmt], value: Expr)? {
        var expression = value
        if let attempt = expression.as(TryExprSyntax.self), attempt.questionOrExclamationMark == nil { expression = attempt.expression }
        guard let call = expression.as(FunctionCallExprSyntax.self), let access = call.calledExpression.as(MemberAccessExprSyntax.self),
              let held = held(call, scope), held.copies == nil, held.queues == nil else { return nil }
        if access.declName.baseName.text == "step", holding.modelRoles.contains(held.name) {
            reply = try dispatch(call, on: held, binding: binding, &scope)
            return nil
        }
        guard let (action, _) = held.member.input(named: access.declName.baseName.text) else { return nil }
        guard action.result != nil else {
            throw expressions.refuse(call, "`\(access.declName.baseName.text)` returns nothing: call it as a statement.")
        }
        let made = try invoke(call, access, on: held, &scope)
        guard let result = made.value else { return nil }
        return (made.statements, result)
    }

    private func checkedRequest(_ call: FunctionCallExprSyntax, expecting expected: ModelType, named name: String,
                                _ scope: inout Scope) throws(Refusal) -> Expr {
        guard call.arguments.count == 1, let argument = call.arguments.first, argument.label == nil,
              call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty else {
            throw expressions.refuse(call, "Supply one request to step.")
        }
        let input = try expressions.read(argument.expression, &scope, expecting: expected)
        guard input.type == expected else {
            throw expressions.refuse(argument, "Expected \(name).")
        }
        return input
    }

    /// Bind one request before branching. Each arm carries exactly one child action,
    /// then freezes that arm's typed result before subsequent holder writes.
    private func dispatch(_ call: FunctionCallExprSyntax, on held: Held, binding: String?,
                          _ scope: inout Scope) throws(Refusal) -> ReplyDispatch {
        let inputs = held.member.requests, replies = held.member.replies
        guard !inputs.cases.isEmpty else {
            throw expressions.refuse(call, "The receiver has no public actions.")
        }
        let input = try checkedRequest(call, expecting: .enumeration(inputs), named: inputs.name, &scope)
        let at = expressions.span(call)
        let request = scope.block { $0.bind("request", input.type, at: at) }
        let subject = Expr.local(request, input.type, at: at)
        let answer: LocalID?
        if let binding { answer = scope.bind(binding, .enumeration(replies), at: at) } else { answer = nil }
        var arms: [(test: Expr?, body: [Stmt])] = []
        for index in inputs.cases.indices {
            let action = held.member.model.actions[index]
            var arm: [Stmt] = []
            var arguments: [LocalID] = []
            for (position, parameter) in action.parameters.enumerated() {
                let field = try expressions.malformed(call) { () throws(Expr.Malformed) in
                    try Expr.caseField(subject, index, position, at: at)
                }
                let id = scope.block { $0.bind(parameter.name.swift, parameter.type, at: at) }
                arm.append(.local(id, field, at))
                arguments.append(id)
            }
            let carried = try carry(action, of: held, arguments: arguments, returning: action.result.map { [$0] } ?? [], &scope)
            arm += carried.statements
            let reply = try expressions.malformed(call) { () throws(Expr.Malformed) in
                try Expr.enumCase(replies, index, values: carried.values, at: at)
            }
            if let answer { arm.append(.local(answer, reply, at)) }
            let matches: Expr?
            if index == inputs.cases.count - 1 {
                matches = nil
            } else {
                matches = try expressions.malformed(call) { () throws(Expr.Malformed) in
                    try Expr.isCase(subject, index, at: at)
                }
            }
            arms.append((matches, arm))
        }
        return ReplyDispatch(request: .local(request, input, at), type: .enumeration(replies), arms: arms, span: at)
    }

    /// The caller evaluates every argument in its own scope. The callee's
    /// parameter names must not shadow the next argument or a later statement.
    private func invoke(_ call: FunctionCallExprSyntax, _ access: MemberAccessExprSyntax, on held: Held,
                        _ scope: inout Scope) throws(Refusal) -> (statements: [Stmt], value: Expr?) {
        let method = access.declName.baseName.text
        guard let (action, labels) = held.member.input(named: method) else {
            throw expressions.refuse(access.declName, "`\(method)` is not an `@Action` of `\(held.member.model.name.swift)`.")
        }
        guard call.arguments.count == labels.count, call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty else {
            throw expressions.refuse(call, "Pass each parameter of `\(method)`.")
        }
        let at = expressions.span(call)
        var statements: [Stmt] = []
        var arguments: [LocalID] = []
        for (index, argument) in call.arguments.enumerated() {
            guard argument.label.map({ Name.unescaped($0.text) }) == labels[index] else {
                throw expressions.refuse(argument, "Use the declared argument label of `\(method)`.")
            }
            let parameter = action.parameters[index]
            let value = try expressions.read(argument.expression, &scope, expecting: parameter.type)
            guard value.type == parameter.type else {
                throw expressions.refuse(argument.expression, "`\(parameter.name.swift)` is \(parameter.type), not \(value.type).")
            }
            let id = scope.block { $0.bind(parameter.name.swift, parameter.type, at: value.span) }
            statements.append(.local(id, value, at))
            arguments.append(id)
        }
        // A value the action returns is read after its body, in its own scope, carried into the holder's.
        let carried = try carry(action, of: held, arguments: arguments, returning: action.result.map { [$0] } ?? [], &scope)
        return (statements + carried.statements, carried.values.first)
    }

    /// A new id starts with two empty queues. An insertion for a live id leaves both queues alone.
    private func changeLinkedCopies(_ call: FunctionCallExprSyntax, _ held: Held, _ copies: Held.Copies,
                                    _ queues: Held.Queues, _ scope: inout Scope) throws(Refusal) -> [Stmt] {
        let at = expressions.span(call)
        let insert = Self.method(of: call) == "insert"
        guard insert || Self.method(of: call) == "removeValue", call.trailingClosure == nil,
            call.arguments.count == (insert ? 2 : 1), let last = call.arguments.last, last.label?.text == "forKey"
        else { throw expressions.refuse(call, "Insert or remove a linked copy with its id, or send through `\(held.name)[id]`.") }
        if insert {
            guard let first = call.arguments.first, first.label == nil, let made = first.expression.as(FunctionCallExprSyntax.self),
                made.trailingClosure == nil, made.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text == held.member.model.name.swift
            else { throw expressions.refuse(call, "Insert a new `\(held.member.model.name.swift)()` for this id.") }
            let links = made.arguments.compactMap(Gate.LinkedBinding.init)
            guard links.count == made.arguments.count, links.count == held.bindings.count,
                  links.allSatisfy({ held.bindings[$0.label] == "$" + $0.target }) else {
                throw expressions.refuse(made, "Use the checked service bindings of this copy role.")
            }
        }
        let key = try expressions.read(last.expression, &scope, expecting: copies.type)
        guard key.type == copies.type, let fresh = copies.fresh else { throw expressions.refuse(last, "Use a \(copies.type) key.") }
        let id = scope.block { $0.bind("copyKey", key.type, at: at) }
        let address = Expr.local(id, key.type, at: at)
        var changes: [Stmt] = []
        for field in [held.field, queues.inbox, queues.outbox].compactMap({ $0 }) {
            let type = scope.fields[field.index].type
            let previous = Expr.field(field, type, at: at)
            do throws(Expr.Malformed) {
                let updated: Expr
                if insert {
                    let value: Expr
                    if case .dictionary(_, .array(let message)) = type {
                        value = try .arrayLiteral([], of: message, at: at)
                    } else { value = fresh }
                    updated = try .apply(.dictSetting, [previous, address, value], at: at)
                } else {
                    updated = try .apply(.dictRemoving, [previous, address], at: at)
                }
                changes.append(.assign(field, updated, at))
            } catch { throw expressions.refuse(call, error.description) }
        }
        if insert {
            let absent = try malformed(call) { () throws(Expr.Malformed) -> Expr in
                let lookup = try Expr.apply(.dictLookup, [.field(held.field, held.fieldType, at: at), address], at: at)
                return try .apply(.optionalIsNil, [lookup], at: at)
            }
            changes = [.branch(absent, then: changes, else: [], at)]
        } else {
            changes += try retireCalls(from: held.role, key: address, at: at, &scope)
        }
        return [.local(id, key, at)] + changes
    }

    /// `lights[id]?.toggle()`: the copy's action when the dictionary holds the id, and nothing when it does not, as
    /// in Swift.
    private func copy(_ call: FunctionCallExprSyntax, _ scope: inout Scope) throws(Refusal) -> [Stmt]? {
        guard let access = call.calledExpression.as(MemberAccessExprSyntax.self),
            let keyed = access.base?.as(OptionalChainingExprSyntax.self)?.expression.as(SubscriptCallExprSyntax.self),
            let name = keyed.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text, var held = holding.owned[name],
            let copies = held.copies,
            scope.reference(name, at: expressions.span(keyed.calledExpression))?.kind == .field(held.field)
        else { return nil }
        guard keyed.arguments.count == 1, let only = keyed.arguments.first, only.label == nil else {
            throw expressions.refuse(keyed, "Name one copy by its id: `\(name)[id]`.")
        }
        let at = expressions.span(call)
        let key = try expressions.read(only.expression, &scope, expecting: copies.type)
        guard key.type == copies.type else { throw expressions.refuse(only, "The key is \(copies.type), not \(key.type).") }
        return try scope.block { (inner: inout Scope) throws(Refusal) -> [Stmt] in
            // The id is named once, so the copy read and the copy written are the same one.
            let id = inner.block { $0.bind("copyKey", copies.type, at: key.span) }
            held.copies?.key = id
            let method = access.declName.baseName.text
            if held.queues != nil {
                guard method == "send" else { throw expressions.refuse(call, "Send an action through the addressed door.") }
                let present = try malformed(call) { () throws(Expr.Malformed) -> Expr in
                    let keys = try Expr.apply(.dictKeys, [.field(held.field, held.fieldType, at: at)], at: at)
                    return try .apply(.setContains, [keys, .local(id, copies.type, at: at)], at: at)
                }
                let sent = try send(call, name: held.name, service: held.member, to: held, &inner)
                // The send waits for room in that copy's mailbox, as a step waits for room in a single member's, so it
                // is a refusal at this line. A copy this step inserted above, in this block, starts empty.
                var wait: [Stmt] = []
                if let queues = held.queues, let inbox = queues.inbox,
                   !(key.readFields.isEmpty && Self.roomAfterInsert(call, door: name, key: only.expression, capacity: queues.widths.inbox)) {
                    let type = inner.fields[inbox.index].type
                    guard case .dictionary(_, .array(let message)) = type else {
                        throw expressions.refuse(call, "A linked copy's mailbox is a list for each id.")
                    }
                    let room = try malformed(call) { () throws(Expr.Malformed) -> Expr in
                        let box = try Expr.apply(.dictValueOrDefault,
                            [.field(inbox, type, at: at), .local(id, copies.type, at: at), .arrayLiteral([], of: message, at: at)], at: at)
                        let after = try Expr.apply(.intAdd, [try .apply(.arrayCount, [box], at: at), .int(1, at: at)], at: at)
                        let fits = try Expr.apply(.intLessOrEqual, [after, .int(queues.widths.inbox, at: at)], at: at)
                        return try .apply(.or, [try .apply(.not, [present], at: at), fits], at: at)
                    }
                    inner.roomWaits.insert(at)
                    wait = [.when(room, at)]
                }
                return [.local(id, key, at)] + wait + [.branch(present, then: sent, else: [], at)]
            }
            let body = try invoke(call, access, on: held, &inner).statements
            let present: Expr
            do throws(Expr.Malformed) {
                let whole = Expr.field(held.field, held.fieldType, at: at)
                let lookup = try Expr.apply(.dictLookup, [whole, .local(id, copies.type, at: at)], at: at)
                present = try .apply(.not, [try .apply(.optionalIsNil, [lookup], at: at)], at: at)
            } catch { throw expressions.refuse(call, error.description) }
            return [.local(id, key, at), .branch(present, then: body, else: [], at)]
        }
    }

    /// Whether this send goes to a copy that an earlier statement of the same block inserted under the same id, which a
    /// statement of the same block above the insert proved absent (`try #when(door[id] == nil)`, or
    /// `door.removeValue(forKey: id)`), with no removal since and at most `capacity` sends through the door from the
    /// proof to here: its mailbox started empty, so it has room without waiting. The id is a name the block does not
    /// change from the proof on, so it names one copy throughout; a proof inside a branch or loop runs only on some
    /// paths, so it does not count. A send under any id counts, since two ids may be equal.
    static func roomAfterInsert(_ call: FunctionCallExprSyntax, door: String, key: ExprSyntax, capacity: Int) -> Bool {
        var node = Syntax(call)
        while let parent = node.parent, !parent.is(CodeBlockItemSyntax.self) { node = parent }
        guard let item = node.parent?.as(CodeBlockItemSyntax.self), let list = item.parent?.as(CodeBlockItemListSyntax.self),
              let here = list.firstIndex(where: { $0.id == item.id }),
              let id = key.as(DeclReferenceExprSyntax.self)?.baseName.text else { return false }
        func calls(_ item: CodeBlockItemSyntax) -> [FunctionCallExprSyntax] {
            final class Calls: SyntaxVisitor {
                var found: [FunctionCallExprSyntax] = []
                override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind { found.append(node); return .visitChildren }
                override func visit(_ node: ClosureExprSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
            }
            let visitor = Calls(viewMode: .sourceAccurate)
            visitor.walk(item)
            return visitor.found
        }
        func isChange(_ call: FunctionCallExprSyntax, _ method: String) -> Bool {
            guard let access = call.calledExpression.as(MemberAccessExprSyntax.self), access.declName.baseName.text == method,
                  access.base?.trimmedDescription == door else { return false }
            return call.arguments.last?.label?.text == "forKey" && call.arguments.last?.expression.trimmedDescription == id
        }
        func isDoorSend(_ call: FunctionCallExprSyntax) -> Bool {
            guard let access = call.calledExpression.as(MemberAccessExprSyntax.self), access.declName.baseName.text == "send",
                  let keyed = (access.base?.as(OptionalChainingExprSyntax.self)?.expression ?? access.base)?
                    .as(SubscriptCallExprSyntax.self) else { return false }
            return keyed.calledExpression.trimmedDescription == door
        }
        /// Whether the statement may give the id another value: an assignment to it, or a use as `inout`.
        func rebinds(_ item: CodeBlockItemSyntax) -> Bool {
            final class Writes: SyntaxVisitor {
                let name: String
                var found = false
                init(_ name: String) {
                    self.name = name
                    super.init(viewMode: .sourceAccurate)
                }
                override func visit(_ node: InfixOperatorExprSyntax) -> SyntaxVisitorContinueKind {
                    let assigns = node.operator.is(AssignmentExprSyntax.self)
                        || node.operator.as(BinaryOperatorExprSyntax.self).map {
                            let text = $0.operator.text
                            return text.hasSuffix("=") && !["==", "!=", "<=", ">=", "==="].contains(text)
                        } == true
                    if assigns, node.leftOperand.trimmedDescription == name { found = true }
                    return .visitChildren
                }
                override func visit(_ node: InOutExprSyntax) -> SyntaxVisitorContinueKind {
                    if node.expression.trimmedDescription == name { found = true }
                    return .visitChildren
                }
            }
            let visitor = Writes(id)
            visitor.walk(item)
            return visitor.found
        }
        /// Whether the statement itself, not one nested in it, proves the id's copy absent.
        func proves(_ item: CodeBlockItemSyntax) -> Bool {
            guard var expression = item.item.as(ExprSyntax.self) else { return false }
            if let tried = expression.as(TryExprSyntax.self) { expression = tried.expression }
            if let discarded = expression.as(InfixOperatorExprSyntax.self), discarded.operator.is(AssignmentExprSyntax.self),
               discarded.leftOperand.is(DiscardAssignmentExprSyntax.self) { expression = discarded.rightOperand }
            if let test = expression.as(MacroExpansionExprSyntax.self), test.macroName.text == "when" {
                return test.arguments.first?.expression.trimmedDescription == "\(door)[\(id)] == nil"
            }
            return expression.as(FunctionCallExprSyntax.self).map { isChange($0, "removeValue") } ?? false
        }
        var sends = calls(item).filter(isDoorSend).count
        var inserted = false
        for index in list.indices[..<here].reversed() {
            let entry = list[index]
            if rebinds(entry) { return false }
            // An insert under a live id keeps that copy and its mailbox, so the copy must have been absent above it.
            if inserted, proves(entry) { return sends <= capacity }
            let found = calls(entry)
            // A statement that changes the id's copy in any other way, or can, ends the search.
            if found.contains(where: { isChange($0, "removeValue") }) { return false }
            sends += found.filter(isDoorSend).count
            if found.contains(where: { isChange($0, "insert") }) { inserted = true }
        }
        return false
    }

    /// `lights[id] = Light()` makes a new copy under the id; `lights[id] = nil` takes the copy out. `nil` when the
    /// statement is something else.
    func copyChange(_ infix: InfixOperatorExprSyntax, _ scope: inout Scope) throws(Refusal) -> [Stmt]? {
        guard infix.operator.is(AssignmentExprSyntax.self), let keyed = infix.leftOperand.as(SubscriptCallExprSyntax.self),
            let name = keyed.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text, let held = holding.owned[name],
            let copies = held.copies,
            scope.reference(name, at: expressions.span(keyed.calledExpression))?.kind == .field(held.field)
        else { return nil }
        guard held.queues == nil else { throw expressions.refuse(keyed, "Use insert or removeValue on the linked door.") }
        let model = held.member.model.name.swift
        let form = "Change `\(name)` with `\(name)[id] = \(model)()` or `\(name)[id] = nil`."
        guard keyed.arguments.count == 1, let only = keyed.arguments.first, only.label == nil else { throw expressions.refuse(keyed, form) }
        let at = expressions.span(infix)
        let key = try expressions.read(only.expression, &scope, expecting: copies.type)
        guard key.type == copies.type else { throw expressions.refuse(only, "The key is \(copies.type), not \(key.type).") }
        let whole = Expr.field(held.field, held.fieldType, at: at)
        let id = scope.block { $0.bind("copyKey", key.type, at: at) }
        let address = Expr.local(id, key.type, at: at)
        let insert = !infix.rightOperand.is(NilLiteralExprSyntax.self)
        var change: (op: Op, operands: [Expr]) = (.dictRemoving, [whole, address])
        if insert {
            guard let made = infix.rightOperand.as(FunctionCallExprSyntax.self), made.trailingClosure == nil,
                made.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text == model, let fresh = copies.fresh
            else { throw expressions.refuse(infix.rightOperand, form) }
            // Its only arguments are its required links, the same at every insertion (checked where the copies are read).
            let links = made.arguments.compactMap(Gate.LinkedBinding.init)
            guard links.count == made.arguments.count, links.count == held.bindings.count,
                  links.allSatisfy({ held.bindings[$0.label] == "$" + $0.target }) else {
                throw expressions.refuse(made, made.arguments.isEmpty ? form : "Use the checked service bindings of this copy role.")
            }
            change = (.dictSetting, [whole, address, fresh])
            // A copy's process is the state a new copy must not inherit (`CopyLifetime`).
            if !held.member.model.processes.isEmpty || held.member.comparesEndpoints {
                let target = "\(name)[\(only.expression.trimmedDescription)]"
                let before = CopyLifetime.before(infix, target: .init(collection: name, key: only.expression))
                if held.member.model.processes.isEmpty, before != .free {
                    throw expressions.refuse(infix, "A transition constraint compares one continuing copy. Make a new copy in a "
                        + "separate step under a free id: `try #when(\(target) == nil)`.")
                }
                switch before {
                case .free: break
                case .removed:
                    throw expressions.refuse(infix, "Removing a copy from `\(name)` and making one in the same step could hand the removed "
                        + "copy's process to the new one. Make the new copy in a later step.")
                case .helper:
                    throw expressions.refuse(infix, "Make a copy with a process in the action, after requiring its id free: "
                        + "`try #when(\(target) == nil)`. A helper does not show what its callers did before.")
                case .unknown:
                    throw expressions.refuse(infix, "Make a copy with a process only under a free id: a live copy would keep its "
                        + "process. Require it on this path first, with nothing assigning `\(name)` or the key in between: "
                        + "`try #when(\(target) == nil)`.")
                }
            }
        }
        let write = try malformed(infix) { () throws(Expr.Malformed) -> Stmt in
            .assign(held.field, try .apply(change.op, change.operands, at: at), at)
        }
        return [.local(id, key, at), write] + (try retireCalls(from: held.role, key: address, at: at, &scope))
    }

    /// Removal or replacement of a copy retires its outstanding return routes.
    /// Each actual service's own queues keep their order and other recipients.
    private func retireCalls(from role: String, key: Expr, at: SourceSpan, _ scope: inout Scope) throws(Refusal) -> [Stmt] {
        var result: [Stmt] = []
        for service in holding.owned.values.sorted(by: { $0.field.index < $1.field.index }) {
            guard let queues = service.queues, service.copies == nil,
                  queues.delivery.address.cases.contains(where: { $0.name.hasPrefix(role + ".") }) else { continue }
            for queue in [queues.inbox, queues.outbox].compactMap({ $0 }) {
                let list = Expr.field(queue, scope.fields[queue.index].type, at: at)
                guard case .array(let message) = list.type else { continue }
                let id = scope.block { $0.bind("queuedMessage", message, at: at) }
                let read = Expr.local(id, message, at: at)
                let retired = try queues.delivery.retiring(read, role: role, copy: key, at: at)
                guard retired != read else { continue }
                do throws(Expr.Malformed) {
                    let updated = try Expr.mapped(id, over: list, body: retired, at: at)
                    result.append(.assign(queue, updated, at))
                } catch { throw Refusal(message: error.description, span: at) }
            }
        }
        return result
    }

    /// The member `call` reaches: `bell.press()`, `self.bell.press()`, `$chime.send(...)`.
    private func receiver(of call: FunctionCallExprSyntax) -> String? {
        guard let access = call.calledExpression.as(MemberAccessExprSyntax.self), let base = access.base else { return nil }
        var name = base.as(DeclReferenceExprSyntax.self)?.baseName.text
        if let inner = base.as(MemberAccessExprSyntax.self), inner.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "self" {
            name = inner.declName.baseName.text
        }
        return name
    }

    func held(_ call: FunctionCallExprSyntax, _ scope: Scope) -> Held? {
        guard let name = receiver(of: call), let held = holding.owned[name],
            let base = call.calledExpression.as(MemberAccessExprSyntax.self)?.base,
            scope.reference(name, at: expressions.span(base))?.kind == .field(held.field) else { return nil }
        return held
    }

    /// A called action reads its arguments from locals. A carried process step keeps its family parameter.
    func carry(_ action: Model.Action, of held: Held, arguments: [LocalID]?, _ scope: inout Scope) throws(Refusal) -> [Stmt] {
        try carry(action, of: held, arguments: arguments, returning: [], &scope).statements
    }

    func carry(_ action: Model.Action, of held: Held, arguments: [LocalID]?, returning values: [Expr],
               _ scope: inout Scope) throws(Refusal) -> (statements: [Stmt], values: [Expr]) {
        let reads = values.map { Stmt.when($0, $0.span) }
        // A carried call has an actual argument for each parameter. @In only
        // selects the bindings offered to the outside of a model.
        let body = action.body
        let locals = Held.fresh(Stmt.locals(in: body + reads), of: held.member.model, &scope)
        let types = action.parameters.map(\.type)
        let move = held.move(parameter: { id, span in
            let type = types[id.index]
            guard let arguments else {
                return .parameter(held.copies == nil ? id : ParameterID(id.index + 1), type, at: span)
            }
            return .local(arguments[id.index], type, at: span)
        }, local: { locals[$0]! })
        if held.copies == nil, held.queues == nil, holding.answers[held.name] == nil {
            // Read first with the outputs taken as early as they can be; a handler that cannot move keeps the copies.
            let saved = scope
            do {
                return (try carry(body, held, move, pending: [], early: [], &scope).statements, values.map { $0.moved(move) })
            } catch {
                scope = saved
            }
        }
        return (try carry(body, held, move, pending: [], early: nil, &scope).statements, values.map { $0.moved(move) })
    }

    /// Keep a member's process independent of the holder's inputs and queue takes.
    func carry(
        _ process: Model.Process, of held: Held, startingAt first: Int, reset: [Stmt], _ scope: inout Scope
    ) throws(Refusal) -> (Model.Process, [Model.Action], [LinkedCalls.Invocation]) {
        let model = held.member.model
        let prefix = held.queues == nil ? held.name : String(held.name.dropFirst())
        func qualified(_ name: Name) -> Name { Name("\(prefix).\(name.swift)", tla: "\(prefix)_\(name.tla ?? name.swift)") }
        guard let position = held.member.positions[process.position.index] else {
            throw Refusal(message: "A member's process has no position in its state.", span: process.span)
        }
        var family = process.family
        if let parameter = family, case .members(let members) = parameter.domain {
            family = .init(name: parameter.name, type: parameter.type, domain: .members(held.carried(members, &scope)), span: parameter.span)
        }
        let parameters = [process.copy, family].compactMap { $0 }
        let saved = scope.parameters
        defer { scope.parameters = saved }
        scope.parameters = parameters.map { ($0.name.swift, $0.type) }
        var steps: [Model.Action] = []
        var calls: [LinkedCalls.Invocation] = []
        for index in process.steps {
            let action = model.actions[index]
            let invocation = held.member.pendingCalls.first(where: { $0.action == index })
            let carried = try scope.block { (inner: inout Scope) throws(Refusal) -> (statements: [Stmt], values: [Expr]) in
                try carry(action, of: held, arguments: nil, returning: invocation?.arguments ?? [], &inner)
            }
            // The member's turn has passed the rule on its own, so a late refusal here comes from an `@Outputs(of:)` method.
            var progress = StmtReader.Progress(helpers: helpers)
            if let late = StmtReader.lateWhen(carried.statements, &progress, choices: false) {
                throw Refusal(message: StmtReader.refusingOutputs, span: late.span)
            }
            if let invocation {
                func move(_ body: [Stmt]) throws(Refusal) -> [Stmt] {
                    let completion = Model.Action(name: action.name, parameters: action.parameters, fairness: .none,
                        body: body, span: invocation.span)
                    let moved = try scope.block { (inner: inout Scope) throws(Refusal) -> [Stmt] in
                        try carry(completion, of: held, arguments: nil, &inner)
                    }
                    guard let copies = held.copies else { return moved }
                    let key = Expr.parameter(ParameterID(0), copies.type, at: invocation.span)
                    return [.local(copies.key, key, invocation.span)] + moved
                }
                calls.append(try invocation.carried(by: held, action: first + steps.count, arguments: carried.values, moving: move))
            }
            steps.append(try held.addressed(.init(name: qualified(action.name), parameters: parameters, fairness: action.fairness,
                body: reset + carried.statements, span: action.span, isServiceReply: action.isServiceReply)))
        }
        var finished = held.carried(process.finished, &scope)
        if let copies = held.copies {
            do {
                let keys = try Expr.apply(.dictKeys, [held.whole(at: process.span)], at: process.span)
                finished = try .quantified(.allSatisfy, copies.key, over: keys, body: finished, at: process.span)
            } catch { throw Refusal(message: error.description, span: process.span) }
        }
        let copy = held.copies == nil ? process.copy : steps.first?.parameters.first
        return (.init(name: qualified(process.name), family: family, position: held.field, path: [position] + process.path,
            copy: copy, linked: held.queues != nil || process.linked, positions: process.positions, steps: Array(first..<(first + steps.count)),
            finished: finished, span: process.span), steps, calls)
    }

    /// `try $chime.send(.hear)`: the message joins the end of the linked member's inbox.
    private func send(_ call: FunctionCallExprSyntax, name: String, service: Member, to held: Held?,
                      _ scope: inout Scope) throws(Refusal) -> [Stmt] {
        guard call.arguments.count == 1, let only = call.arguments.first, only.label == nil,
            call.trailingClosure == nil else { throw expressions.refuse(call, "Send one message: `\(name).send(.action)`.") }
        let at = expressions.span(call)
        let message = try expressions.read(only.expression, &scope, expecting: .enumeration(service.inputs))
        guard message.type == .enumeration(service.inputs) else {
            throw expressions.refuse(only, "Send an input of `\(service.model.name.swift)`.")
        }
        if !service.returningInputs.isEmpty {
            guard case .enumCase(let index, _) = message.kind, service.model.actions[index].result == nil else {
                throw expressions.refuse(only, "A linked value action must be awaited by a process.")
            }
        }
        return [try route(message, door: name, to: held, at: at)]
    }

    /// Keep a required send in source order until the enclosing owner supplies the physical queue.
    private func route(_ message: Expr, door: String, to held: Held?, at: SourceSpan) throws(Refusal) -> Stmt {
        let role = String(door.dropFirst())
        let covered = holding.alreadyReserved(message)
        if let required = holding.requiredLinks[role], message.type == .enumeration(required.inputs) {
            var sent = message
            sent.reservation = covered ? .covered : nil
            return .send(role, sent, at)
        }
        guard let held, let queues = held.queues, let inbox = queues.inbox, message.type == .enumeration(held.member.inputs) else {
            throw Refusal(message: "A linked send needs a matching service inbox.", span: at)
        }
        let request: Expr
        if queues.delivery.inputs == held.member.inputs {
            request = message
        } else {
            guard case .enumCase(let index, let arguments) = message.kind else {
                throw Refusal(message: "A message to a result-bearing service must name its action.", span: at)
            }
            do {
                request = try Expr.enumCase(queues.delivery.inputs, index, values: arguments, at: at)
            } catch { throw Refusal(message: error.description, span: at) }
        }
        let send = try LinkedDelivery.enqueue(request, to: held, queue: inbox, at: at)
        guard covered, case .assign(let field, var append, let site) = send else { return send }
        append.reservation = .covered
        return .assign(field, append, site)
    }

    private func receipt(_ event: Expr, append: Expr, from held: Held) -> Expr {
        var result = event
        if append.reservation != .covered && holding.reservesResponse {
            // An output whose case is written is charged for that case's handler (`Stmt.responseKey`).
            let said: Int? = if case .enumCase(let index, _) = event.kind { index } else { nil }
            result.reservation = .event(receiver: held.name, demand: MessageDemand(outputs: .one(said)))
        }
        return result
    }

    private func carriedReceipt(_ value: Expr, from held: Held, moving move: Move) throws(Refusal) -> Expr {
        var carried = value.moved(move)
        guard case .event(let receiver, let child) = value.reservation,
              holding.reservesResponse else { return carried }
        var demand = MessageDemand()
        let rates = held.aliasedResponses ?? held.member.responses
        let row = child.priced(receiver, in: rates, outputs: held.member.outputs)
        // The outputs the member says again wait for the holder's handler, path by path, each at its own case.
        if held.member.outputs != nil, held.queues == nil, holding.answers[held.name] == nil {
            demand.outputs = child.answered(receiver, in: rates) ?? (child.outputs.isNone ? .none : .any(Int(Int32.max)))
        }
        // Ports move with the same checked owner and bindings as the concrete sends.
        // An ordinary event crosses another handler; a linked send already has its price.
        for (target, count) in row where count > 0 {
            let queue: MessageDestination
            switch target {
            case .queue(let field, let path):
                if held.member.outputs == field { continue }
                guard held.member.positions.indices.contains(field.index), let position = held.member.positions[field.index] else {
                    throw Refusal(message: "The receiver's queue is absent from the held record.", span: value.span)
                }
                queue = .queue(held.field, path: [position] + path)
            case .requirement(let role):
                let door = held.aliasedResponses == nil ? held.bindings[role] : role
                guard let door, let inbox = holding.owned[door]?.queues?.inbox else {
                    throw Refusal(message: "The handler's linked requirement `\(role)` has no bound inbox.", span: value.span)
                }
                queue = .queue(inbox, path: [])
            }
            demand.queues[queue] = Stmt.reserving(demand.queues[queue, default: 0], rate: count)
        }
        if demand != MessageDemand() { carried.reservation = .event(receiver: held.name, demand: demand) }
        return carried
    }

    /// The member's statements as the holder's. An output is kept until the member's step ends,
    /// on each of its paths; then the holder's method takes each one, in order.
    ///
    /// Kept that way, an `if` whose arms say something has what follows it copied into both arms, each with its own
    /// outputs waiting, so the text doubles at every such `if`. With `early` (the member's statements that follow
    /// `body` in its step), the outputs said before such an `if` are taken just ahead of it and an arm's outputs at
    /// the end of the arm, and what follows is read once. A handler moves only ahead of member statements it cannot
    /// tell apart from running after them (`moveAhead`); otherwise the reader keeps typed deliveries until the child finishes.
    /// An awaited member's answer (`answers`) is read only that way: `said` counts its outputs on the path so far.
    private func carry(_ body: [Stmt], _ held: Held, _ move: Move, pending: [Stmt], early later: [Stmt]?, said: Int = 0,
                       collecting: Bool = false, _ scope: inout Scope) throws(Refusal) -> (statements: [Stmt], reserved: MessageDemand) {
        var result: [Stmt] = []
        var reserved = MessageDemand()
        var pending = pending
        var said = said
        for (position, statement) in body.enumerated() {
            switch statement {
            case .assertion(let test, let at):
                // A failed assertion has no successor. The physical action
                // owns the failure, even if a different alternative is enabled.
                let check = test.moved(move)
                result.append(held.readingOffer ? .when(check, at) : .assertion(check, at))
            case .when(let test, let at): result.append(.when(test.moved(move), at))
            case .untranslated(let rest):
                throw Refusal(message: "A member's action runs Swift the export cannot translate; a holder cannot carry it yet.", span: rest.span)
            case .pick(let id, let values, let at): result.append(.pick(move.local(id), values.moved(move), at))
            case .request(let id, let values, let at): result.append(.request(id.map(move.local), values?.moved(move), at))
            case .local(let id, let value, let at):
                var argument = try carriedReceipt(value, from: held, moving: move)
                if collecting, case .event(_, let cost) = argument.reservation {
                    reserved.add(cost)
                    argument.reservation = nil
                }
                result.append(.local(move.local(id), argument, at))
            case .send(let role, let message, let at):
                guard let door = held.bindings[role] else {
                    throw Refusal(message: "The linked requirement `\(role)` has no binding.", span: at)
                }
                var routed = message.moved(move)
                routed.reservation = message.reservation
                result.append(try route(routed, door: door, to: holding.owned[door], at: at))
            case .assign(let field, let value, let at):
                if field == held.member.outputs {
                    if case .arrayLiteral(let items) = value.kind, items.isEmpty { continue }
                    guard case .apply(.arrayAppending, let operands) = value.kind, operands.count == 2 else {
                        throw Refusal(message: "The reader met an output it cannot hand on; this is a defect in SwiftTLA.", span: at)
                    }
                    if held.readingOffer {
                        let output = operands[1].moved(move)
                        let local = scope.bind("offeredOutput", output.type, at: at)
                        result.append(.local(local, output, at))
                        continue
                    }
                    if let outbox = held.queues?.outbox {
                        // A linked member's output waits in its outbox for the holder's later step.
                        guard let delivery = held.queues?.delivery else { throw Refusal(message: "Missing output queue type.", span: at) }
                        let output = operands[1].moved(move)
                        if case .enumCase(let tag, _) = output.kind, case .enumeration(let family) = output.type,
                           holding.handlers[held.name]?.dropped.contains(Name.unescaped(family.cases[tag].name)) == true {
                            // Swift evaluates the payload even when the recipient ignores it.
                            let local = scope.bind("discardedOutput", output.type, at: at)
                            result.append(.local(local, output, at))
                            continue
                        }
                        let message = try delivery.ordinary(output, at: at)
                        result.append(try LinkedDelivery.enqueue(message, to: held, queue: outbox, at: at))
                        continue
                    }
                    if let answer = holding.answers[held.name] {
                        // An awaited member's answer: the process keeps it when the member's step ends.
                        said += 1
                        guard said == 1 else {
                            throw Refusal(message: "`\(answer.call)` says more than one output on a path, so a process can't "
                                + "await its answer. Say one output on every path.", span: at)
                        }
                        let local = scope.bind("memberAnswer", operands[1].type, at: at)
                        result.append(.local(local, operands[1].moved(move), at))
                        pending += try answer.keep(.local(local, operands[1].type, at: at))
                        continue
                    }
                    let event = receipt(operands[1].moved(move), append: value, from: held)
                    let (bound, handler) = try take(event, from: held, at: at, &scope)
                    result += bound
                    pending += handler
                    continue
                }
                guard let property = held.member.positions[field.index] else { continue }
                do {
                    let state = held.state(at: at)
                    var stored = try held.storing(try .recordWith(state, property, value.moved(move), at: at), at: at)
                    if holding.alreadyReserved(value) { stored.reservation = .covered }
                    result.append(.assign(held.field, stored, at))
                } catch {
                    throw Refusal(message: "The reader could not carry a member's assignment: \(error.description).", span: at)
                }
                let part = held.member.record.fields[property].name
                for removal in LinkedCalls.removals(value, path: held.role + "." + part) {
                    result += try retireCalls(from: removal.path, key: removal.key.moved(move), at: at, &scope)
                }
            case .branch(let test, let then, let otherwise, let at):
                let rest = Array(body[(position + 1)...])
                let says = held.member.outputs.map { outputs in (then + otherwise).contains { $0.writtenFields.contains(outputs.index) } }
                // Arms that say nothing leave the outputs waiting as they were, so what follows the `if` is read once. An
                // awaited member counts what it says on each whole path, so its arms carry what follows.
                if holding.answers[held.name] == nil, says != true || later != nil {
                    if says == true, !pending.isEmpty, let later {
                        try moveAhead(pending, of: Array(body[position...]) + later, held)
                        result += pending
                        pending = []
                    }
                    let after = later.map { rest + $0 }
                    let yes = try carry(then, held, move, pending: [], early: after, collecting: collecting, &scope)
                    let no = try carry(otherwise, held, move, pending: [], early: after, collecting: collecting, &scope)
                    reserved.add(yes.reserved.joining(no.reserved))
                    result.append(.branch(test.moved(move), then: yes.statements, else: no.statements, at))
                    continue
                }
                // Keep the child suffix at its original site. Its record of sent outputs crosses
                // the join. Keep refusals in the original mutually exclusive arms: turning
                // them into successive tests could put a sibling's guard after a write.
                if test.reservation != .receive, holding.answers[held.name] == nil, held.queues == nil, held.copies == nil,
                   !(then + otherwise).contains(where: { $0.refuses || $0.bindsChoice }) {
                    let joined = try splitOutput(test.moved(move), then: then, else: otherwise, at: at,
                                                 under: nil, of: held, moving: move, &scope)
                    result += joined.before
                    pending += joined.after
                    continue
                }
                // What follows the `if` runs after either arm, and the outputs wait for its end.
                result.append(.branch(test.moved(move),
                    then: try carry(then + rest, held, move, pending: pending, early: nil, said: said, &scope).statements,
                    else: try carry(otherwise + rest, held, move, pending: pending, early: nil, said: said, &scope).statements, at))
                return (result, reserved)
            }
        }
        if let later, !later.isEmpty, !pending.isEmpty { try moveAhead(pending, of: later, held) }
        if let answer = holding.answers[held.name], said == 0 {
            throw Refusal(message: "`\(answer.call)` can end without saying an output, so a process awaiting it would "
                + "never get an answer. Say one output on every path.", span: answer.span)
        }
        // The outputs run after the member's step; the step rule keeps every refusal ahead of the first write (`StmtReader.lateWhen`).
        return (result + pending, reserved)
    }

    /// An owned output records its arguments in the child's step. The handler itself belongs after
    /// that step, including the shared work following the branch. Neither list crosses a choice binder.
    private struct Delivery {
        var before: [Stmt] = []
        var after: [Stmt] = []
        // Payload captures from both arms occur before the join, but only one arm pays.
        var reserved = MessageDemand()
    }

    /// Keep a test at its original state version. Even if an arm overwrites a field the test reads,
    /// its saved Boolean still selects precisely the same handlers after the child returns.
    private func splitOutput(_ test: Expr, then yes: [Stmt], else no: [Stmt], at span: SourceSpan,
                             under parent: Expr?, of held: Held, moving move: Move,
                             _ scope: inout Scope) throws(Refusal) -> Delivery {
        let selected = scope.block { $0.bind("selectedOutput", .bool, at: span) }
        let flag = Expr.local(selected, .bool, at: span)
        var condition: Expr
        let rejected: Expr
        do {
            condition = if let parent { try Expr.conditional(parent, test, .bool(false, at: span), at: span) } else { test }
            let opposite = try Expr.apply(.not, [flag], at: span)
            rejected = if let parent { try Expr.apply(.and, [parent, opposite], at: span) } else { opposite }
        } catch {
            throw Refusal(message: "Invalid owned output selection: \(error.description).", span: span)
        }
        let left = try outputArm(yes, when: flag, of: held, moving: move, &scope)
        let right = try outputArm(no, when: rejected, of: held, moving: move, &scope)
        let reserved = left.reserved.joining(right.reserved)
        if parent == nil, reserved != MessageDemand() { condition.reservation = .event(receiver: held.name, demand: reserved) }
        return Delivery(before: [.local(selected, condition, span)] + left.before + right.before,
                        after: [.branch(flag, then: left.after, else: right.after, span)], reserved: reserved)
    }

    /// One arm may not run at all. Save a value exactly where it is computed, leaving the inactive
    /// arm empty without evaluating its payload. The read is scoped by the *same* saved selection.
    /// No state field, additional action, free choice or fabricated value of the payload type is needed.
    private func capture(_ value: Expr, when selected: Expr, at span: SourceSpan, _ scope: inout Scope)
        throws(Refusal) -> (binding: Stmt, read: Expr) {
        do {
            let present = try Expr.arrayLiteral([value], of: value.type, at: span)
            let absent = try Expr.arrayLiteral([], of: value.type, at: span)
            let guarded = try Expr.conditional(selected, present, absent, at: span)
            let id = scope.block { $0.bind("capturedOutput", guarded.type, at: span) }
            let slot = Expr.local(id, guarded.type, at: span)
            let read = try Expr.apply(.arraySubscript, [slot, .int(0, at: span)], at: span)
            return (.local(id, guarded, span), read)
        } catch {
            throw Refusal(message: "Invalid owned output capture: \(error.description).", span: span)
        }
    }

    /// Carry one deterministic arm without appending its continuation. Only bindings which cross a
    /// split need to escape the lexical arm. The selected handler reads its own saved parameters
    /// but sees the holder as left by the completed member and every earlier delivery.
    private func outputArm(_ body: [Stmt], when selected: Expr, of held: Held, moving incoming: Move,
                           _ scope: inout Scope) throws(Refusal) -> Delivery {
        guard let output = held.member.outputs else { return Delivery() }
        var move = incoming
        var delivery = Delivery()
        var segment: [Stmt] = []
        func flush(_ scope: inout Scope) throws(Refusal) {
            guard let first = segment.first else { return }
            // This segment has no physical output append, but can include a child
            // receipt (even for a specialized arm that returned silently). Its price
            // belongs to the enclosing alternative once, just as a capture's does.
            let (statements, reserved) = try carry(segment, held, move, pending: [], early: nil, collecting: true, &scope)
            delivery.reserved.add(reserved)
            if !statements.isEmpty {
                delivery.before.append(.branch(selected, then: statements, else: [], first.span))
            }
            segment.removeAll(keepingCapacity: true)
        }
        let last = body.lastIndex { $0.writtenFields.contains(output.index) }
        for (position, statement) in body.enumerated() {
            if last == nil || position > (last ?? 0) {
                segment.append(contentsOf: body[position...])
                break
            }
            switch statement {
            case .branch(let test, let yes, let no, let at) where statement.writtenFields.contains(output.index):
                try flush(&scope)
                let nested = try splitOutput(test.moved(move), then: yes, else: no, at: at,
                                             under: selected, of: held, moving: move, &scope)
                delivery.before += nested.before
                delivery.after += nested.after
                delivery.reserved.add(nested.reserved)
            case .assign(let field, let value, let at) where field == held.member.outputs:
                if case .arrayLiteral(let items) = value.kind, items.isEmpty { continue }
                try flush(&scope)
                guard case .apply(.arrayAppending, let operands) = value.kind, operands.count == 2 else {
                    throw Refusal(message: "Invalid owned output append.", span: at)
                }
                let event = receipt(operands[1].moved(move), append: value, from: held)
                let (bound, handler) = try take(event, from: held, at: at, &scope)
                for case .local(let local, let argument, let site) in bound {
                    let captured = try capture(argument, when: selected, at: site, &scope)
                    delivery.before.append(captured.binding)
                    var received = captured.read
                    received.reservation = argument.reservation
                    delivery.after.append(.local(local, received, site))
                }
                delivery.after += handler
            case .local(let local, let value, let at):
                try flush(&scope)
                let receipt = try carriedReceipt(value, from: held, moving: move)
                if case .event(_, let cost) = receipt.reservation {
                    delivery.reserved.add(cost)
                }
                let captured = try capture(receipt, when: selected, at: at, &scope)
                delivery.before.append(captured.binding)
                let previous = move.localValue
                move.localValue = { id, site in id == local ? captured.read : previous?(id, site) }
            default:
                segment.append(statement)
            }
        }
        try flush(&scope)
        return delivery
    }

    /// Throws unless the holder's `handlers` can run ahead of the member's statements `later` without changing what
    /// the step does: `later` cannot say no and writes no part of the member the handlers read, the handlers cannot
    /// say no, write the member or ask what is enabled while `later` writes it, and they cannot both trap, since Swift
    /// stops at the first trap and the member's statements come first.
    private func moveAhead(_ handlers: [Stmt], of later: [Stmt], _ held: Held) throws(Refusal) {
        // Never shown: the caller reads the call again with the outputs taken at the end.
        func refuse() -> Refusal { Refusal(message: "An output cannot be taken early.", span: handlers[0].span) }
        let member = held.field.index
        let model = held.member.model
        guard !later.contains(where: \.refuses), !handlers.contains(where: \.refuses),
            !handlers.contains(where: { $0.writtenFields.contains(member) }) else { throw refuse() }
        var written: Set<Int> = [], retires = false
        func writes(_ statements: [Stmt]) {
            for statement in statements {
                switch statement {
                case .assign(let field, let value, _):
                    guard field != held.member.outputs, let property = held.member.positions[field.index] else { continue }
                    written.insert(property)
                    // Taking a copy out retires its calls, a write outside the member.
                    if !LinkedCalls.removals(value, path: "").isEmpty { retires = true }
                case .branch(_, let then, let otherwise, _): writes(then + otherwise)
                default: continue
                }
            }
        }
        writes(later)
        if retires { throw refuse() }
        let facts = HelperFacts.of(model.helpers)
        let laterTraps = later.contains { statement in
            statement.containsAssertion || statement.expressions.contains { expression in
                expression.canTrapItself || expression.calledHelpers.contains { !facts.indices.contains($0) || facts[$0].canTrap }
            }
        }
        var whole = false, parts: Set<Int> = []
        func reads(_ expression: Expr) {
            if case .recordField(let base, let part) = expression.kind, case .field(let id) = base.kind, id.index == member {
                parts.insert(part)
                return
            }
            if case .field(let id) = expression.kind, id.index == member { whole = true }
            expression.children.forEach(reads)
        }
        var handlersTrap = handlers.contains(where: \.containsAssertion)
        for expression in handlers.flatMap(\.expressions) {
            reads(expression)
            if expression.asksEnabledness { whole = true }
            handlersTrap = handlersTrap || expression.canTrapItself
            for called in expression.calledHelpers {
                guard helpers.indices.contains(called) else { throw refuse() }
                if helpers[called].reads.contains(member) || helpers[called].mayAskEnabledness { whole = true }
                handlersTrap = handlersTrap || helpers[called].canTrap
            }
        }
        guard !written.isEmpty ? !whole && parts.isDisjoint(with: written) : true, !(handlersTrap && laterTraps) else { throw refuse() }
    }

    /// The holder's `@Outputs(of:)` method for one output: the output named now, as the member
    /// made it, and the method's body to run when the member's step ends.
    /// One checked row per receiving role. The event here has its declared type but no
    /// selected tag. This statement family is for reservation only; the concrete event
    /// delivery below still executes just its selected handler arm.
    func reservationHandlers(in scope: Scope) throws(Refusal) -> [String: [Stmt]] {
        var handlers: [String: [Stmt]] = [:]
        for (role, method) in holding.handlers {
            guard let held = holding.owned[role], held.queues == nil, let slot = held.member.outputs,
                  case .array(let event) = held.member.model.fields[slot.index].type else { continue }
            let at = expressions.span(method.output)
            var room = scope
            let argument = Expr.local(room.bind("received", event, at: at), event, at: at)
            var symbolic = self
            symbolic.holding.reservation = .symbolicHandler
            handlers[role] = try symbolic.take(argument, from: held, at: at, &room).body
            // The same handler for each case it can be given: an output that sends nothing reserves nothing, so a
            // member call is charged for the outputs it really says, not for its most costly one each time.
            guard case .enumeration(let family) = event else { continue }
            for index in family.cases.indices {
                var known = scope
                let output = Expr.local(known.bind("received", event, at: at), event, at: at)
                handlers[Stmt.responseKey(role, said: index)] = try symbolic.take(output, from: held, at: at, &known, said: index).body
            }
        }
        return handlers
    }

    private func take(_ output: Expr, from held: Held, at: SourceSpan, _ scope: inout Scope,
                      said known: Int? = nil) throws(Refusal) -> (bound: [Stmt], body: [Stmt]) {
        guard let method = holding.handlers[held.name] else {
            throw Refusal(message: "`\(held.name)` has outputs: take them in an `@Outputs(of: \\Self.\(held.name))` method.", span: at)
        }
        var said = known
        if case .enumCase(let index, _) = output.kind { said = index }
        let visit = "\(held.name).\(said.map(String.init) ?? "?")"
        guard !holding.active.contains(visit) else {
            throw expressions.refuse(method.declaration.name,
                "Carrying `\(held.name)`'s outputs did not end, but the loop check passed; this is a defect in SwiftTLA.")
        }
        let parameter = method.output
        var inner = self
        inner.holding.active.append(visit)
        let saved = scope.parameters
        scope.parameters = []
        defer { scope.parameters = saved }
        return try scope.block { (block: inout Scope) throws(Refusal) -> (bound: [Stmt], body: [Stmt]) in
            let id = block.bind((parameter.secondName ?? parameter.firstName).text, output.type, at: expressions.span(parameter))
            inner.holding.known[id] = said
            var bound: [Stmt] = [.local(id, output, at)]
            if let copies = held.copies, let speaker = method.speaker {
                let key = block.bind((speaker.secondName ?? speaker.firstName).text, copies.type, at: expressions.span(speaker))
                bound.append(.local(key, .local(copies.key, copies.type, at: at), at))
            }
            if holding.reservation == .symbolicHandler && !holding.active.isEmpty { return (bound, []) }
            return (bound, try inner.read(method.body.statements, &block))
        }
    }

    /// `switch value { case .a: ... case .b(let x): ... default: ... }` over an enum, as one
    /// `if` per case. Swift has checked that the cases cover every value.
    func switchStatement(_ node: SwitchExprSyntax, _ scope: inout Scope) throws(Refusal) -> [Stmt] {
        let at = expressions.span(node)
        let subject = try expressions.read(node.subject, &scope)
        guard case .enumeration(let family) = subject.type else {
            throw expressions.refuse(node.subject, "A `switch` statement goes over an enum in the subset.")
        }
        var clauses: [SwitchCaseSyntax] = []
        for element in node.cases {
            guard let clause = element.as(SwitchCaseSyntax.self) else { throw expressions.refuse(element, "Write the cases plainly.") }
            clauses.append(clause)
        }
        // An output whose case is known: only the first case that takes it is carried.
        var known: Int?
        if case .local(let id) = subject.kind { known = holding.known[id] }
        var result: [Stmt] = []
        for clause in clauses.reversed() {
            switch clause.label {
            case .default:
                result = try read(clause.statements, &scope)
            case .case(let label):
                var tests: [Expr] = []
                var bindings: [(index: Int, names: [(value: Expr, name: String)])] = []
                for item in label.caseItems {
                    guard item.whereClause == nil else { throw expressions.refuse(item, "A `where` on a case is not in the subset.") }
                    let (index, names) = try casePattern(item.pattern, family, of: subject)
                    tests.append(try malformed(item) { () throws(Expr.Malformed) in try .isCase(subject, index, at: at) })
                    bindings.append((index, names))
                }
                guard bindings.count == 1 || bindings.allSatisfy({ $0.names.isEmpty }) else {
                    throw expressions.refuse(label, "Bind values in a case with one pattern.")
                }
                if let known, !bindings.contains(where: { $0.index == known }) { continue }
                var test = tests[0]
                for other in tests.dropFirst() {
                    test = try malformed(label) { () throws(Expr.Malformed) in try .apply(.or, [test, other], at: at) }
                }
                let then = try scope.block { (inner: inout Scope) throws(Refusal) -> [Stmt] in
                    var bound: [Stmt] = []
                    if let only = bindings.first, bindings.count == 1 {
                        for (value, name) in only.names {
                            bound.append(.local(inner.bind(name, value.type, at: at), value, at))
                        }
                    }
                    return bound + (try read(clause.statements, &inner))
                }
                // The last case needs no test: Swift has checked the cases are exhaustive. A known output's case
                // needs none either.
                result = known != nil || (result.isEmpty && clause == clauses.last) ? then : [.branch(test, then: then, else: result, at)]
            }
        }
        return result
    }

    /// `.name`, `.name(let a, _)` or `.name(label: let a)`: the case, and the names its values get.
    func caseHead(_ pattern: PatternSyntax, _ family: ModelType.Enumeration) throws(Refusal)
        -> (Int, LabeledExprListSyntax?) {
        let form = Refusal.Reason.casePatternShape
        guard let expression = pattern.as(ExpressionPatternSyntax.self)?.expression else { throw expressions.refuse(pattern, form) }
        var access = expression.as(MemberAccessExprSyntax.self)
        var arguments: LabeledExprListSyntax?
        if let call = expression.as(FunctionCallExprSyntax.self) {
            access = call.calledExpression.as(MemberAccessExprSyntax.self)
            arguments = call.arguments
        }
        guard let access, access.base == nil else { throw expressions.refuse(pattern, form) }
        let name = access.declName.baseName.text
        let candidates = family.cases.indices.filter { family.cases[$0].name == name }
        let labels = arguments.map { list in list.map { $0.label?.text } }
        let matching = candidates.filter { index in
            guard let labels else { return true }
            let fields = family.cases[index].fields
            return fields.count == labels.count && zip(fields, labels).allSatisfy { $1 == nil || $0.name == $1 }
        }
        guard matching.count == 1, let index = matching.first else {
            throw expressions.refuse(pattern, .caseValues(family: family.name, name: name))
        }
        return (index, arguments)
    }

    /// Swift also permits destructuring a payload with one possible case.
    /// Keep each projection in its containing arm. A nested choice with
    /// multiple cases would require another test and separate exhaustiveness.
    func casePattern(_ pattern: PatternSyntax, _ family: ModelType.Enumeration, of subject: Expr) throws(Refusal)
        -> (Int, [(value: Expr, name: String)]) {
        let form = Refusal.Reason.casePatternShape
        let (index, arguments) = try caseHead(pattern, family)
        var bindings: [(value: Expr, name: String)] = []
        for (position, argument) in (arguments ?? []).enumerated() {
            if argument.expression.is(DiscardAssignmentExprSyntax.self) { continue }
            let at = expressions.span(argument)
            let field = try malformed(argument) { () throws(Expr.Malformed) in
                try Expr.caseField(subject, index, position, at: at)
            }
            if let binding = argument.expression.as(PatternExprSyntax.self)?.pattern.as(ValueBindingPatternSyntax.self),
               binding.bindingSpecifier.tokenKind == .keyword(.let),
               let identifier = binding.pattern.as(IdentifierPatternSyntax.self) {
                bindings.append((field, identifier.identifier.text))
                continue
            }
            guard case .enumeration(let payload) = field.type, payload.cases.count == 1 else {
                throw expressions.refuse(argument, form)
            }
            let child = ExpressionPatternSyntax(expression: argument.expression)
            let (_, nested) = try casePattern(PatternSyntax(child), payload, of: field)
            bindings += nested
        }
        return (index, bindings)
    }

    private func malformed<T>(_ node: some SyntaxProtocol, _ make: () throws(Expr.Malformed) -> T) throws(Refusal) -> T {
        do { return try make() } catch { throw expressions.refuse(node, .typeMismatch(error.description)) }
    }
}

extension Stmt {
    /// Every local these statements name or bind, at any depth, in the order met.
    static func locals(in body: [Stmt]) -> [LocalID] {
        var result: [LocalID] = []
        func expression(_ expr: Expr) {
            if case .local(let id) = expr.kind { result.append(id) }
            result += expr.boundLocals
            expr.children.forEach(expression)
        }
        for statement in body {
            switch statement {
            case .when(let test, _), .assertion(let test, _): expression(test)
            case .assign(_, let value, _), .send(_, let value, _): expression(value)
            case .local(let id, let value, _), .pick(let id, let value, _):
                result.append(id)
                expression(value)
            case .request(let id, let replies, _):
                if let id { result.append(id) }
                replies.map(expression)
            case .branch(let test, let then, let otherwise, _):
                expression(test)
                result += locals(in: then) + locals(in: otherwise)
            case .untranslated(let rest): rest.reads.forEach(expression)
            }
        }
        return result
    }
}

extension Stmt {
    /// The fields these statements assign, at any depth.
    static func assigned(in body: [Stmt]) -> Set<FieldID> {
        var result: Set<FieldID> = []
        for statement in body {
            switch statement {
            case .assign(let field, _, _): result.insert(field)
            case .branch(_, let then, let otherwise, _): result.formUnion(assigned(in: then).union(assigned(in: otherwise)))
            case .untranslated(let rest): result.formUnion(rest.writes.map(FieldID.init))
            case .when, .assertion, .local, .pick, .request, .send: break
            }
        }
        return result
    }
}

extension Held {
    /// New locals of the holder for the member's `let`s, so each carried copy has its own.
    static func fresh(_ used: [LocalID], of model: Model, _ scope: inout Scope) -> [LocalID: LocalID] {
        var result: [LocalID: LocalID] = [:]
        scope.block { (inner: inout Scope) in
            for id in used where result[id] == nil {
                let local = model.locals[id.index]
                result[id] = inner.bind(local.name.swift, local.type, at: local.span)
            }
        }
        return result
    }
}

extension Model {
    /// The model without its last field and every assignment to it. Nothing else may read it.
    func withoutField(_ field: FieldID) throws(Expr.Malformed) -> Model {
        precondition(field.index == fields.count - 1, "only the last field can be left out")
        func keep(_ body: [Stmt]) -> [Stmt] {
            body.compactMap { statement in
                switch statement {
                case .assign(let target, _, _) where target == field: nil
                case .branch(let test, let then, let otherwise, let at): .branch(test, then: keep(then), else: keep(otherwise), at)
                default: statement
                }
            }
        }
        return try Model(
            name: name, span: span, constants: constants, fields: Array(fields.dropLast()), locals: locals, helpers: helpers,
            actions: actions.map {
                .init(name: $0.name, parameters: $0.parameters, fairness: $0.fairness,
                    body: keep($0.body), span: $0.span, fairnessProjection: $0.fairnessProjection,
                    isServiceReply: $0.isServiceReply)
            },
            claims: claims, temporals: temporals, settings: settings,
            takes: takes.map {
                .init(name: $0.name, field: $0.field, path: $0.path, address: $0.address, body: keep($0.body), span: $0.span)
            },
            processes: processes, refinements: refinements, symmetries: symmetries,
            nextFairness: nextFairness, fairnessGroups: fairnessGroups, pools: pools)
    }
}

private extension Stmt {
    var bindsChoice: Bool {
        switch self {
        case .pick, .request(_?, _?, _): true
        case .branch(_, let yes, let no, _): (yes + no).contains(where: \.bindsChoice)
        default: false
        }
    }

    var containsAssertion: Bool {
        switch self {
        case .assertion: true
        case .branch(_, let then, let otherwise, _): (then + otherwise).contains(where: \.containsAssertion)
        default: false
        }
    }
}
