/// A checked expression: what it is, its type, and where it was written.
///
/// The only way to make one is through the functions below, and each of them checks its own
/// rule. So an expression that exists is well typed, every reference in it is an ID, and it has
/// a span.
public struct Expr: Hashable, Sendable {
    public let kind: Kind
    public let type: ModelType
    public let span: SourceSpan

    public indirect enum Kind: Hashable, Sendable {
        case bool(Bool)
        case int(Int)
        case string(String)
        case field(FieldID)
        case constant(ConstantID)
        case parameter(ParameterID)
        case local(LocalID)
        case apply(Op, [Expr])
        /// `c ? a : b`. Only the chosen arm is evaluated.
        case conditional(Expr, Expr, Expr)
        /// `xs.allSatisfy { x in p }`, `xs.contains { x in p }`, `xs.filter { x in p }`.
        case quantified(Quantifier, LocalID, over: Expr, body: Expr)
    }

    public enum Quantifier: String, Hashable, Sendable { case allSatisfy, containsWhere, filter }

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

    /// A reference. The type is the declaration's, given by the scope that resolved the name.
    package static func field(_ id: FieldID, _ type: ModelType, at span: SourceSpan) -> Expr { Expr(.field(id), type, span) }
    package static func constant(_ id: ConstantID, _ type: ModelType, at span: SourceSpan) -> Expr { Expr(.constant(id), type, span) }
    package static func parameter(_ id: ParameterID, _ type: ModelType, at span: SourceSpan) -> Expr { Expr(.parameter(id), type, span) }
    package static func local(_ id: LocalID, _ type: ModelType, at span: SourceSpan) -> Expr { Expr(.local(id), type, span) }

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

    public static func quantified(
        _ quantifier: Quantifier, _ variable: LocalID, over collection: Expr, body: Expr, at span: SourceSpan
    ) throws(Malformed) -> Expr {
        guard collection.type.element != nil else { throw Malformed(description: "\(collection.type) has no elements") }
        guard body.type == .bool else { throw Malformed(description: "the body is bool, not \(body.type)") }
        let type: ModelType = quantifier == .filter ? collection.type : .bool
        return Expr(.quantified(quantifier, variable, over: collection, body: body), type, span)
    }
}
