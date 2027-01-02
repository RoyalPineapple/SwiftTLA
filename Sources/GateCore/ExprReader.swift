import SwiftSyntax
import SwiftTLACheckedModel

/// Swift expressions to checked expressions. One `switch` over the kind of syntax node; what is
/// not a case is refused at its own source range.
struct ExprReader {
    let file: String
    var modelName: String?
    var nestedRecords: Set<String> = []
    var readsArrival = false
    var recordsEvaluations = false
    /// The authored actions a claim or another action can ask about.
    var selectedActions: [Gate.ActionHeader] = []
    var selectedTurns: [Gate.EnabledSite] = []
    var recordTurnSelection: ((Int) -> Void)?
    /// In an action constraint, parameter i is field i after the turn.
    var readsNext = false
    /// In an `@Invariant` about moves, `previous.name` reads stored property `name` before the move, as parameter i for
    /// field i. The model reader swaps the two states afterwards, so the claim reads like an action constraint.
    var readsPrevious = false
    var readsInitialChoices = false
    var declarationFiles: [SyntaxIdentifier: String] = [:]
    /// The requests on the model's `@Service` properties that the service answers in place, by property and name.
    var requests: [String: [String: Gate.InPlaceRequest]] = [:]
    /// The enums that can be named: the model's own and the file's.
    var enums: [String: EnumReader.Declared] = [:]
    /// A shared type with more than one visible declaration needs a diagnostic at its use.
    var ambiguousTypes: [String: [String]] = [:]
    /// Called only after resolving a type, never on a speculative name lookup.
    var recordType: ((String) -> Void)?
    /// The structs of stored properties that can be named.
    var records: [String: ModelType.Record] = [:]
    /// `typealias Name = Type` inside the model: another name for a type the subset has.
    var aliases: [String: ModelType] = [:]
    /// Closed Model arguments, keyed by their formal name in the holder.
    var receivers: [String: Member] = [:]

    func span(_ node: some SyntaxProtocol) -> SourceSpan {
        SourceSpan(
            file: declarationFiles[node.root.id] ?? file,
            utf8: node.positionAfterSkippingLeadingTrivia.utf8Offset..<node.endPositionBeforeTrailingTrivia.utf8Offset)
    }

    func refuse(_ node: some SyntaxProtocol, _ message: String) -> Refusal { Refusal(message: message, span: span(node)) }

    /// What a `@TLALibrary` function reads with: every type but `names`, the model's own nested types, which Swift
    /// does not let another declaration see.
    func hidingTypes(_ names: Set<String>) -> ExprReader {
        var view = self
        for name in names {
            view.enums[name] = nil
            view.records[name] = nil
            view.aliases[name] = nil
        }
        view.nestedRecords.subtract(names)
        return view
    }
    func refuse(_ node: some SyntaxProtocol, _ reason: Refusal.Reason) -> Refusal { Refusal(reason, span: span(node)) }

    /// The surrounding type gives context to nil, empty collections and enum cases.
    func read(_ node: ExprSyntax, _ scope: inout Scope, expecting: ModelType? = nil) throws(Refusal) -> Expr {
        // A value the statement took before it ran, such as the result of `a.removeFirst()`.
        let at = span(node)
        let value: Expr
        if let taken = scope.picked[node.id], !node.is(MacroExpansionExprSyntax.self) {
            value = taken
        } else {
            value = try bare(node, &scope, expecting: expecting)
        }
        if value.type.hasMixedRecordDomain {
            guard readsInitialChoices, value.isLiteralAlternative else {
                throw refuse(node, "Use `OneOf` records with matching keys only as literal alternatives of `#anyOf`.")
            }
        }
        // A plain value is accepted where an optional is wanted, as in Swift.
        if let expecting, case .optional(let wrapped) = expecting, value.type == wrapped {
            return try apply(.optionalSome, [value], node, at)
        }
        return value
    }

    // Keep nested constructors off the much larger stack frames for the other expression forms.
    private func bare(_ node: ExprSyntax, _ scope: inout Scope, expecting: ModelType?) throws(Refusal) -> Expr {
        if case .optional(let wrapped) = expecting, let constructor = Gate.OptionalValue(node) {
            let at = span(node)
            switch constructor {
            case .absent:
                return try malformed(node) { () throws(Expr.Malformed) in try .none(wrapped, at: at) }
            case .present(let payload):
                let value = try read(payload, &scope, expecting: wrapped)
                return try apply(.optionalSome, [value], node, at)
            case .conditional(let test, let yes, let no):
                let condition = try read(test, &scope, expecting: .bool)
                let positive = try read(yes, &scope, expecting: expecting)
                let negative = try read(no, &scope, expecting: expecting)
                return try malformed(node) { () throws(Expr.Malformed) in try .conditional(condition, positive, negative, at: at) }
            }
        }
        if let call = node.as(FunctionCallExprSyntax.self), let method = try enumMethodCall(call, &scope) { return method }
        if let call = node.as(FunctionCallExprSyntax.self) {
            // A contextual enum case such as `.second(.first(...))` cannot be
            // a library, helper or method call. Read its payload directly.
            if let member = call.calledExpression.as(MemberAccessExprSyntax.self), member.base == nil {
                var wanted = expecting
                if case .optional(let wrapped) = wanted { wanted = wrapped }
                if case .enumeration(let family) = wanted {
                    return try construct(family, member.declName.baseName.text, call, &scope)
                }
            }
            return try self.call(call, &scope, expecting: expecting)
        }
        if let tuple = node.as(TupleExprSyntax.self), tuple.elements.count == 1, let only = tuple.elements.first, only.label == nil {
            return try bare(only.expression, &scope, expecting: expecting)
        }
        if let attempt = node.as(TryExprSyntax.self), attempt.questionOrExclamationMark == nil {
            return try bare(attempt.expression, &scope, expecting: expecting)
        }
        if let access = node.as(MemberAccessExprSyntax.self) { return try member(access, &scope, expecting: expecting) }
        if let infix = node.as(InfixOperatorExprSyntax.self) { return try self.infix(infix, &scope) }
        if node.is(SwitchExprSyntax.self) || node.is(IfExprSyntax.self) {
            return try HelperReader(expressions: self).conditional(node, &scope, expecting)
        }
        return try nonCall(node, &scope, expecting: expecting)
    }

    /// Sends and whole-door refinement arguments are resolved separately. A value
    /// expression cannot extract a door, including through a local alias or subscript.
    private static func doorName(_ expression: ExprSyntax) -> String? {
        if let reference = expression.as(DeclReferenceExprSyntax.self), reference.baseName.text.hasPrefix("$") {
            return reference.baseName.text
        }
        guard let access = expression.as(MemberAccessExprSyntax.self), access.base?.trimmedDescription == "self",
              access.declName.baseName.text.hasPrefix("$") else { return nil }
        return access.declName.baseName.text
    }

    private func refuseDoorRead(_ name: String, in scope: Scope, at site: some SyntaxProtocol) throws(Refusal) {
        if scope.isDoor(name), let member = scope.linkedMember(spelled: name) {
            throw refuse(site, .linkedRead(member))
        }
    }

