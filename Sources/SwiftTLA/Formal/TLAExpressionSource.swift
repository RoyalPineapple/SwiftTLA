import TLAPlusParser
import TLAPlusSyntax
import TLAPlusSyntaxBuilder

/// A TLA+ expression: a syntax tree when its spelling parses with the operands' own grouping,
/// otherwise the spelling.
package enum TLAExpressionSource: CustomStringConvertible, Equatable, Sendable {
    case syntax(ExprSyntax)
    case text(String)

    package var expression: ExprSyntax? {
        if case .syntax(let expression) = self { return expression }
        return nil
    }

    package var description: String {
        switch self {
        case .syntax(let expression): return expression.description
        case .text(let text): return text
        }
    }

    package static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.description.utf8.elementsEqual(rhs.description.utf8)
    }

    package static func reference(_ name: String) -> Self {
        guard let reference = ExprSyntax.reference(name) else { return .text(name) }
        return .syntax(reference)
    }

    package static func literal(_ value: TLAValue) -> Self {
        value._tlaForm()
    }

    /// Build an expression from a template. The result is a tree when every interpolated operand is a tree,
    /// the whole spelling parses, and each operand is still one node of the parsed tree.
    package static func assembled(_ template: TLASourceTemplate) -> Self {
        if template.typed, let expression = ExprSyntax.assembled(template) { return .syntax(expression) }
        return .text(template.text)
    }

    /// The one expression a template spells, keeping each operand's grouping.
    package static func assembledExpression(_ template: TLASourceTemplate) throws -> Self {
        guard let expression = ExprSyntax.assembled(template) else {
            throw TLASyntaxAssemblyError(spelling: template.text)
        }
        return .syntax(expression)
    }

    /// Fragments and operands that together spell one expression.
    package static func collapsing(_ parts: ArraySlice<Self>) throws -> Self {
        if parts.count == 1, let only = parts.first, only.expression != nil { return only }
        var template = TLASourceTemplate(stringLiteral: "")
        for part in parts {
            switch part {
            case .syntax: template.append(part)
            case .text(let fragment): template.append(fragment)
            }
        }
        return try assembledExpression(template)
    }

    /// Field selection admits names that a record constructor in the same position
    /// rejects. Check the whole ordered list before choosing
    /// between a record and the equivalent function over string keys.
    package static func record(_ kind: RecordKind, names: [String], values: [ExprSyntax]) -> ExprSyntax? {
        guard names.count == values.count, !names.isEmpty, names.allSatisfy(isTLARecordFieldName) else { return nil }
        var template: TLASourceTemplate = "["
        for (index, (name, value)) in zip(names, values).enumerated() {
            template.append(index == 0 ? "" : ", ")
            template.append("\(name)\(kind.separator)")
            template.append(value)
        }
        template.append("]")
        return ExprSyntax.assembled(template)
    }

    package static func supportsRecord(_ kind: RecordKind, names: [String]) -> Bool {
        record(kind, names: names, values: Array(repeating: .boolean(true), count: names.count)) != nil
    }

    package static func tuple(_ elements: [Self]) -> Self {
        assembled(.list(elements, open: "<<", separator: ", ", close: ">>"))
    }

    package func applying(_ arguments: [Self], explicitEmptyList: Bool = false) throws -> Self {
        if arguments.isEmpty, !explicitEmptyList { return self }
        // Typed applications require a name and a nonempty argument list.
        guard !arguments.isEmpty, let callee = expression, callee.is(GeneralIdentifierExprSyntax.self) else {
            return .text("\(self)(\(arguments.map(\.description).joined(separator: ", ")))")
        }
        var template: TLASourceTemplate = "\(self)"
        template.append(.list(arguments, open: "(", separator: ", ", close: ")"))
        return Self.assembled(template)
    }

    package func parenthesized() -> Self {
        Self.assembled("(\(self))")
    }

    package func infix(_ operation: TLAInfixOperator, _ rhs: Self) -> Self {
        Self.assembled("\(self) \(raw: operation.rawValue) \(rhs)")
    }

    package func multiplying(_ rhs: Self) -> Self {
        // SANY rejects a bare unary minus to the right of multiplication.
        let isNegative = switch rhs {
        case .syntax(let expression): expression.isNegation
        case .text(let spelling): spelling.first == "-"
        }
        return infix(.multiply, isNegative ? rhs.parenthesized() : rhs)
    }

    package func prefixed(_ operation: TLAPrefixOperator, separator: String = "") -> Self {
        Self.assembled("\(raw: operation.rawValue + separator)\(self)")
    }

    package func ifThen(_ yes: Self, otherwise no: Self) -> Self {
        Self.assembled("(IF \(self) THEN \(yes) ELSE \(no))")
    }

    package func binding(_ name: String, to value: Self) throws -> Self {
        guard isTLADeclarationName(name) else { return .text("(LET \(name) == \(value) IN \(self))") }
        return Self.assembled("(LET \(raw: name) == \(value) IN \(self))")
    }

    package func quantified(
        _ quantifier: TLAQuantifier, name: String, in domain: Self, spacedColon: Bool,
        parenthesized: Bool = true
    ) throws -> Self {
        try quantified(quantifier, bindings: [(name, domain)], spacedColon: spacedColon, parenthesized: parenthesized)
    }

    package func quantified(
        _ quantifier: TLAQuantifier, bindings: [(String, Self)], spacedColon: Bool,
        parenthesized: Bool = true
    ) throws -> Self {
        var template: TLASourceTemplate = "\(raw: quantifier.rawValue) "
        for (index, (name, domain)) in bindings.enumerated() {
            template.append(index == 0 ? "" : ", ")
            template.append("\(name) \\in ")
            template.append(domain)
        }
        template.append(spacedColon ? " : " : ": ")
        template.append(self)
        if !bindings.allSatisfy({ isTLADeclarationName($0.0) }) { template.typed = false }
        let body = Self.assembled(template)
        return parenthesized ? body.parenthesized() : body
    }

    package static func joined(_ children: [Self], by operation: TLAInfixOperator) -> Self {
        assembled(.list(children, open: "", separator: " \(operation.rawValue) ", close: ""))
    }

    package static func orderedSet(_ elements: [Self]) -> Self {
        guard elements.allSatisfy({ $0.expression != nil }) else {
            // Raw symbols can contain non-ASCII text. Preserve Swift String ordering for those sets.
            return .text("{\(elements.map(\.description).sorted().joined(separator: ", "))}")
        }
        let ordered = orderedLiteralElements(elements.compactMap(\.expression)).map(Self.syntax)
        return set(ordered)
    }

    package static func set(_ elements: [Self]) -> Self {
        assembled(.list(elements, open: "{", separator: ", ", close: "}"))
    }

    package var domain: Self {
        Self.assembled("DOMAIN \(self)")
    }

    package var rangeFromOne: Self {
        Self.assembled("1..\(self)")
    }

    package subscript(index: Self) -> Self {
        get throws {
            Self.assembled("\(self)[\(index)]")
        }
    }

    package func membership(in set: Self) -> Self {
        infix(.member, set)
    }

    package func equal(to other: Self) -> Self {
        infix(.equal, other)
    }
}

