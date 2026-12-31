/// A checked expression: what it is, its type, and where it was written.
///
/// The only way to make one is through the functions below, and each of them checks its own
/// rule. So an expression that exists is well typed, every reference in it is an ID, and it has
/// a span.
public struct Expr: Hashable, Sendable, Codable {
    public let kind: Kind
    public let type: ModelType
    public let span: SourceSpan

    /// A carried event binds its argument before executing its specialized handler. Its
    /// receipt reserves the handler's whole domain once. The concrete sends already
    /// accounted for by that receipt stay in the execution body, marked as covered.
    package enum Reservation: Hashable, Sendable, Codable {
        case event(receiver: String, demand: MessageDemand)
        /// A generated inbox tag dispatch selects an operation before its alternatives.
        case receive
        case covered
    }
    package var reservation: Reservation?

    public indirect enum Kind: Hashable, Sendable, Codable {
        case bool(Bool)
        case int(Int)
        case string(String)
        case keyValue(KeyValue)
        /// `nil`. Its type says which optional it is.
        case none
        /// A case of an enum, by its position in the enum's list. The type says which enum.
        case enumCase(Int, [Expr])
        case isCase(Expr, Int)
        case caseField(Expr, Int, Int)
        /// `T.allCases`: every case, in the order written.
        case allCases
        /// `[a, b]` where a set is wanted, and where an array is.
        case setLiteral([Expr])
        case arrayLiteral([Expr])
        /// `xs.map { x in e }` on an array, and `Set(s.map { x in e })` on a set.
        case mapped(LocalID, over: Expr, body: Expr)
        /// `[k1: v1, k2: v2]`, as key, value, key, value. Swift traps when two keys are equal.
        case dictionaryLiteral([Expr])
        /// `Dictionary(uniqueKeysWithValues: keys.map { key in (key, value) })` over a set of
        /// keys: the value for every key.
        case dictionaryFrom(LocalID, over: Expr, value: Expr)
        /// `Point(x: 1, y: 2)`: one value per stored property, in the order declared.
        case record([Expr])
        /// `value.name`, by the property's position.
        case recordField(Expr, Int)
        /// The record with one property replaced: what `value.name = new` leaves in `value`.
        case recordWith(Expr, Int, Expr)
        case field(FieldID)
        case constant(ConstantID)
        case setting(SettingID)
        case parameter(ParameterID)
        case local(LocalID)
        /// A helper applied to its arguments; a computed property has none.
        case call(HelperID, [Expr])
        /// Whether a selected action can take a step from the current state.
        case enabled(ActionID, [Expr])
        /// A local member operation need not be an action of its holder.
        case memberEnabled(MemberOfferID, [Expr])
        case apply(Op, [Expr])
        /// `c ? a : b`. Only the chosen arm is evaluated.
        case conditional(Expr, Expr, Expr)
        /// `let name = value` in front of the rest of a helper's body.
        case binding(LocalID, value: Expr, body: Expr)
        /// `xs.allSatisfy { x in p }`, `xs.contains { x in p }`, `xs.filter { x in p }`, and
        /// `#choose(from: xs) { x in p }`, which picks the least passing formal value and traps if none match.
        case quantified(Quantifier, LocalID, over: Expr, body: Expr)
    }

    public enum Quantifier: String, Hashable, Sendable, Codable { case allSatisfy, containsWhere, filter, countWhere, choose }

    /// A rule of this file was broken by the code that builds a model. It is never an author's
    /// mistake: the gate refuses the author's Swift before it gets here.
    public struct Malformed: Error, Equatable, CustomStringConvertible {
        public let description: String
    }

    private init(_ kind: Kind, _ type: ModelType, _ span: SourceSpan) {
        self.kind = kind
        self.type = type
        self.span = span
    }

    public static func bool(_ value: Bool, at span: SourceSpan) -> Expr { Expr(.bool(value), .bool, span) }
    public static func int(_ value: Int, at span: SourceSpan) -> Expr { Expr(.int(value), .int, span) }
    public static func string(_ value: String, at span: SourceSpan) -> Expr { Expr(.string(value), .string, span) }