    private func nonCall(_ node: ExprSyntax, _ scope: inout Scope, expecting: ModelType?) throws(Refusal) -> Expr {
        let at = span(node)
        if let literal = node.as(IntegerLiteralExprSyntax.self) {
            guard let value = Int(literal.literal.text.filter { $0 != "_" }) else {
                throw refuse(node, "This integer literal is not in the subset; write it in decimal.")
            }
            return .int(value, at: at)
        }
        if let literal = node.as(BooleanLiteralExprSyntax.self) { return .bool(literal.literal.tokenKind == .keyword(.true), at: at) }
        if let literal = node.as(StringLiteralExprSyntax.self) {
            guard let text = literal.modelStringValue else {
                throw refuse(node, "A string with interpolation is not in the subset.")
            }
            return .string(text, at: at)
        }
        if node.is(NilLiteralExprSyntax.self) {
            guard case .optional(let wrapped) = expecting else {
                throw refuse(node, "`nil` needs a place that says which optional it is, such as a typed property or a comparison.")
            }
            return try malformed(node) { () throws(Expr.Malformed) in try .none(wrapped, at: at) }
        }
        if let reference = node.as(DeclReferenceExprSyntax.self) {
            let name = reference.baseName.text
            try refuseDoorRead(name, in: scope, at: reference)
            guard let value = scope.reference(name, at: at) else {
                if name == Gate.previous {
                    throw refuse(node, readsPrevious ? "Read a stored state property through `previous`, as `previous.name`."
                        : Gate.previousOnlyInChecks)
                }
                if Name.unescaped(name) == "isIdle", scope.pendingDeliveryQueues != nil {
                    return try idleOnWires(node, &scope)
                }
                if ["pendingDeliveries", "isIdle"].contains(Name.unescaped(name)) {
                    throw refuse(node, Self.pendingDeliveryForm)
                }
                if name == Self.lastOutputs, let (field, type) = scope.outputs {
                    guard readsArrival else { throw refuse(node, .lastOutputsOutsideInvariant) }
                    return .field(field, type, at: at)
                }
                if ["position", "positionDomain"].contains(name), let read = Self.processPositions(scope) {
                    let keys = name == "positionDomain" ? " For a family's members, read `position.<process>.keys`." : ""
                    throw refuse(node, "This model has several processes. Read the position of one of them: \(read).\(keys)")
                }
                if namesModel(node, scope) {
                    throw refuse(node, .checked(.modelFunctionCall, "Call the model's own functions through `Self`, as `Self.name(...)`."))
                }
                if let member = scope.linkedMember(spelled: name) { throw refuse(node, .linkedRead(member)) }
                if name == "self" { throw refuse(node, .selfAsValue) }
                var refusal = refuse(node, .unknownName(name))
                // A sibling can declare the type before a dot, but no file gives a model a bare name.
                if reference.parent?.as(MemberAccessExprSyntax.self)?.base?.id != reference.id {
                    refusal.evidence = .missingName
                } else {
                    refusal.evidence = .targetName
                }
                throw refusal
            }
            return value
        }
        if let literal = node.as(ArrayExprSyntax.self) { return try self.literal(literal, &scope, expecting: expecting) }
        if let literal = node.as(DictionaryExprSyntax.self) { return try self.literal(literal, &scope, expecting: expecting) }
        if let prefix = node.as(PrefixOperatorExprSyntax.self) {
            guard let op = Subset.prefix[prefix.operator.text] else {
                throw refuse(prefix.operator, "The operator `\(prefix.operator.text)` is not in the subset.")
            }
            // Swift accepts Int.min as one negative literal. Its magnitude alone does not fit in Int.
            if op == .intNegate, let digits = prefix.expression.as(IntegerLiteralExprSyntax.self),
               UInt(digits.literal.text.filter { $0 != "_" }) == Int.min.magnitude {
                return .int(Int.min, at: at)
            }
            return try apply(op, [try read(prefix.expression, &scope)], node, at)
        }
        if let unwrap = node.as(ForceUnwrapExprSyntax.self) {
            // `d[k]!` is the value for the key, which must be there. It is its own operation, so
            // no `nil` is made only to be unwrapped.
            if let index = unwrap.expression.as(SubscriptCallExprSyntax.self), index.arguments.count == 1, let only = index.arguments.first {
                let base = try read(index.calledExpression, &scope)
                if case .dictionary(let key, _) = base.type {
                    return try apply(.dictValue, [base, try read(only.expression, &scope, expecting: key)], node, at)
                }
            }
            // `xs.first!` and `xs.last!` are the element at that end, which must be there.
            if let access = unwrap.expression.as(MemberAccessExprSyntax.self), let base = access.base,
                ["first", "last"].contains(access.declName.baseName.text),
                !["self", "Self"].contains(base.trimmedDescription), !namesModel(base, scope) {
                let receiver = try read(base, &scope)
                if case .array = receiver.type {
                    let last = try apply(.intSubtract, [try apply(.arrayCount, [receiver], node, at), .int(1, at: at)], node, at)
                    return try apply(.arraySubscript, [receiver, access.declName.baseName.text == "first" ? .int(0, at: at) : last], node, at)
                }
            }
            // `s.min()!` and `s.max()!` are the least and greatest member, which must be there.
            if let call = unwrap.expression.as(FunctionCallExprSyntax.self), let (op, members) = try extreme(call, &scope) {
                return try apply(op, [members], node, at)
            }
            return try apply(.optionalUnwrap, [try read(unwrap.expression, &scope)], node, at)
        }
        if let ternary = node.as(TernaryExprSyntax.self) {
            let condition = try read(ternary.condition, &scope, expecting: .bool)
            let yes: Expr, no: Expr
            if expecting == nil, ternary.thenExpression.as(ArrayExprSyntax.self)?.elements.isEmpty == true {
                no = try read(ternary.elseExpression, &scope)
                yes = try read(ternary.thenExpression, &scope, expecting: no.type)
            } else {
                yes = try read(ternary.thenExpression, &scope, expecting: expecting)
                no = try read(ternary.elseExpression, &scope, expecting: yes.type)
            }
            return try malformed(node) { () throws(Expr.Malformed) in try .conditional(condition, yes, no, at: at) }
        }
        if let index = node.as(SubscriptCallExprSyntax.self) {
            let base = try read(index.calledExpression, &scope)
            if case .dictionary(let key, let value) = base.type, let first = index.arguments.first, first.label == nil {
                let wanted = try read(first.expression, &scope, expecting: key)
                if index.arguments.count == 1 { return try apply(.dictLookup, [base, wanted], node, at) }
                if index.arguments.count == 2, let other = index.arguments.last, other.label?.text == "default" {
                    return try apply(.dictValueOrDefault, [base, wanted, try read(other.expression, &scope, expecting: value)], node, at)
                }
            }
            guard index.arguments.count == 1, let only = index.arguments.first, only.label == nil else {
                throw refuse(node, "A subscript takes one index here.")
            }
            if case .totalMap(let key, _) = base.type {
                return try apply(.dictValue, [base, try read(only.expression, &scope, expecting: key)], node, at)
            }
            guard case .array = base.type else { throw refuse(node, "Only an array is subscripted in the subset; this is \(base.type).") }
            return try apply(.arraySubscript, [base, try read(only.expression, &scope, expecting: .int)], node, at)
        }
        if let macro = node.as(MacroExpansionExprSyntax.self) { return try self.macro(macro, &scope) }
        throw refuse(node, "This kind of expression is not in the subset.")
    }

    /// `[a, b]`. The place decides whether it is a set or an array; with no word from the
    /// place it is an array, as in Swift.
    private func literal(_ node: ArrayExprSyntax, _ scope: inout Scope, expecting: ModelType?) throws(Refusal) -> Expr {
        var wanted = expecting
        if case .optional(let wrapped) = expecting { wanted = wrapped }
        var isSet = false
        var element: ModelType?
        switch wanted {
        case .set(let inner): (isSet, element) = (true, inner)
        case .array(let inner): element = inner
        default: break
        }
        var elements: [Expr] = []
        for item in node.elements {
            let read = try read(item.expression, &scope, expecting: element)
            if element == nil { element = read.type }
            elements.append(read)
        }
        guard let element else { throw refuse(node, "An empty literal needs a place that says its type, such as a typed property.") }
        let at = span(node)
        return try malformed(node) { () throws(Expr.Malformed) in
            try isSet ? .setLiteral(elements, of: element, at: at) : .arrayLiteral(elements, of: element, at: at)
        }
    }

    /// `[k: v]` and `[:]`.
    private func literal(_ node: DictionaryExprSyntax, _ scope: inout Scope, expecting: ModelType?) throws(Refusal) -> Expr {
        var key: ModelType?, value: ModelType?
        var wanted = expecting
        if case .optional(let wrapped) = expecting { wanted = wrapped }
        if case .dictionary(let wantedKey, let wantedValue) = wanted { (key, value) = (wantedKey, wantedValue) }
        var pairs: [(key: Expr, value: Expr)] = []
        if case .elements(let elements) = node.content {
            for element in elements {
                let readKey = try read(element.key, &scope, expecting: key)
                let readValue = try read(element.value, &scope, expecting: value)
                if key == nil { (key, value) = (readKey.type, readValue.type) }
                if readKey.isLiteralValue, pairs.contains(where: { $0.key.kind == readKey.kind }) {
                    throw refuse(element.key, "This key is in the literal twice; Swift stops the program there.")
                }
                pairs.append((readKey, readValue))
            }
        }
        guard let key, let value else { throw refuse(node, "An empty literal needs a place that says its type, such as a typed property.") }
        let at = span(node)
        return try malformed(node) { () throws(Expr.Malformed) in try .dictionaryLiteral(pairs, key: key, value: value, at: at) }
    }

    private func enumCase(_ declared: ModelType.Enumeration, _ name: String, _ node: some SyntaxProtocol) throws(Refusal) -> Expr {
        guard let index = declared.emptyCaseIndex(named: name) else {
            if name == "all", declared.recursive { throw refuse(node, .recursiveDomain(declared.name)) }
            throw refuse(node, "`\(declared.name)` has no case `\(name)`.")
        }
        let at = span(node)
        return try malformed(node) { () throws(Expr.Malformed) in try .enumCase(declared, index, at: at) }
    }

    struct Output {
        let field: FieldID
        let list: Expr
        let value: Expr
    }

    func output(_ call: FunctionCallExprSyntax, _ scope: inout Scope) throws(Refusal) -> Output? {
        let at = span(call)
        guard let member = call.calledExpression.as(MemberAccessExprSyntax.self),
            member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "outputs",
            scope.reference("outputs", at: at) == nil,
            let (field, type) = scope.outputs, case .array(.enumeration(let family)) = type else { return nil }
        return Output(field: field, list: .field(field, type, at: at),
            value: try construct(family, member.declName.baseName.text, call, &scope))
    }

    private func construct(_ family: ModelType.Enumeration, _ name: String, _ call: FunctionCallExprSyntax,
                           _ scope: inout Scope) throws(Refusal) -> Expr {
        let labels = call.arguments.enumerated().map { $0.element.label.map { Name.unescaped($0.text) } ?? "value\($0.offset)" }
        guard let index = family.cases.firstIndex(where: {
            Name.unescaped($0.name) == Name.unescaped(name) && $0.fields.map { Name.unescaped($0.name) } == labels
        }),
            call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty else {
            throw refuse(call, "Check the case and arguments of \(family.name).\(name).")
        }
        var values: [Expr] = []
        for (field, argument) in zip(family.payload(index), call.arguments) {
            let value = try read(argument.expression, &scope, expecting: field.type)
            guard value.type == field.type else {
                throw refuse(argument.expression, "\(field.name) needs \(field.type), got \(value.type).")
            }
            values.append(value)
        }
        return try malformed(call) { () throws(Expr.Malformed) in try .enumCase(family, index, values: values, at: span(call)) }
    }

    /// What the move into a state said, in order, which only the checker knows: `lastOutputs == [.sent]`.
    static let lastOutputs = "lastOutputs"

    private static let pendingDeliveryForm = Refusal.Reason.wireObservation

    private func pendingDeliveryReceiver(_ base: ExprSyntax, scope: Scope) -> Bool {
        if let reference = base.as(DeclReferenceExprSyntax.self), Name.unescaped(reference.baseName.text) == "pendingDeliveries" {
            return scope.reference("pendingDeliveries", at: span(base)) == nil
                && scope.reference(reference.baseName.text, at: span(base)) == nil
        }
        guard let member = base.as(MemberAccessExprSyntax.self), Name.unescaped(member.declName.baseName.text) == "pendingDeliveries",
              member.base?.as(DeclReferenceExprSyntax.self)?.baseName.tokenKind == .keyword(.self) else { return false }
        return scope.member("pendingDeliveries", at: span(base)) == nil
            && scope.member(member.declName.baseName.text, at: span(base)) == nil
    }