/// Generated TLA+ that does not read back as the expression the compiler built.
package struct TLASyntaxAssemblyError: Error, CustomStringConvertible {
    package let spelling: String
    package var description: String {
        "generated TLA+ does not parse as one expression with its operands' grouping: \(spelling.prefix(400))"
    }
}

/// The record constructors that name their fields.
package enum RecordKind: Sendable {
    case literal, set

    var separator: String {
        switch self {
        case .literal: " |-> "
        case .set: " : "
        }
    }
}

/// The infix operators the compiler writes, spelled as SANY reads them.
package enum TLAInfixOperator: String, Sendable, CaseIterable {
    case power = "^", multiply = "*", divide = "/", subtract = "-", add = "+", range = ".."
    case intersection = "\\cap", union = "\\cup", equal = "=", notEqual = "/="
    case lessThan = "<", lessThanOrEqual = "<=", greaterThan = ">", greaterThanOrEqual = ">="
    case member = "\\in", notMember = "\\notin", subsetOrEqual = "\\subseteq"
    case and = "/\\", or = "\\/", equivalent = "<=>", leadsTo = "~>", implies = "=>"
    case setDifference = "\\", percent = "%", div = "\\div", o = "\\o", overrideFunction = "@@", mapTo = ":>"
}

/// The prefix operators the compiler writes.
package enum TLAPrefixOperator: String, Sendable, CaseIterable {
    case negative = "-", not = "~", unchanged = "UNCHANGED", enabled = "ENABLED"
    case subset = "SUBSET", union = "UNION", domain = "DOMAIN", always = "[]", eventually = "<>"
}

/// The bound quantifiers the compiler writes.
package enum TLAQuantifier: String, Sendable, CaseIterable {
    case universal = "\\A", existential = "\\E", choose = "CHOOSE"
}