    /// A configured key keeps its abstract type even when the app uses integers or strings.
    public enum KeyValue: Hashable, Sendable, Codable {
        case int(Int), string(String), modelValue(String)
    }

    package static func keyValue(_ value: KeyValue, of parameter: String, at span: SourceSpan) -> Expr {
        Expr(.keyValue(value), .key(parameter), span)
    }

    /// `nil` of the type `wrapped?`.
    public static func none(_ wrapped: ModelType, at span: SourceSpan) throws(Malformed) -> Expr {
        guard !wrapped.isOptional else { throw Malformed(description: "an optional of an optional is outside the subset") }
        return Expr(.none, .optional(wrapped), span)
    }

    public static func enumCase(_ declared: ModelType.Enumeration, _ index: Int, values: [Expr] = [], at span: SourceSpan) throws(Malformed) -> Expr {
        guard declared.cases.indices.contains(index) else { throw Malformed(description: "\(declared.name) has no case \(index)") }
        guard declared.payload(index).map(\.type) == values.map(\.type) else {
            throw Malformed(description: "Wrong arguments for \(declared.name).\(declared.cases[index].name)")
        }
        return Expr(.enumCase(index, values), .enumeration(declared), span)
    }

    public static func isCase(_ base: Expr, _ index: Int, at span: SourceSpan) throws(Malformed) -> Expr {
        guard case .enumeration(let family) = base.type, family.cases.indices.contains(index) else {
            throw Malformed(description: "No such enum case")
        }
        return Expr(.isCase(base, index), .bool, span)
    }

    public static func caseField(_ base: Expr, _ index: Int, _ field: Int, at span: SourceSpan) throws(Malformed) -> Expr {
        guard case .enumeration(let family) = base.type, family.cases.indices.contains(index),
            family.cases[index].fields.indices.contains(field) else {
            throw Malformed(description: "No such associated value")
        }
        return Expr(.caseField(base, index, field), family.payload(index)[field].type, span)
    }

    public static func allCases(_ declared: ModelType.Enumeration, at span: SourceSpan) -> Expr {
        Expr(.allCases, .array(.enumeration(declared)), span)
    }

    /// A literal of `element`s. The element type is given, so an empty literal has a type.
    public static func setLiteral(_ elements: [Expr], of element: ModelType, at span: SourceSpan) throws(Malformed) -> Expr {
        try literal(elements, element)
        return Expr(.setLiteral(elements), .set(element), span)
    }

    public static func arrayLiteral(_ elements: [Expr], of element: ModelType, at span: SourceSpan) throws(Malformed) -> Expr {
        try literal(elements, element)
        return Expr(.arrayLiteral(elements), .array(element), span)
    }

    public static func record(_ declared: ModelType.Record, _ values: [Expr], at span: SourceSpan) throws(Malformed) -> Expr {
        guard values.map(\.type) == declared.fields.map(\.type) else {
            throw Malformed(description: "\(declared.name) does not take (\(values.map { "\($0.type)" }.joined(separator: ", ")))")
        }
        return Expr(.record(values), .record(declared), span)
    }

    public static func recordField(_ base: Expr, _ index: Int, at span: SourceSpan) throws(Malformed) -> Expr {
        guard case .record(let declared) = base.type, declared.fields.indices.contains(index) else {
            throw Malformed(description: "\(base.type) has no property \(index)")
        }
        return Expr(.recordField(base, index), declared.fields[index].type, span)
    }

    public static func recordWith(_ base: Expr, _ index: Int, _ value: Expr, at span: SourceSpan) throws(Malformed) -> Expr {
        guard case .record(let declared) = base.type, declared.fields.indices.contains(index), declared.fields[index].type == value.type else {
            throw Malformed(description: "\(base.type) has no property \(index) of \(value.type)")
        }
        return Expr(.recordWith(base, index, value), base.type, span)
    }

