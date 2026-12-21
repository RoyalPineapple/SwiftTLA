import TLAPlusSyntax

/// A TLA+ expression as a syntax tree, with what the builder needs to know to place it as an
/// operand: how tightly it binds.
///
/// Every constructor in `TLA+Constructors.swift` brackets its operands from SANY's precedence
/// ranges, so a tree built here always prints to text that parses back to the same tree, and
/// carries no bracket that precedence does not require. Nothing here takes TLA+ as a `String`.
public struct TLA: Sendable {
    public let syntax: ExprSyntax
    let binding: Binding
    /// Present only on safety predicates that can report an arithmetic failure.
    var failure: OrderedFailure?

    enum Binding: Equatable, Sendable {
        /// A name, a literal, or anything inside its own delimiters. Never needs brackets.
        case closed
        /// An operator application. `spelling` tells a repeated left-associative operator apart.
        case applied(TLAPrecedence, spelling: String)
        /// `IF`, a quantifier, `CHOOSE`, `LET`, a bulleted list: it runs as far right as it can,
        /// so it is bracketed whenever it is an operand.
        case open
    }

    init(_ syntax: some ExprSyntaxProtocol, _ binding: Binding) {
        self.syntax = ExprSyntax(syntax)
        self.binding = binding
    }

    /// The expression as TLA+ text.
    public var text: String { syntax.description }

    var bracketed: ExprSyntax {
        ExprSyntax(ParenExprSyntax(expression: syntax))
    }

    enum Side { case left, right }

    /// This expression as an operand of an operator with range `parent`, bracketed only if
    /// SANY would otherwise read the text as a different tree or reject it.
    ///
    /// SANY reduces the left operator when its low end is above the right operator's high end,
    /// and also when both are the same left-associative operator. Anything else between two
    /// overlapping ranges is a precedence conflict.
    func operand(of parent: TLAPrecedence, spelling: String, side: Side) -> ExprSyntax {
        switch binding {
        case .closed:
            return syntax
        case .open:
            return bracketed
        case .applied(let own, let ownSpelling):
            if own.low > parent.high { return syntax }
            if side == .left, own == parent, ownSpelling == spelling, own.associativity == .left { return syntax }
            return bracketed
        }
    }
}