/// TLA+ source with marked operands, written with string interpolation.
/// An interpolated `TLAExpressionSource` or `ExprSyntax` is an operand; `\(raw:)` and other values are text.
package struct TLASourceTemplate: ExpressibleByStringInterpolation, Sendable {
    package enum Piece: Sendable {
        case literal(String)
        case operand(TLAExpressionSource)
    }

    package private(set) var pieces: [Piece] = []
    /// False once an operand has no tree, or the caller knows the spelling has no tree.
    package var typed = true

    package init(stringLiteral value: String) { if !value.isEmpty { pieces = [.literal(value)] } }

    package init(stringInterpolation: Interpolation) { self = stringInterpolation.template }

    /// The spelling with every operand written out.
    package var text: String {
        pieces.map {
            switch $0 {
            case .literal(let text): text
            case .operand(let operand): operand.description
            }
        }.joined()
    }

    package var operandCount: Int {
        pieces.reduce(0) { count, piece in if case .operand = piece { count + 1 } else { count } }
    }

    package mutating func append(_ literal: String) {
        guard !literal.isEmpty else { return }
        if case .literal(let previous) = pieces.last {
            pieces[pieces.count - 1] = .literal(previous + literal)
        } else {
            pieces.append(.literal(literal))
        }
    }

    package mutating func append(_ operand: TLAExpressionSource) {
        if operand.expression == nil { typed = false }
        pieces.append(.operand(operand))
    }

    package mutating func append(_ operand: ExprSyntax) { append(.syntax(operand)) }

    package mutating func append(_ other: TLASourceTemplate) {
        for piece in other.pieces {
            switch piece {
            case .literal(let text): append(text)
            case .operand(let operand): pieces.append(.operand(operand))
            }
        }
        typed = typed && other.typed
    }

    package static func list(
        _ elements: [TLAExpressionSource], open: String, separator: String, close: String
    ) -> Self {
        var template = Self(stringLiteral: open)
        for (index, element) in elements.enumerated() {
            if index > 0 { template.append(separator) }
            template.append(element)
        }
        template.append(close)
        return template
    }

    package struct Interpolation: StringInterpolationProtocol {
        var template = TLASourceTemplate(stringLiteral: "")

        package init(literalCapacity: Int, interpolationCount: Int) {}

        package mutating func appendLiteral(_ literal: String) { template.append(literal) }

        package mutating func appendInterpolation(_ operand: TLAExpressionSource) { template.append(operand) }

        package mutating func appendInterpolation(_ operand: ExprSyntax) { template.append(operand) }

        package mutating func appendInterpolation(raw value: String) { template.append(value) }

        package mutating func appendInterpolation(_ value: String) { template.append(value) }

        package mutating func appendInterpolation(_ value: Int) { template.append(String(value)) }
    }
}

extension ExprSyntax {
    /// A reference to a declared name, or nil when the name is not an unreserved identifier.
    package static func reference(_ name: String) -> ExprSyntax? {
        guard isTLADeclarationName(name) else { return nil }
        return parsed(name)
    }

    package static func boolean(_ value: Bool) -> ExprSyntax {
        parsed(value ? "TRUE" : "FALSE")!
    }

    package static func integer<Value: BinaryInteger & ExpressibleByLiteralSyntax>(_ value: Value) -> ExprSyntax {
        ExprSyntax(literal: value)
    }

    /// The expression whose source is exactly `text`, when it parses without diagnostics.
    package static func parsed(_ text: String) -> ExprSyntax? {
        let expression = ExprSyntax(stringLiteral: text)
        // Surrounding trivia, such as a trailing comment, is source outside the expression.
        guard !expression.hasError, expression.description == text, expression.trimmedDescription == text else { return nil }
        return expression
    }

    /// Build the template's expression around its operand trees.
    ///
    /// The template is parsed with a placeholder name in each operand position, and each
    /// placeholder is then replaced by its operand. The parser never reads an operand again,
    /// so the depth of generated TLA+ is not bounded by the parser's nesting limit.
    /// The spelling must still read back as the same tree: the template is parsed a second
    /// time with each operand's outline, in which every bracketed part of the operand is
    /// one name, and each outline must stay one expression.
    package static func assembled(_ template: TLASourceTemplate) -> ExprSyntax? {
        var operands: [ExprSyntax] = []
        var skeleton = ""
        var outline = TLASourceOutline()
        for piece in template.pieces {
            switch piece {
            case .literal(let text):
                skeleton += text
                outline.text += text
            case .operand(let source):
                guard let operand = source.expression else { return nil }
                let name = TLASourceOutline.placeholder(operands.count)
                operands.append(operand)
                skeleton += name
                outline.append(operand)
            }
        }
        guard let parsedSkeleton = parsed(skeleton) else { return nil }
        if operands.isEmpty { return parsedSkeleton }
        if outline.needsCheck {
            guard let parsedOutline = parsed(outline.text) else { return nil }
            let spans = ExpressionSpans(viewMode: .sourceAccurate)
            spans.walk(parsedOutline)
            guard outline.operands.allSatisfy({ spans.ranges.contains([$0.lowerBound, $0.upperBound]) }) else { return nil }
        }
        let filler = PlaceholderFiller(operands)
        let result = filler.rewrite(parsedSkeleton).as(ExprSyntax.self)
        guard filler.filled == operands.count else { return nil }
        return result
    }