    public static func mapped(_ variable: LocalID, over collection: Expr, body: Expr, at span: SourceSpan) throws(Malformed) -> Expr {
        switch collection.type {
        case .set: return Expr(.mapped(variable, over: collection, body: body), .set(body.type), span)
        case .array, .range: return Expr(.mapped(variable, over: collection, body: body), .array(body.type), span)
        default: throw Malformed(description: "\(collection.type) has no elements")
        }
    }

    public static func dictionaryLiteral(
        _ pairs: [(key: Expr, value: Expr)], key: ModelType, value: ModelType, at span: SourceSpan
    ) throws(Malformed) -> Expr {
        for pair in pairs where pair.key.type != key || pair.value.type != value {
            throw Malformed(description: "a literal of \(key): \(value) holds \(pair.key.type): \(pair.value.type)")
        }
        return Expr(.dictionaryLiteral(pairs.flatMap { [$0.key, $0.value] }), .dictionary(key, value), span)
    }

    public static func dictionaryFrom(_ variable: LocalID, over keys: Expr, value: Expr, at span: SourceSpan) throws(Malformed) -> Expr {
        guard case .set(let key) = keys.type else { throw Malformed(description: "keys come from a set, not \(keys.type)") }
        return Expr(.dictionaryFrom(variable, over: keys, value: value), .dictionary(key, value.type), span)
    }

    private static func literal(_ elements: [Expr], _ element: ModelType) throws(Malformed) {
        for item in elements where item.type != element {
            throw Malformed(description: "a literal of \(element) holds \(item.type)")
        }
    }

    /// A reference. The type is the declaration's, given by the scope that resolved the name.
    package static func field(_ id: FieldID, _ type: ModelType, at span: SourceSpan) -> Expr { Expr(.field(id), type, span) }
    package static func constant(_ id: ConstantID, _ type: ModelType, at span: SourceSpan) -> Expr { Expr(.constant(id), type, span) }
    package static func setting(_ id: SettingID, _ type: ModelType, at span: SourceSpan) -> Expr { Expr(.setting(id), type, span) }
    package static func parameter(_ id: ParameterID, _ type: ModelType, at span: SourceSpan) -> Expr { Expr(.parameter(id), type, span) }
    package static func local(_ id: LocalID, _ type: ModelType, at span: SourceSpan) -> Expr { Expr(.local(id), type, span) }

    package static func enabled(_ id: ActionID, _ arguments: [Expr], at span: SourceSpan) -> Expr {
        Expr(.enabled(id, arguments), .bool, span)
    }

    package static func memberEnabled(_ id: MemberOfferID, _ arguments: [Expr], at span: SourceSpan) -> Expr {
        Expr(.memberEnabled(id, arguments), .bool, span)
    }

    /// A call. `result` is the helper's declared type; the model checks the arguments against
    /// the helper when it is assembled.
    package static func call(_ id: HelperID, _ arguments: [Expr], result: ModelType, at span: SourceSpan) -> Expr {
        Expr(.call(id, arguments), result, span)
    }

    public static func apply(_ op: Op, _ operands: [Expr], at span: SourceSpan) throws(Malformed) -> Expr {
        guard let type = op.resultType(for: operands.map(\.type)) else {
            throw Malformed(description: "\(op.rawValue) does not take (\(operands.map { "\($0.type)" }.joined(separator: ", ")))")
        }
        return Expr(.apply(op, operands), type, span)
    }

    public static func conditional(_ condition: Expr, _ yes: Expr, _ no: Expr, at span: SourceSpan) throws(Malformed) -> Expr {
        guard condition.type == .bool else { throw Malformed(description: "a condition is bool, not \(condition.type)") }
        guard yes.type == no.type else { throw Malformed(description: "the arms differ: \(yes.type) and \(no.type)") }
        return Expr(.conditional(condition, yes, no), yes.type, span)
    }

    /// `body` with the local holding `value`.
    public static func binding(_ variable: LocalID, value: Expr, body: Expr, at span: SourceSpan) -> Expr {
        Expr(.binding(variable, value: value, body: body), body.type, span)
    }