    private func idleOnWires(_ node: some SyntaxProtocol, _ scope: inout Scope) throws(Refusal) -> Expr {
        guard let turns = scope.idleTurns, let wires = scope.pendingDeliveryQueues else {
            throw refuse(node, "Checking isIdle here also requires the enabled process turns or nested queues.")
        }
        let at = span(node)
        var idle = Expr.bool(true, at: at)
        for wire in wires {
            let count = try deliveryLength(wire.field, node, &scope)
            let empty = try apply(.equal, [count, .int(0, at: at)], node, at)
            idle = try apply(.and, [idle, empty], node, at)
        }
        // An empty wire cannot rule out work local to a linked actor. Its
        // offered turn is independent of the enclosing outbox reservation.
        scope.readsIdle = true
        for turn in turns {
            let disabled = try apply(.not, [.memberEnabled(turn, [], at: at)], node, at)
            idle = try apply(.and, [idle, disabled], node, at)
        }
        return idle
    }

    /// Length of one physical FIFO, or the sum across its live copies.
    private func deliveryLength(_ field: FieldID, _ access: some SyntaxProtocol, _ scope: inout Scope) throws(Refusal) -> Expr {
        let at = span(access)
        guard scope.fields.indices.contains(field.index) else {
            throw refuse(access, "The checked wire is not in scope.")
        }
        let queue = Expr.field(field, scope.fields[field.index].type, at: at)
        switch queue.type {
        case .array:
            return try apply(.arrayCount, [queue], access, at)
        case .dictionary(let key, .array(_)):
            // A map of counts over the same live keys, so equal-sized
            // queues belonging to different copies contribute separately.
            let keys = try apply(.dictKeys, [queue], access, at)
            let id = scope.block { $0.bind("deliveryCopy", key, at: at) }
            let list = try apply(.dictValue, [queue, .local(id, key, at: at)], access, at)
            let count = try apply(.arrayCount, [list], access, at)
            let counts = try malformed(access) { () throws(Expr.Malformed) in
                try .dictionaryFrom(id, over: keys, value: count, at: at)
            }
            return try apply(.mapSum, [counts, keys], access, at)
        default:
            throw refuse(access, "The checked wire has no message queue.")
        }
    }

    private func pendingDeliveryObservation(_ access: MemberAccessExprSyntax, scope: inout Scope) throws(Refusal) -> Expr {
        let name = Name.unescaped(access.declName.baseName.text)
        guard ["count", "isEmpty"].contains(name), let wires = scope.pendingDeliveryQueues, let first = wires.first else {
            throw refuse(access, Self.pendingDeliveryForm)
        }
        let at = span(access)
        var total = try deliveryLength(first.field, access, &scope)
        for wire in wires.dropFirst() {
            let count = try deliveryLength(wire.field, access, &scope)
            total = try apply(.intAdd, [total, count], access, at)
        }
        return name == "count" ? total : try apply(.equal, [total, .int(0, at: at)], access, at)
    }

    /// One copy door has one delivery tag carrying the copy id. Multiple messages
    /// at the same address have the same Delivery, so one witness per nonempty FIFO suffices.
    private func pendingCopyContains(
        _ closure: ClosureExprSyntax, _ call: FunctionCallExprSyntax, _ scope: inout Scope
    ) throws(Refusal) -> Expr {
        guard let wires = scope.pendingDeliveryQueues, wires.count == 1, let wire = wires.first,
              scope.fields.indices.contains(wire.field.index),
              case .dictionary(let key, .array(_)) = scope.fields[wire.field.index].type else {
            throw refuse(call, "A `pendingDeliveries.contains` predicate needs a single linked-copy queue.")
        }
        let at = span(call)
        let queues = Expr.field(wire.field, scope.fields[wire.field.index].type, at: at)
        let keys = try apply(.dictKeys, [queues], call, at)
        let copy = scope.block { $0.bind("deliveryCopy", key, at: at) }
        let address = Expr.local(copy, key, at: at)
        let list = try apply(.dictValue, [queues, address], call, at)
        let count = try apply(.arrayCount, [list], call, at)
        let nonempty = try apply(.intLess, [.int(0, at: at), count], call, at)

        let tag = wire.route.deliveryCase
        let delivery = ModelType.Enumeration(name: "Delivery", cases: [
            .init(name: tag, text: tag, fields: [.init(name: "value0", type: key)])
        ])
        let parameter = try closureParameter(closure)
        return try scope.block { (inner: inout Scope) throws(Refusal) -> Expr in
            let id = inner.bind(parameter, .enumeration(delivery), at: span(closure))
            let predicate = try HelperReader(expressions: self).value(of: closure.statements, &inner, giving: .bool, at: closure)
            return try malformed(call) { () throws(Expr.Malformed) in
                let event = try Expr.enumCase(delivery, 0, values: [address], at: at)
                let matches = Expr.binding(id, value: event, body: predicate, at: at)
                let condition = try Expr.apply(.and, [nonempty, matches], at: at)
                return try .quantified(.containsWhere, copy, over: keys, body: condition, at: at)
            }
        }
    }

    /// A tag identifies an actual endpoint of this owner, not a payload enum or a member's state.
    private func deliveryIndex(_ value: ExprSyntax, in wires: [Holding.Wire], _ scope: Scope) throws(Refusal) -> Int {
        guard let tag = value.as(MemberAccessExprSyntax.self), tag.base == nil, tag.declName.argumentNames == nil else {
            throw refuse(value, "Name a pending delivery by its case without a copy id, such as `.serviceOutput`.")
        }
        let name = Name.unescaped(tag.declName.baseName.text)
        let matches = wires.indices.filter { wires[$0].route.deliveryCase == name }
        guard matches.count == 1, let index = matches.first else {
            throw refuse(tag, "`.\(name)` must name exactly one of this model's wires.")
        }
        let field = wires[index].field
        guard scope.fields.indices.contains(field.index), case .array = scope.fields[field.index].type else {
            throw refuse(tag, "A delivery case for a linked copy carries an id. Read `pendingDeliveries.count` across copies.")
        }
        return index
    }

    /// Every element of one concrete queue has the same Delivery case.
    private func pendingDeliveryCount(
        _ closure: ClosureExprSyntax, _ access: MemberAccessExprSyntax, _ scope: inout Scope
    ) throws(Refusal) -> Expr {
        let argument = try closureParameter(closure)
        guard let wires = scope.pendingDeliveryQueues, !wires.isEmpty else { throw refuse(access, Self.pendingDeliveryForm) }
        guard closure.statements.count == 1, let comparison = closure.statements.first?.item.as(InfixOperatorExprSyntax.self),
              comparison.operator.as(BinaryOperatorExprSyntax.self)?.operator.text == "==",
              let parameter = comparison.leftOperand.as(DeclReferenceExprSyntax.self), parameter.argumentNames == nil,
              parameter.baseName.text == argument, argument != "_" else {
            throw refuse(closure, "Count a pending delivery with `pendingDeliveries.filter { $0 == .serviceOutput }.count`.")
        }
        let index = try deliveryIndex(comparison.rightOperand, in: wires, scope)
        return try deliveryLength(wires[index].field, access, &scope)
    }

    /// Delivery drops the payload, so a literal is an ordered run of identical
    /// cases per queue. Check every length, including zero on omitted wires.
    private func pendingDeliveryOrder(_ list: ArrayExprSyntax, _ scope: inout Scope) throws(Refusal) -> Expr {
        guard let wires = scope.pendingDeliveryQueues, !wires.isEmpty, !list.elements.isEmpty else {
            throw refuse(list, Self.pendingDeliveryForm)
        }
        var counts = Array(repeating: 0, count: wires.count)
        var previous = 0, ordered = true
        for item in list.elements {
            let index = try deliveryIndex(item.expression, in: wires, scope)
            if index < previous { ordered = false }
            previous = index
            counts[index] += 1
        }
        let at = span(list)
        guard ordered else { return .bool(false, at: at) }
        var matches: Expr?
        for (wire, count) in zip(wires, counts) {
            let length = try deliveryLength(wire.field, list, &scope)
            let equal = try apply(.equal, [length, .int(count, at: at)], list, at)
            if let prior = matches {
                matches = try apply(.and, [prior, equal], list, at)
            } else {
                matches = equal
            }
        }
        guard let matches else { throw refuse(list, Self.pendingDeliveryForm) }
        return matches
    }

    /// With several processes, `position.coordinator` is where the process `coordinator` waits.
    private func processPosition(_ base: ExprSyntax, _ name: String, _ scope: Scope) -> (FieldID, ModelType)? {
        var reference = base.as(DeclReferenceExprSyntax.self)
        if let access = base.as(MemberAccessExprSyntax.self), access.base?.trimmedDescription == "self" { reference = access.declName }
        guard let reference, reference.baseName.text == "position", reference.argumentNames == nil,
              base.is(MemberAccessExprSyntax.self) || scope.reference("position", at: span(base)) == nil else { return nil }
        return scope.field("position.\(name)")
    }

    /// The positions a claim can read in a model with several processes, as written: `position.a`, `position.b`.
    static func processPositions(_ scope: Scope) -> String? {
        let names = scope.fields.map(\.name).filter { $0.hasPrefix("position.") }.map { "`\($0)`" }
        return names.isEmpty ? nil : names.joined(separator: ", ")
    }

    /// The model's own type name, where nothing closer has that name: `Inventory.delivery` is `Self.delivery`.
    /// A library's functions are not the model's, so its name says nothing there.
    private func namesModel(_ node: ExprSyntax, _ scope: Scope) -> Bool {
        guard scope.library == nil, let name = node.as(DeclReferenceExprSyntax.self)?.baseName.text, name == modelName else { return false }
        return scope.reference(name, at: span(node)) == nil
    }