    package var isNegation: Bool {
        self.as(PrefixOperatorExprSyntax.self)?.operator.text == "-"
    }
}

/// The spelling of operands with each bracketed part replaced by a name. A bracketed part
/// cannot group with the text around it, so the outline groups as the full spelling does.
private struct TLASourceOutline {
    var text = ""
    var operands: [Range<Int>] = []
    var needsCheck = false

    static func placeholder(_ index: Int) -> String { "__SwiftTLAOperand\(index)" }

    mutating func append(_ operand: ExprSyntax) {
        let start = text.utf8.count
        if operand.isClosed {
            text += Self.placeholder(operands.count)
        } else {
            needsCheck = true
            let writer = OutlineWriter(viewMode: .sourceAccurate)
            writer.walk(operand)
            text += writer.text.trimmingTrivia(of: operand)
        }
        operands.append(start..<text.utf8.count)
    }
}

private final class OutlineWriter: SyntaxAnyVisitor {
    var text = ""
    var started = false

    override func visitAny(_ node: Syntax) -> SyntaxVisitorContinueKind {
        if let token = node.as(TokenSyntax.self) {
            text += token.description
            return .skipChildren
        }
        guard started, let expression = node.as(ExprSyntax.self), expression.isClosed else {
            started = true
            return .visitChildren
        }
        text += expression.leadingTrivia.description + "__SwiftTLAOutline" + expression.trailingTrivia.description
        return .skipChildren
    }
}

private extension String {
    /// The outline written without the operand's own leading and trailing trivia.
    func trimmingTrivia(of node: ExprSyntax) -> String {
        let leading = node.leadingTrivia.description.utf8.count
        let trailing = node.trailingTrivia.description.utf8.count
        let bytes = Array(utf8)
        return String(decoding: bytes[leading..<(bytes.count - trailing)], as: UTF8.self)
    }
}

extension ExprSyntax {
    /// Whether nothing around the expression can group with any part of it.
    var isClosed: Bool {
        switch kind {
        case .parenExpr, .tupleExpr, .setEnumerationExpr, .setOfAllExpr, .subsetOfExpr, .recordConstructorExpr,
             .recordSetExpr, .functionConstructorExpr, .functionSetExpr, .exceptExpr, .numberLiteralExpr,
             .stringLiteralExpr, .realLiteralExpr:
            return true
        case .generalIdentifierExpr:
            return self.as(GeneralIdentifierExprSyntax.self)?.prefixElements.isEmpty ?? false
        default:
            return false
        }
    }
}

private final class PlaceholderFiller: SyntaxRewriter {
    let operands: [ExprSyntax]
    var filled = 0

    init(_ operands: [ExprSyntax]) {
        self.operands = operands
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: GeneralIdentifierExprSyntax) -> ExprSyntax {
        guard let name = node.name?.text else { return super.visit(node) }
        guard node.prefixElements.isEmpty, name.hasPrefix("__SwiftTLAOperand"),
              let index = Int(name.dropFirst("__SwiftTLAOperand".count)), operands.indices.contains(index) else {
            return super.visit(node)
        }
        filled += 1
        return operands[index]
            .with(\.leadingTrivia, node.leadingTrivia + operands[index].leadingTrivia)
            .with(\.trailingTrivia, operands[index].trailingTrivia + node.trailingTrivia)
    }
}

private final class ExpressionSpans: SyntaxAnyVisitor {
    var ranges: Set<[Int]> = []

    override func visitAny(_ node: Syntax) -> SyntaxVisitorContinueKind {
        if node.is(ExprSyntax.self) {
            ranges.insert([node.positionAfterSkippingLeadingTrivia.utf8Offset,
                           node.endPositionBeforeTrailingTrivia.utf8Offset])
        }
        return .visitChildren
    }
}

extension TLAExpressionSource {
    package func containsBinderSpelling(_ name: String) -> Bool {
        switch self {
        case .syntax(let syntax):
            // Tokens are separated by punctuation or whitespace wherever a binder name could occur.
            return syntax.tokens(viewMode: .sourceAccurate).contains { $0.text.contains(name) }
        case .text(let spelling): return spelling.contains(name)
        }
    }
}

/// Match the lexical order of complete ASCII spellings across token boundaries in TLA+ and CFG sets.
package func orderedLiteralElements<Node: SyntaxProtocol>(_ elements: [Node]) -> [Node] {
    let keyed = elements.map { ($0, $0.trimmedDescription) }
    return keyed.sorted { $0.1.utf8.lexicographicallyPrecedes($1.1.utf8) }.map(\.0)
}