    public static func quantified(
        _ quantifier: Quantifier, _ variable: LocalID, over collection: Expr, body: Expr, at span: SourceSpan
    ) throws(Malformed) -> Expr {
        guard let element = collection.type.element else { throw Malformed(description: "\(collection.type) has no elements") }
        guard body.type == .bool else { throw Malformed(description: "the body is bool, not \(body.type)") }
        if quantifier == .choose, element.containsKey {
            throw Malformed(description: "A TLAKey supports equality only. #choose needs an order on the elements.")
        }
        if case .range = collection.type, quantifier == .filter {
            return try quantified(quantifier, variable, over: apply(.rangeArray, [collection], at: span), body: body, at: span)
        }
        let type: ModelType =
            switch quantifier {
            case .allSatisfy, .containsWhere: .bool
            case .filter: collection.type
            case .countWhere: .int
            case .choose: element
            }
        return Expr(.quantified(quantifier, variable, over: collection, body: body), type, span)
    }
}

// In this file because it rebuilds nodes with the private initializer: a moved node keeps the
// kind and type it was checked with. `Move` is in Expr+Moved.swift.
extension Expr {
    /// This expression as the holder reads it, including immutable configured values.
    package func moved(_ move: Move) -> Expr {
        func m(_ expr: Expr) -> Expr { expr.moved(move) }
        let kind: Kind
        switch self.kind {
        case .field(let id): return move.field(id, span)
        case .constant(let id): return move.constant(id, span)
        case .setting(let id): return move.setting(id, span)
        case .parameter(let id): return move.parameter(id, span)
        case .bool, .int, .string, .keyValue, .none, .allCases: kind = self.kind
        case .local(let id):
            if let value = move.localValue?(id, span) { return value }
            kind = .local(move.local(id))
        case .enumCase(let index, let parts): kind = .enumCase(index, parts.map(m))
        case .isCase(let base, let index): kind = .isCase(m(base), index)
        case .caseField(let base, let index, let field): kind = .caseField(m(base), index, field)
        case .setLiteral(let parts): kind = .setLiteral(parts.map(m))
        case .arrayLiteral(let parts): kind = .arrayLiteral(parts.map(m))
        case .mapped(let id, let over, let body): kind = .mapped(move.local(id), over: m(over), body: m(body))
        case .dictionaryLiteral(let parts): kind = .dictionaryLiteral(parts.map(m))
        case .dictionaryFrom(let id, let keys, let value): kind = .dictionaryFrom(move.local(id), over: m(keys), value: m(value))
        case .record(let parts): kind = .record(parts.map(m))
        case .recordField(let base, let index): kind = .recordField(m(base), index)
        case .recordWith(let base, let index, let value): kind = .recordWith(m(base), index, m(value))
        case .enabled(let id, let arguments):
            if let enabled = move.enabled {
                kind = .memberEnabled(enabled(id), arguments.map(m))
            } else {
                kind = .enabled(id, arguments.map(m))
            }
        case .memberEnabled(let id, let arguments):
            kind = .memberEnabled(move.memberEnabled?(id) ?? id, arguments.map(m))
        case .call(let id, let arguments): kind = .call(move.helper(id), arguments.map(m))
        case .apply(let op, let operands): kind = .apply(op, operands.map(m))
        case .conditional(let test, let yes, let no): kind = .conditional(m(test), m(yes), m(no))
        case .binding(let id, let value, let body): kind = .binding(move.local(id), value: m(value), body: m(body))
        case .quantified(let quantifier, let id, let over, let body):
            kind = .quantified(quantifier, move.local(id), over: m(over), body: m(body))
        }
        var moved = Expr(kind, type, span)
        if reservation == .receive { moved.reservation = .receive }
        return moved
    }

    /// Every local this expression binds itself, at any depth.
    package var boundLocals: [LocalID] {
        var result = children.flatMap(\.boundLocals)
        switch kind {
        case .mapped(let id, _, _), .dictionaryFrom(let id, _, _), .binding(let id, _, _), .quantified(_, let id, _, _): result.append(id)
        default: break
        }
        return result
    }
}