    /// Only resolve a carried setting or public getter through its actual member.
    /// A local shadows the member unless the base is explicit self.
    private func memberObservation(_ base: ExprSyntax, _ name: String, _ scope: Scope, at: SourceSpan) -> Expr? {
        var handle = base
        var explicitSelf = false
        var route = [name]
        while let access = handle.as(MemberAccessExprSyntax.self), let parent = access.base,
              access.declName.argumentNames == nil {
            if parent.as(DeclReferenceExprSyntax.self)?.baseName.tokenKind == .keyword(.self) {
                explicitSelf = true
                handle = ExprSyntax(DeclReferenceExprSyntax(baseName: access.declName.baseName))
                break
            }
            route.append(access.declName.baseName.text)
            handle = parent
        }
        guard let reference = handle.as(DeclReferenceExprSyntax.self), reference.argumentNames == nil,
              let root = explicitSelf ? scope.member(reference.baseName.text, at: at) : scope.reference(reference.baseName.text, at: at),
              case .field = root.kind else { return nil }
        // Only traverse stored records visible on this value. A linked member's
        // hidden door and a same-named local must never become setting paths.
        var type = root.type
        for property in route.reversed().dropLast() {
            guard case .record(let record) = type,
                  let field = record.fields.first(where: { $0.name == property }) else { return nil }
            type = field.type
        }
        let path = ([reference.baseName.text] + route.reversed()).joined(separator: ".")
        guard let value = scope.member(path, at: at) else { return nil }
        switch value.kind {
        case .constant, .setting: return value
        case .call(let id, _) where scope.ownedProperties.contains(id): return value
        default: return nil
        }
    }

    private func member(_ access: MemberAccessExprSyntax, _ scope: inout Scope, expecting: ModelType?) throws(Refusal) -> Expr {
        let name = access.declName.baseName.text
        if name == "toHolder", let bound = try outputPlan(access, scope: &scope) { return bound }
        if readsNext, access.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "next" {
            guard let (field, type) = scope.field(name) else {
                throw refuse(access, .nextReadsStoredProperty)
            }
            return .parameter(ParameterID(field.index), type, at: span(access))
        }
        if Gate.explicitPrevious(access.base) || (access.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == Gate.previous
            && scope.reference(Gate.previous, at: span(access)) == nil) {
            guard readsPrevious else { throw refuse(access, Gate.previousOnlyInChecks) }
            guard let (field, type) = scope.field(name) else {
                throw refuse(access, "Read a stored state property through `previous`.")
            }
            return .parameter(ParameterID(field.index), type, at: span(access))
        }
        if name == "wasOnlyRequest", access.base?.is(FunctionCallExprSyntax.self) == true {
            throw refuse(access, "`outputs.name(...).wasOnlyRequest` is gone. Read what the move into this state said "
                + "as `lastOutputs`, in an @Invariant: `lastOutputs == [.name(...)]`.")
        }
        guard let base = access.base else {
            // `.name`: the place says which enum.
            var wanted = expecting
            if case .optional(let wrapped) = expecting { wanted = wrapped }
            guard case .enumeration(let declared) = wanted else {
                throw refuse(access, "`.\(name)` needs a place that says which enum it belongs to; write `Type.\(name)`.")
            }
            return try enumCase(declared, name, access)
        }
        if pendingDeliveryReceiver(base, scope: scope) {
            return try pendingDeliveryObservation(access, scope: &scope)
        }
        if let owner = base.as(DeclReferenceExprSyntax.self), owner.baseName.text == "Int",
            scope.reference("Int", at: span(base)) == nil, enums["Int"] == nil, aliases["Int"] == nil, records["Int"] == nil {
            if name == "max" { return .int(Int.max, at: span(access)) }
            if name == "min" { return .int(Int.min, at: span(access)) }
        }
        if let owner = base.as(DeclReferenceExprSyntax.self), let found = enums[owner.baseName.text],
            scope.reference(owner.baseName.text, at: span(owner)) == nil {
            recordType?(owner.baseName.text)
            if name == "all", found.isFiniteDomain { throw refuse(access, "Write `\(owner.baseName.text).allCases`.") }
            if name == "allCases" {
                guard found.isCaseIterable else { throw refuse(access, "`\(found.type.name)` is not `CaseIterable`.") }
                return .allCases(found.type, at: span(access))
            }
            return try enumCase(found.type, name, access)
        }
        if let owner = base.as(DeclReferenceExprSyntax.self), ["self", "Self"].contains(owner.baseName.text) || namesModel(base, scope) {
            try refuseDoorRead(name, in: scope, at: access)
            guard let value = scope.member(name, at: span(access)) else {
                if Name.unescaped(name) == "isIdle", scope.pendingDeliveryQueues != nil {
                    return try idleOnWires(access, &scope)
                }
                if Name.unescaped(name) == "pendingDeliveries" { throw refuse(access, Self.pendingDeliveryForm) }
                if let member = scope.linkedMember(spelled: name) { throw refuse(access, .linkedRead(member)) }
                throw refuse(access, "`\(name)` is not a property of this model.")
            }
            return value
        }
        if let process = processPosition(base, name, scope) { return .field(process.0, process.1, at: span(access)) }
        if base.trimmedDescription == "position" || base.trimmedDescription == "self.position",
           scope.reference("position", at: span(base)) == nil, let read = Self.processPositions(scope) {
            throw refuse(access, "This model has no process named `\(name)`. Read one of \(read).")
        }
        if let value = memberObservation(base, name, scope, at: span(access)) { return value }
        if let owner = base.as(DeclReferenceExprSyntax.self), scope.reference(owner.baseName.text, at: span(owner)) == nil,
            let value = scope.member("\(owner.baseName.text).\(name)", at: span(access)), case .constant = value.kind {
            return value
        }
        if name == "count", let filter = base.as(FunctionCallExprSyntax.self), filter.arguments.isEmpty,
            filter.additionalTrailingClosures.isEmpty, let closure = filter.trailingClosure,
            let named = filter.calledExpression.as(MemberAccessExprSyntax.self), named.declName.baseName.text == "filter",
            let valuesNode = named.base {
            if pendingDeliveryReceiver(valuesNode, scope: scope) {
                return try pendingDeliveryCount(closure, access, &scope)
            }
            if let counted = try countedValues(valuesNode, closure, &scope, whole: access) { return counted }
        }
        var value = try read(base, &scope)
        if case .enumeration(let family) = value.type,
           let index = scope.helpers.firstIndex(where: {
               $0.name == "\(family.name).\(name)" && $0.labels == nil && $0.types == [value.type]
           }) {
            return .call(HelperID(index), [value], result: scope.helpers[index].result, at: span(access))
        }
        if name == "rawValue", case .enumeration(let family) = value.type {
            let at = span(access)
            let literals = family.cases.compactMap { item -> Expr? in
                if case .integer(let number) = item.encoding { return .int(number, at: at) }
                return item.rawValue.map { .string($0, at: at) }
            }
            guard literals.count == family.cases.count, let fallback = literals.last else {
                throw refuse(access, "Only a raw-value enum has a `rawValue`.")
            }
            return try malformed(access) { () throws(Expr.Malformed) in
                // Test even a singleton so a trap in the receiver stays visible.
                var raw = fallback
                for index in literals.indices.reversed() {
                    raw = try .conditional(.isCase(value, index, at: at), literals[index], raw, at: at)
                }
                return raw
            }
        }
        if case .enumeration(let family) = value.type, family.isUnion, ["firstValue", "secondValue"].contains(name) {
            let at = span(access)
            let index = name == "firstValue" ? 0 : 1
            return try malformed(access) { () throws(Expr.Malformed) in
                let matches = try Expr.isCase(value, index, at: at)
                let payload = try Expr.caseField(value, index, 0, at: at)
                return try .conditional(matches, .apply(.optionalSome, [payload], at: at), .none(payload.type, at: at), at: at)
            }
        }
        if case .range = value.type {
            let at = span(access)
            if name == "lowerBound" { return try apply(.lowerBound, [value], access, at) }
            if name == "upperBound" { return try apply(.upperBound, [value], access, at) }
            if ["count", "isEmpty"].contains(name) { value = try apply(.rangeMembers, [value], access, at) }
            if ["first", "last"].contains(name) { value = try apply(.rangeArray, [value], access, at) }
        }
        if case .record(let declared) = value.type {
            guard let index = declared.fields.firstIndex(where: { $0.name == Name.unescaped(name) }) else {
                throw refuse(access.declName, "`\(declared.name)` has no stored property `\(name)`.")
            }
            let at = span(access)
            return try malformed(access) { () throws(Expr.Malformed) in try .recordField(value, index, at: at) }
        }
        if case .array(let element) = value.type, ["isEmpty", "first", "last"].contains(name) {
            let at = span(access)
            let count = try apply(.arrayCount, [value], access, at)
            let empty = try apply(.equal, [count, .int(0, at: at)], access, at)
            if name == "isEmpty" { return empty }
            // `.first` and `.last` are `nil` for an empty array.
            guard !element.isOptional else { throw refuse(access.declName, "`.\(name)` of an array of optionals is not in the subset.") }
            let index = name == "first" ? Expr.int(0, at: at) : try apply(.intSubtract, [count, .int(1, at: at)], access, at)
            let held = try apply(.optionalSome, [try apply(.arraySubscript, [value, index], access, at)], access, at)
            return try malformed(access) { () throws(Expr.Malformed) in try .conditional(empty, try .none(element, at: at), held, at: at) }
        }
        // `xs.indices`: the positions in order.
        if case .array = value.type, name == "indices" {
            let at = span(access)
            return try apply(.halfOpenRange, [.int(0, at: at), try apply(.arrayCount, [value], access, at)], access, at)
        }
        if name == "first", let kind = value.type.unorderedKind { throw refuse(access.declName, .unorderedFirst(kind: kind)) }
        guard let op = Subset.property(name, on: value.type) else {
            throw refuse(access.declName, "`.\(name)` on \(value.type) is not in the subset.")
        }
        return try apply(op, [value], access, span(access))
    }

    private func infix(_ node: InfixOperatorExprSyntax, _ scope: inout Scope) throws(Refusal) -> Expr {
        guard let token = node.operator.as(BinaryOperatorExprSyntax.self)?.operator else {
            throw refuse(node.operator, "An assignment is a statement here, not a value.")
        }
        let at = span(node)
        if token.text == "==", let entries = node.rightOperand.as(ArrayExprSyntax.self),
           pendingDeliveryReceiver(node.leftOperand, scope: scope) {
            return try pendingDeliveryOrder(entries, &scope)
        }
        // `x == nil` and `x != nil` ask whether an optional holds a value.
        if ["==", "!="].contains(token.text), node.rightOperand.is(NilLiteralExprSyntax.self) {
            // The owner knows which ids exist. Do not expose the optional member
            // as a value that could be unwrapped, bound to a local or projected.
            let optional: Expr
            if let index = node.leftOperand.as(SubscriptCallExprSyntax.self),
               index.arguments.count == 1, let argument = index.arguments.first, argument.label == nil,
               let name = Self.doorName(index.calledExpression), scope.isDoor(name),
               let base = scope.member(name, at: span(index.calledExpression)), case .dictionary(let key, _) = base.type {
                let id = try read(argument.expression, &scope, expecting: key)
                optional = try apply(.dictLookup, [base, id], index, span(index))
            } else {
                optional = try read(node.leftOperand, &scope)
            }
            let empty = try apply(.optionalIsNil, [optional], node, at)
            return token.text == "==" ? empty : try apply(.not, [empty], node, at)
        }
        // `list.min() ?? 0` is how Swift unwraps, but the subset has no `??`. Name the form it has.
        if token.text == "??", let call = node.leftOperand.as(FunctionCallExprSyntax.self), call.arguments.isEmpty,
           call.trailingClosure == nil, let member = call.calledExpression.as(MemberAccessExprSyntax.self),
           ["min", "max"].contains(member.declName.baseName.text) {
            let name = member.declName.baseName.text
            throw refuse(call, "`\(name)()` gives an Optional, which a model value cannot be. Write `\(call.trimmedDescription)!`.")
        }
        guard let candidates = Subset.infix[token.text] else { throw refuse(token, "The operator `\(token.text)` is not in the subset.") }
        // Each side may need the other to say its type (`.red == light`, `x == []`).
        var left: Expr
        let right: Expr
        if Self.needsContext(node.leftOperand) {
            right = try read(node.rightOperand, &scope)
            left = try read(node.leftOperand, &scope, expecting: right.type)
        } else {
            left = try read(node.leftOperand, &scope)
            right = try read(node.rightOperand, &scope, expecting: left.type)
        }
        // A right-hand optional can supply context after the left operand
        // has already been checked. Promote its value once, as read(_:_:expecting:) does.
        if ["==", "!="].contains(token.text), case .optional(let payload) = right.type,
           payload == left.type {
            left = try apply(.optionalSome, [left], node.leftOperand, span(node.leftOperand))
        }
        for op in candidates where op.resultType(for: [left.type, right.type]) != nil {
            return try apply(op, [left, right], node, at)
        }
        throw refuse(token, "`\(token.text)` does not take \(left.type) and \(right.type) in the subset.")
    }

    /// A literal or an implicit member has no type of its own.
    private static func needsContext(_ node: ExprSyntax) -> Bool {
        if node.is(ArrayExprSyntax.self) || node.is(DictionaryExprSyntax.self) || node.is(NilLiteralExprSyntax.self) { return true }
        if let access = node.as(MemberAccessExprSyntax.self) { return access.base == nil }
        return false
    }

    /// Resolve a helper first by argument labels, then by the types of its arguments.
    /// A failed candidate's closure bindings must not enter the selected call's scope.
    /// `value.method(args)` where `value` is an enum with that method: the helper takes the value first, as `self`.
    func enumMethodCall(_ call: FunctionCallExprSyntax, _ scope: inout Scope) throws(Refusal) -> Expr? {
        guard let access = call.calledExpression.as(MemberAccessExprSyntax.self), let base = access.base, call.trailingClosure == nil,
              !["self", "Self"].contains(base.trimmedDescription),
              base.as(DeclReferenceExprSyntax.self).map({ scope.reference($0.baseName.text, at: span($0)) != nil }) ?? true
        else { return nil }
        // Only a name some enum declares as a method: reading the receiver for any other call could count as a
        // use of the target's declarations.
        let suffix = "." + access.declName.baseName.text
        guard scope.helpers.contains(where: { $0.name.hasSuffix(suffix) && $0.labels != nil }) else { return nil }
        var trial = scope
        guard let value = try? read(base, &trial), case .enumeration(let family) = value.type else { return nil }
        let labels = call.arguments.map { $0.label?.text }
        let candidates = scope.functions("\(family.name).\(access.declName.baseName.text)")
            .filter { $0.1.labels == labels && $0.1.types.first == value.type && $0.1.types.count == labels.count + 1 }
        guard candidates.count == 1, let (id, helper) = candidates.first else { return nil }
        scope = trial
        var arguments = [value]
        for (argument, type) in zip(call.arguments, helper.types.dropFirst()) {
            let read = try read(argument.expression, &scope, expecting: type)
            guard read.type == type else {
                throw refuse(argument, .checked(.argumentType, "`\(access.declName.baseName.text)` takes \(type) here, not \(read.type)."))
            }
            arguments.append(read)
        }
        return .call(id, arguments, result: helper.result, at: span(call))
    }

    private func helperCall(_ name: String, _ call: FunctionCallExprSyntax, _ scope: inout Scope) throws(Refusal) -> Expr {
        let functions = scope.functions(name, membersOnly: call.calledExpression.is(MemberAccessExprSyntax.self))
        if scope.library == nil || name.contains("."), let template = scope.specializations.templates[name],
            call.calledExpression.is(MemberAccessExprSyntax.self)
                || (scope.forwarded[name] == nil && !scope.localFunctions.contains(where: { $0.function.name == name })) {
            guard functions.isEmpty else { throw refuse(call, "Give each generic helper its own name.") }
            return try specialize(template, name: name, at: call, scope: &scope)
        }
        guard !functions.isEmpty, call.trailingClosure == nil else {
            throw refuse(call.calledExpression, .unknownFunction(name))
        }
        let labels = call.arguments.map { $0.label?.text }
        let candidates = functions.filter { $0.1.labels == labels }
        if candidates.isEmpty, functions.count == 1, let expected = functions[0].1.labels {
            throw refuse(call, "`\(name)` is called as `\(name)(\(expected.map { "\($0 ?? "_"):" }.joined()))`.")
        }
        func resolve(_ id: HelperID, _ helper: Scope.Helper, _ scope: inout Scope) throws(Refusal) -> Expr {
            var arguments: [Expr] = []
            for (argument, type) in zip(call.arguments, helper.types) {
                let read = try read(argument.expression, &scope, expecting: type)
                guard read.type == type else { throw refuse(argument, .checked(.argumentType, "`\(name)` takes \(type) here, not \(read.type).")) }
                arguments.append(read)
            }
            if let local = scope.localFunctions.first(where: { $0.id == id }) {
                for index in scope.parameters.indices.suffix(local.captures) {
                    arguments.append(.parameter(ParameterID(index), scope.parameters[index].type, at: span(call)))
                }
            }
            return .call(id, arguments, result: helper.result, at: span(call))
        }
        if candidates.count == 1 { return try resolve(candidates[0].0, candidates[0].1, &scope) }
        var match: (Expr, Scope)?
        for (id, helper) in candidates {
            var trial = scope
            if let result = try? resolve(id, helper, &trial) {
                guard match == nil else { throw refuse(call, "More than one `\(name)` takes these arguments. Give the argument an explicit type.") }
                match = (result, trial)
            }
        }
        guard let (result, selected) = match else { throw refuse(call, "No `\(name)` takes these argument labels and types.") }
        scope = selected
        return result
    }

    private func call(_ call: FunctionCallExprSyntax, _ scope: inout Scope, expecting: ModelType?) throws(Refusal) -> Expr {
        if let amount = try publicationCount(call, &scope) { return amount }
        if let tag = try outputCase(call, scope: &scope) { return tag }
        if recordsEvaluations, let member = call.calledExpression.as(MemberAccessExprSyntax.self),
            member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "TLCComparison",
            member.declName.baseName.text == "record", call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
            let first = call.arguments.first, first.label == nil {
            let value = try read(first.expression, &scope)
            if call.arguments.count == 1 { return try apply(.recordObservation, [value], call, span(call)) }
            guard call.arguments.count == 2, let last = call.arguments.last, last.label?.text == "returning" else {
                throw refuse(call, "Record a value alone or give its result with `returning:`.")
            }
            let result = try read(last.expression, &scope, expecting: expecting)
            return try apply(.recordReturning, [value, result], call, span(call))
        }
        if let name = call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text {
            if scope.localFunctions.contains(where: { $0.function.name == name }) || scope.forwarded[name] != nil
                || (["Array", "Set"].contains(name) && !scope.functions(name).isEmpty) {
                return try helperCall(name, call, &scope)
            }
            let qualified = scope.library.map { "\($0).\(name)" } ?? name
            if scope.specializations.templates[qualified] != nil { return try helperCall(qualified, call, &scope) }
        }
        if !selectedActions.isEmpty || !selectedTurns.isEmpty, call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text == "isEnabled",
            scope.functions("isEnabled").isEmpty {
            return try enabled(call, &scope)
        }
        if let member = call.calledExpression.as(MemberAccessExprSyntax.self) {
            let name = member.declName.baseName.text
            if let owner = member.base?.as(DeclReferenceExprSyntax.self),
                case .enumeration(let family) = aliases[owner.baseName.text], family.isUnion {
                return try construct(family, name, call, &scope)
            }
            if let generic = member.base?.as(GenericSpecializationExprSyntax.self),
                generic.expression.as(DeclReferenceExprSyntax.self)?.baseName.text == "OneOf",
                case .enumeration(let family) = try TypeReader(expressions: self).oneOf(generic.genericArgumentClause, at: generic) {
                return try construct(family, name, call, &scope)
            }
            if let owner = member.base?.as(DeclReferenceExprSyntax.self), let family = enums[owner.baseName.text],
                scope.reference(owner.baseName.text, at: span(owner)) == nil {
                recordType?(owner.baseName.text)
                return try construct(family.type, name, call, &scope)
            }
        }
        if let result = try standardCall(call, &scope, expecting: expecting) { return result }
        return try declaredCall(call, &scope, expecting: expecting)
    }

    func swiftMember(_ node: ExprSyntax, named name: String, in scope: Scope) -> Bool {
        guard let member = node.as(MemberAccessExprSyntax.self), member.declName.baseName.text == name,
            member.declName.argumentNames == nil, let owner = member.base?.as(DeclReferenceExprSyntax.self),
            owner.baseName.text == "Swift", scope.reference("Swift", at: span(node)) == nil else { return false }
        return modelName != "Swift" && enums["Swift"] == nil && records["Swift"] == nil && aliases["Swift"] == nil
    }

    private func standardCall(_ call: FunctionCallExprSyntax, _ scope: inout Scope, expecting: ModelType?) throws(Refusal) -> Expr? {
        let at = span(call)
        func isSet(_ base: ExprSyntax) -> Bool {
            base.as(DeclReferenceExprSyntax.self)?.baseName.text == "Set" || swiftMember(base, named: "Set", in: scope)
        }
        let isArray = call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text == "Array"
            || swiftMember(call.calledExpression, named: "Array", in: scope)
        // A specialization supplies the type of an empty collection or unqualified enum cases.
        func setElement(_ base: ExprSyntax) throws(Refusal) -> ModelType? {
            guard let generic = base.as(GenericSpecializationExprSyntax.self),
                isSet(generic.expression), generic.genericArgumentClause.arguments.count == 1,
                case .type(let type)? = generic.genericArgumentClause.arguments.first?.argument else { return nil }
            return try TypeReader(expressions: self).read(type)
        }
        if let access = call.calledExpression.as(MemberAccessExprSyntax.self), access.declName.baseName.text == "all",
            let base = access.base, call.arguments.count == 1, let argument = call.arguments.first,
            argument.label?.text == "subsetsOf", call.trailingClosure == nil {
            let element = try setElement(base)
            if element != nil || isSet(base) {
                let domain = try collection(argument.expression, &scope, element: element)
                if let element, domain.type != .set(element) { throw refuse(argument, "Give the values of the set's element type.") }
                return try apply(.powerSet, [domain], call, at)
            }
        }
        if let element = try setElement(call.calledExpression), call.trailingClosure == nil {
            if call.arguments.isEmpty {
                return try malformed(call) { () throws(Expr.Malformed) in try .setLiteral([], of: element, at: at) }
            }
            if call.arguments.count == 1, let only = call.arguments.first, only.label == nil {
                let members = try collection(only.expression, &scope, element: element)
                guard members.type == .set(element) else { throw refuse(only, "Give the values of the set's element type.") }
                return members
            }
        }
        // `Set(1...3)` and `Set(array)` take the members, ignoring order.
        if isSet(call.calledExpression), call.trailingClosure == nil,
            call.arguments.count == 1, let only = call.arguments.first, only.label == nil {
            var wanted: ModelType?
            if case .set = expecting { wanted = expecting }
            if let result = try mappedSet(only.expression, &scope, element: wanted?.element) { return result }
            if only.expression.is(ArrayExprSyntax.self), wanted == nil {
                // No word from the place: read the elements as an array to learn their type.
                let listed = try read(only.expression, &scope)
                guard case .arrayLiteral(let elements) = listed.kind, let element = listed.type.element else {
                    throw refuse(call, "`Set(...)` takes a range, a set, an array or a literal in the subset.")
                }
                return try malformed(call) { () throws(Expr.Malformed) in try .setLiteral(elements, of: element, at: at) }
            }
            if let values = try self.values(only.expression, &scope) { return values }
            let members = try read(only.expression, &scope, expecting: only.expression.is(ArrayExprSyntax.self) ? wanted : nil)
            if members.type.element != nil { return try asSet(members, at: call) }
            throw refuse(call, "`Set(...)` takes a range, a set, an array or a literal in the subset.")
        }
        if let sum = try mapSum(call, &scope) { return sum }
        if let maps = try totalMaps(call, &scope, element: expecting?.element) { return maps }
        if let words = try words(call, &scope, element: expecting?.element) { return words }
        if let lists = try arrays(call, &scope, element: expecting?.element) { return lists }
        if let made = try totalMap(call, &scope, expecting: expecting) { return made }
        if let made = try dictionary(call, &scope) { return made }
        if let array = call.calledExpression.as(ArrayExprSyntax.self), array.elements.count == 1,
            let named = array.elements.first?.expression.as(DeclReferenceExprSyntax.self), call.arguments.isEmpty, call.trailingClosure == nil {
            let element = try TypeReader(expressions: self).read(TypeSyntax(IdentifierTypeSyntax(name: named.baseName)))
            return try malformed(call) { () throws(Expr.Malformed) in try .arrayLiteral([], of: element, at: at) }
        }
        if isArray, call.trailingClosure == nil,
            call.arguments.map({ $0.label?.text }) == ["repeating", "count"], let first = call.arguments.first, let last = call.arguments.last {
            let value = try read(first.expression, &scope, expecting: expecting?.element)
            let count = try read(last.expression, &scope, expecting: .int)
            return try apply(.arrayRepeating, [value, count], call, at)
        }
        // `Array(xs.dropFirst())` and its kin: a new array from part of another.
        if isArray, call.arguments.count == 1,
            let inner = call.arguments.first?.expression.as(FunctionCallExprSyntax.self), inner.trailingClosure == nil,
            let access = inner.calledExpression.as(MemberAccessExprSyntax.self), let base = access.base,
            let view = Subset.views[access.declName.baseName.text] {
            let receiver = try read(base, &scope)
            guard case .array = receiver.type else {
                throw refuse(access.declName, "`Array(....\(access.declName.baseName.text)(...))` takes an array in the subset.")
            }
            guard view.takesCount else {
                guard inner.arguments.isEmpty else {
                    throw refuse(inner, "`.\(access.declName.baseName.text)()` takes no count in the subset.")
                }
                return try apply(view.op, [receiver], call, at)
            }
            guard inner.arguments.count == 1, let count = inner.arguments.first, count.label == nil else {
                throw refuse(inner, "Write `Array(values.\(access.declName.baseName.text)(count))`.")
            }
            return try apply(view.op, [receiver, try read(count.expression, &scope, expecting: .int)], call, at)
        }
        if isArray, call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
            call.arguments.count == 1, let only = call.arguments.first, only.label == nil {
            let value = try read(only.expression, &scope, expecting: only.expression.is(ArrayExprSyntax.self) ? expecting : nil)
            if case .range = value.type { return try apply(.rangeArray, [value], call, at) }
            if case .array = value.type { return value }
        }
        // `min(a, b)`, `max(a, b)` and `abs(x)`, unless the model has a function of that name.
        if let callee = call.calledExpression.as(DeclReferenceExprSyntax.self), let op = Subset.free[callee.baseName.text],
            scope.functions(callee.baseName.text).isEmpty {
            let wanted = op == .intAbsolute ? 1 : 2
            guard call.trailingClosure == nil, call.arguments.count == wanted, call.arguments.allSatisfy({ $0.label == nil }) else {
                throw refuse(call, "`\(callee.baseName.text)` takes \(wanted == 1 ? "one `Int`" : "two `Int`s") in the subset.")
            }
            var values: [Expr] = []
            for argument in call.arguments { values.append(try read(argument.expression, &scope, expecting: .int)) }
            return try apply(op, values, call, at)
        }
        return nil
    }

    private func declaredCall(_ call: FunctionCallExprSyntax, _ scope: inout Scope, expecting: ModelType?) throws(Refusal) -> Expr {
        let at = span(call)
        // `Point(x: 1, y: 2)`: a struct from a value for each stored property, in order.
        let constructor: String?
        if let member = call.calledExpression.as(MemberAccessExprSyntax.self),
           let owner = member.base?.as(DeclReferenceExprSyntax.self),
           owner.baseName.text == modelName || owner.baseName.text == "Self",
           scope.reference(owner.baseName.text, at: span(owner)) == nil,
           nestedRecords.contains(member.declName.baseName.text) {
            constructor = member.declName.baseName.text
        } else {
            constructor = call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text
        }
        if let constructor, let declared = records[constructor] {
            recordType?(constructor)
            guard call.trailingClosure == nil, call.arguments.map({ $0.label.map { Name.unescaped($0.text) } }) == declared.fields.map(\.name) else {
                let labels = declared.fields.map { "\($0.name):" }.joined(separator: " ")
                throw refuse(call, "Write `\(declared.name)(\(labels))`, every property in order.")
            }
            var values: [Expr] = []
            for (argument, field) in zip(call.arguments, declared.fields) {
                values.append(try read(argument.expression, &scope, expecting: field.type))
            }
            return try malformed(call) { () throws(Expr.Malformed) in try .record(declared, values, at: at) }
        }
        if let value = try tupleCall(call, &scope, expecting: expecting) { return value }
        return try methodCall(call, &scope, expecting: expecting)
    }

    private func methodCall(_ call: FunctionCallExprSyntax, _ scope: inout Scope, expecting: ModelType?) throws(Refusal) -> Expr {
        let at = span(call)
        // `name(...)`, `self.name(...)` and `Self.name(...)`: one of the model's own functions.
        var own = call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text
        if let access = call.calledExpression.as(MemberAccessExprSyntax.self),
            let owner = access.base?.as(DeclReferenceExprSyntax.self)?.baseName.text, ["self", "Self"].contains(owner) {
            own = access.declName.baseName.text
        }
        if let name = LibraryReader.name(call, owner: scope.library),
            !scope.functions(name).isEmpty || scope.specializations.templates[name] != nil { own = name }
        if let own { return try helperCall(own, call, &scope) }
        // `Library.name(...)` where the target's library has functions but none by that name.
        if let name = LibraryReader.name(call, owner: scope.library), let dot = name.lastIndex(of: "."),
           case let library = String(name[..<dot]),
           scope.libraryTypes.contains(library) || scope.helpers.contains(where: { $0.name.hasPrefix(library + ".") }),
           let access = call.calledExpression.as(MemberAccessExprSyntax.self) {
            throw refuse(access.declName, "`\(library)` has no function `\(access.declName.baseName.text)`.")
        }
        guard let access = call.calledExpression.as(MemberAccessExprSyntax.self), let base = access.base else {
            throw refuse(call.calledExpression, "Only methods of a value and the model's own functions are called in the subset.")
        }
        let name = access.declName.baseName.text
        if name == "contains", let arrays = try unboundedArrays(base, &scope) {
            guard call.arguments.count == 1, let only = call.arguments.first, only.label == nil,
                call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty else {
                throw refuse(call, "Give one array to test for membership.")
            }
            let candidate = try read(only.expression, &scope, expecting: arrays.type.element)
            return try apply(.setContains, [arrays, candidate], call, at)
        }
        // `d.values.contains(v)`, `.allSatisfy { }` and `.contains { }` ask which values are there.
        // Anything that counts or orders them is refused: a value can be there more than once.
        if name == "count", call.arguments.count == 1, call.arguments.first?.label?.text == "where",
            let closure = call.arguments.first?.expression.as(ClosureExprSyntax.self),
            let counted = try countedValues(base, closure, &scope, whole: call) {
            return counted
        }
        if let values = try self.values(base, &scope) {
            guard ["contains", "allSatisfy"].contains(name) else {
                throw refuse(access.declName, Self.valuesAreAsked)
            }
            if let closure = call.trailingClosure ?? call.arguments.first?.expression.as(ClosureExprSyntax.self) {
                guard let quantifier = Subset.closures[name] else { throw refuse(access.declName, Self.valuesAreAsked) }
                return try quantified(quantifier, over: values, closure, scope: &scope, whole: ExprSyntax(call))
            }
            guard name == "contains", call.arguments.count == 1, let only = call.arguments.first else {
                throw refuse(access.declName, Self.valuesAreAsked)
            }
            return try apply(.setContains, [values, try read(only.expression, &scope, expecting: values.type.element)], call, at)
        }
        if name == "contains", call.arguments.isEmpty, let closure = call.trailingClosure,
           pendingDeliveryReceiver(base, scope: scope) {
            return try pendingCopyContains(closure, call, &scope)
        }
        let receiver = try read(base, &scope)
        if name == "foldRight" || name == "reduce", case .array = receiver.type {
            return try fold(call, array: receiver, left: name == "reduce", &scope)
        }
        if name == "prefix", case .array = receiver.type, call.arguments.count == 1, let length = call.arguments.first,
            length.label?.text == "length", call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty {
            let count = try read(length.expression, &scope, expecting: .int)
            return try apply(.arrayFormalPrefix, [receiver, count], call, at)
        }
        let labelled = call.arguments.count == 1 && call.arguments.first?.label?.text == "where" && name == "count"
        let closure = call.trailingClosure ?? (call.arguments.count == 1 ? call.arguments.first?.expression.as(ClosureExprSyntax.self) : nil)
        if let closure {
            // `xs.count(where: { ... })`: how many elements, or members of a set, pass.
            if labelled || name == "count" {
                guard labelled else { throw refuse(access.declName, "Write `.count(where: { element in condition })`.") }
                return try quantified(.countWhere, over: receiver, closure, scope: &scope, whole: ExprSyntax(call))
            }
            if name == "mapValues" {
                return try mapValues(receiver, closure, &scope, at: call, expecting: expecting)
            }
            if name == "map" || name == "flatMap" || name == "compactMap" {
                if case .set = receiver.type {
                    throw refuse(access.declName, .setCompactMap(name))
                }
                if name == "compactMap" {
                    return try compactMap(call, over: receiver, closure, &scope, element: expecting?.element)
                }
                return try mapped(over: receiver, closure, scope: &scope, whole: ExprSyntax(call), flatten: name == "flatMap")
            }
            if name == "first", let kind = receiver.type.unorderedKind { throw refuse(access.declName, .unorderedFirst(kind: kind)) }
            guard let quantifier = Subset.closures[name] else { throw refuse(access.declName, "`.\(name) { }` is not in the subset.") }
            return try quantified(quantifier, over: receiver, closure, scope: &scope, whole: ExprSyntax(call))
        }
        // `s.min()` and `s.max()`: `nil` when there is nothing to choose from.
        if let (op, members) = try extreme(call, &scope) {
            let empty = try apply(.setIsEmpty, [members], call, at)
            let held = try apply(.optionalSome, [try apply(op, [members], call, at)], call, at)
            return try malformed(call) { () throws(Expr.Malformed) in try .conditional(empty, try .none(.int, at: at), held, at: at) }
        }
        if call.arguments.isEmpty, let op = Subset.nullary(name, on: receiver.type) { return try apply(op, [receiver], call, at) }
        guard call.arguments.count == 1, let only = call.arguments.first else {
            throw refuse(access.declName, "`.\(name)(...)` on \(receiver.type) is not in the subset.")
        }
        // Spellings that say something the subset already has.
        switch (receiver.type, name) {
        case (.array, "contains"), (.range, "contains"):
            let members = try asSet(receiver, at: call)
            return try apply(.setContains, [members, try read(only.expression, &scope, expecting: receiver.type.element)], call, at)
        case (.set, "isSuperset"):
            return try apply(.setIsSubset, [try read(only.expression, &scope, expecting: receiver.type), receiver], call, at)
        case (.set, "isDisjoint"):
            let shared = try apply(.setIntersection, [receiver, try read(only.expression, &scope, expecting: receiver.type)], call, at)
            return try apply(.setIsEmpty, [shared], call, at)
        default: break
        }
        guard let op = Subset.method(name, on: receiver.type) else {
            throw refuse(access.declName, "`.\(name)(...)` on \(receiver.type) is not in the subset.")
        }
        let expected = op == .setContains ? receiver.type.element : receiver.type
        let argument = try read(only.expression, &scope, expecting: expected)
        return try apply(op, [receiver, op == .setContains ? argument : asSet(argument, at: only)], call, at)
    }

    static let valuesAreAsked =
        "`.values` is asked which values it holds, or how many keys hold a passing one: `Set(d.values)`, `.contains(v)`, "
            + "`.allSatisfy { }`, `.contains { }`, `.count(where: { })`."

    /// `d.values` on a dictionary, as the set of the values. `nil` when the node is something else.
    private func values(_ node: ExprSyntax, _ scope: inout Scope) throws(Refusal) -> Expr? {
        guard let receiver = try dictionary(ofValues: node, &scope) else { return nil }
        return try apply(.dictValues, [receiver], node, span(node))
    }

    /// The dictionary `d` of `d.values`. `nil` when the node is something else.
    private func dictionary(ofValues node: ExprSyntax, _ scope: inout Scope) throws(Refusal) -> Expr? {
        guard let access = node.as(MemberAccessExprSyntax.self), access.declName.baseName.text == "values", let base = access.base,
            !["self", "Self"].contains(base.trimmedDescription), !namesModel(base, scope)
        else { return nil }
        let receiver = try read(base, &scope)
        return receiver.type.mapTypes != nil ? receiver : nil
    }

    /// `d.values.count(where: { v in p })` and `d.values.filter { v in p }.count`: how many keys hold a value that
    /// passes. A value held under two keys counts twice, as Swift counts it, so this goes over the keys and never
    /// over the set of values.
    private func countedValues(
        _ valuesNode: ExprSyntax, _ closure: ClosureExprSyntax, _ scope: inout Scope, whole: some SyntaxProtocol
    ) throws(Refusal) -> Expr? {
        guard let dictionary = try dictionary(ofValues: valuesNode, &scope), let map = dictionary.type.mapTypes else { return nil }
        let name = try closureParameter(closure)
        let at = span(whole)
        let keys = try apply(.dictKeys, [dictionary], whole, at)
        return try scope.block { (inner: inout Scope) throws(Refusal) -> Expr in
            let value = inner.bind(name, map.value, at: span(closure))
            let condition = try HelperReader(expressions: self).value(of: closure.statements, &inner, giving: .bool, at: closure)
            // Bound after the closure is read, so the closure cannot name it.
            let key = inner.bind("key", map.key, at: at)
            let held = try apply(.dictValue, [dictionary, .local(key, map.key, at: at)], whole, at)
            return try malformed(whole) { () throws(Expr.Malformed) in
                try .quantified(.countWhere, key, over: keys, body: .binding(value, value: held, body: condition, at: at), at: at)
            }
        }
    }

    /// `base.min()` or `base.max()` on a set or an array of `Int`: the operation and the members
    /// it chooses among. `nil` when the call is something else.
    private func extreme(_ call: FunctionCallExprSyntax, _ scope: inout Scope) throws(Refusal) -> (Op, Expr)? {
        guard call.arguments.isEmpty, call.trailingClosure == nil, let access = call.calledExpression.as(MemberAccessExprSyntax.self),
            let base = access.base, let op = Subset.extremes[access.declName.baseName.text]
        else { return nil }
        let receiver = try read(base, &scope)
        if receiver.type.element == .int { return (op, try asSet(receiver, at: call)) }
        throw refuse(access.declName, "`.\(access.declName.baseName.text)()` is for a set or an array of `Int` in the subset.")
    }

    /// The two ways to make a dictionary from its keys:
    /// `Dictionary(uniqueKeysWithValues: keys.map { key in (key, value) })` and
    /// `Dictionary.all(from: keys, to: values)`.
    private func dictionary(_ call: FunctionCallExprSyntax, _ scope: inout Scope) throws(Refusal) -> Expr? {
        let at = span(call)
        var zeroBasedElement: ModelType?
        if let generic = call.calledExpression.as(GenericSpecializationExprSyntax.self),
            generic.expression.as(DeclReferenceExprSyntax.self)?.baseName.text == "ZeroBasedSequence",
            generic.genericArgumentClause.arguments.count == 1, case .type(let element)? = generic.genericArgumentClause.arguments.first?.argument {
            zeroBasedElement = try TypeReader(expressions: self).read(element)
        }
        if zeroBasedElement != nil || ["Dictionary", "Swift.Dictionary"].contains(call.calledExpression.trimmedDescription) {
            let form = "Write `Dictionary(uniqueKeysWithValues: keys.map { key in (key, value) })`, with `keys` a set."
            guard call.arguments.count == 1, let only = call.arguments.first, only.label?.text == "uniqueKeysWithValues",
                let mapped = only.expression.as(FunctionCallExprSyntax.self), let access = mapped.calledExpression.as(MemberAccessExprSyntax.self),
                access.declName.baseName.text == "map", let base = access.base,
                let closure = mapped.trailingClosure ?? mapped.arguments.first?.expression.as(ClosureExprSyntax.self),
                closure.statements.count == 1, let pair = closure.statements.first?.item.as(TupleExprSyntax.self), pair.elements.count == 2,
                let first = pair.elements.first, let second = pair.elements.last
            else { throw refuse(call, form) }
            let name = try closureParameter(closure)
            guard first.expression.as(DeclReferenceExprSyntax.self)?.baseName.text == name else { throw refuse(call, form) }
            var keys = try read(base, &scope)
            if case .range = keys.type { keys = try asSet(keys, at: base) }
            // The enum reader verified the whole finite domain is listed once.
            if case .allCases = keys.kind { keys = try asSet(keys, at: base) }
            // Each key is a member of a set, so no key comes twice.
            guard case .set(let key) = keys.type, zeroBasedElement == nil || key == .int else { throw refuse(base, form) }
            return try scope.block { (inner: inout Scope) throws(Refusal) -> Expr in
                let id = inner.bind(name, key, at: span(closure))
                let value = try read(second.expression, &inner, expecting: zeroBasedElement)
                return try malformed(call) { () throws(Expr.Malformed) in try .dictionaryFrom(id, over: keys, value: value, at: at) }
            }
        }
        if let access = call.calledExpression.as(MemberAccessExprSyntax.self), access.declName.baseName.text == "all",
            access.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "Dictionary" {
            guard call.arguments.count == 2, let from = call.arguments.first, let to = call.arguments.last, from.label?.text == "from",
                to.label?.text == "to", call.trailingClosure == nil
            else { throw refuse(call, "Write `Dictionary.all(from: keys, to: values)`.") }
            let keys = try collection(from.expression, &scope), values = try collection(to.expression, &scope)
            return try apply(.dictAll, [keys, values], call, at)
        }
        return nil
    }

    private func asSet(_ value: Expr, at node: some SyntaxProtocol) throws(Refusal) -> Expr {
        switch value.type {
        case .array: return try apply(.arrayElements, [value], node, span(node))
        case .range: return try apply(.rangeMembers, [value], node, span(node))
        default: return value
        }
    }

    /// A collection read as the set of its members.
    func collection(_ node: ExprSyntax, _ scope: inout Scope, element: ModelType? = nil) throws(Refusal) -> Expr {
        if let literal = node.as(ArrayExprSyntax.self) {
            let listed = try read(node, &scope, expecting: element.map(ModelType.array))
            guard case .arrayLiteral(let elements) = listed.kind, let element = listed.type.element else {
                throw refuse(literal, "This literal is not a list of values.")
            }
            let at = span(node)
            return try malformed(node) { () throws(Expr.Malformed) in try .setLiteral(elements, of: element, at: at) }
        }
        if let element, let call = node.as(FunctionCallExprSyntax.self), let maps = try totalMaps(call, &scope, element: element) {
            return maps
        }
        if let result = try mappedSet(node, &scope, element: element) { return result }
        return try asSet(read(node, &scope), at: node)
    }

    private func macro(_ macro: MacroExpansionExprSyntax, _ scope: inout Scope) throws(Refusal) -> Expr {
        if let picked = scope.picked[macro.id] { return picked }
        guard macro.macroName.text == Vocabulary.choose else {
            throw refuse(macro, "`#\(macro.macroName.text)` is not a value in the subset.")
        }
        guard macro.arguments.count == 1, let from = macro.arguments.first, from.label?.text == "from", let closure = macro.trailingClosure else {
            throw refuse(macro, "Write `#choose(from: collection) { element in condition }`.")
        }
        let collection = try read(from.expression, &scope)
        return try quantified(.choose, over: collection, closure, scope: &scope, whole: ExprSyntax(macro))
    }

    /// When a set is the result, neither the outer order nor a nested map's order is observed.
    private func mappedSet(_ node: ExprSyntax, _ scope: inout Scope, element: ModelType?) throws(Refusal) -> Expr? {
        guard let call = node.as(FunctionCallExprSyntax.self), let access = call.calledExpression.as(MemberAccessExprSyntax.self),
            ["map", "flatMap", "compactMap"].contains(access.declName.baseName.text), let base = access.base,
            let closure = call.trailingClosure ?? call.arguments.first?.expression.as(ClosureExprSyntax.self) else { return nil }
        let receiver = try asSet(read(base, &scope), at: base)
        if access.declName.baseName.text == "compactMap" {
            return try compactMap(call, over: receiver, closure, &scope, element: element)
        }
        return try mapped(over: receiver, closure, scope: &scope, whole: node, flatten: access.declName.baseName.text == "flatMap")
    }

    /// Capture initializers introduce new names and run before the first
    /// element. Reading only the body would silently resolve those names elsewhere.
    func closureParameter(_ closure: ClosureExprSyntax) throws(Refusal) -> String {
        guard let signature = closure.signature else { return "$0" }
        if let capture = signature.capture {
            throw refuse(capture, "A collection closure has no capture list. Give the value a name before the closure.")
        }
        guard case .simpleInput(let names) = signature.parameterClause, names.count == 1, let only = names.first else {
            throw refuse(signature, "The closure takes one parameter, written `name in`.")
        }
        return only.name.text
    }

    private func mapped(
        over collection: Expr, _ closure: ClosureExprSyntax, scope: inout Scope, whole: ExprSyntax, flatten: Bool
    ) throws(Refusal) -> Expr {
        guard let element = collection.type.element else { throw refuse(whole, "\(collection.type) has no elements to go over.") }
        let name = try closureParameter(closure)
        let at = span(whole)
        return try scope.block { (inner: inout Scope) throws(Refusal) -> Expr in
            let id = inner.bind(name, element, at: span(closure))
            let value: Expr
            if flatten, case .set = collection.type, closure.statements.count == 1,
                let body = closure.statements.first?.item.as(ExprSyntax.self) {
                value = try self.collection(body, &inner)
            } else {
                let read = try HelperReader(expressions: self).value(of: closure.statements, &inner, giving: nil, at: closure)
                if flatten, case .set = collection.type {
                    value = try asSet(read, at: closure)
                } else if flatten, case .range = read.type {
                    value = try apply(.rangeArray, [read], closure, span(closure))
                } else { value = read }
            }
            let result = try malformed(whole) { () throws(Expr.Malformed) in try .mapped(id, over: collection, body: value, at: at) }
            guard flatten else { return result }
            if case .set = collection.type { return try apply(.setFlatten, [result], whole, at) }
            guard case .array = value.type else { throw refuse(closure, "An ordered `flatMap` returns an array or range for each element.") }
            return try apply(.arrayFlatten, [result], whole, at)
        }
    }

    private func quantified(
        _ quantifier: Expr.Quantifier, over collection: Expr, _ closure: ClosureExprSyntax, scope: inout Scope, whole: ExprSyntax
    ) throws(Refusal) -> Expr {
        guard let element = collection.type.element else { throw refuse(whole, "\(collection.type) has no elements to go over.") }
        let name = try closureParameter(closure)
        let at = span(whole)
        return try scope.block { (inner: inout Scope) throws(Refusal) -> Expr in
            let id = inner.bind(name, element, at: span(closure))
            let condition = try HelperReader(expressions: self).value(of: closure.statements, &inner, giving: .bool, at: closure)
            return try malformed(whole) { () throws(Expr.Malformed) in
                try .quantified(quantifier, id, over: collection, body: condition, at: at)
            }
        }
    }

    func apply(_ op: Op, _ operands: [Expr], _ node: some SyntaxProtocol, _ at: SourceSpan) throws(Refusal) -> Expr {
        do { return try Expr.apply(op, operands, at: at) } catch {
            throw refuse(node, .typeMismatch(error.description))
        }
    }

    func malformed(_ node: some SyntaxProtocol, _ build: () throws(Expr.Malformed) -> Expr) throws(Refusal) -> Expr {
        do { return try build() } catch { throw refuse(node, .typeMismatch(error.description)) }
    }
}

extension Expr {
    /// A literal or an enum case: two of them are equal exactly when they are written the same.
    var isLiteralValue: Bool {
        switch kind {
        case .bool, .int, .string: true
        case .enumCase:
            if case .enumeration(let declared) = type { !declared.tagged } else { false }
        default: false
        }
    }
}

private extension ModelType {
    /// `Set` or `Dictionary` for a collection whose members have no fixed order, which has no first member.
    var unorderedKind: String? {
        switch self {
        case .set: "Set"
        case .dictionary: "Dictionary"
        default: nil
        }
    }
}
