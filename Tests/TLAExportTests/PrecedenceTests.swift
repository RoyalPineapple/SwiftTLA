import SwiftTLAExport
import TLAPlusParser
import TLAPlusSyntax
import TLAPlusSyntaxBuilder
import Testing

/// The builder's bracket rule checked against the library's parser, which is a port of SANY's.
///
/// For every pair of operators and each side, the test builds the nested expression twice: once
/// through the builder, and once as plain text with no brackets. The builder's text must parse
/// back to the tree that was built. And the builder may have added a bracket only where the
/// plain text does not parse to that tree, so it adds none that precedence does not need.
@Suite struct PrecedenceTests {
    static let a = TLA.name(TLAName("a")!)
    static let b = TLA.name(TLAName("b")!)
    static let c = TLA.name(TLAName("c")!)

    @Test(arguments: TLAInfixOperator.allCases)
    func infixUnderInfix(parent: TLAInfixOperator) {
        for child in TLAInfixOperator.allCases {
            let inner = TLA.infix(child, Self.a, Self.b)
            check(.infix(parent, inner, Self.c),
                plain: "a \(child.rawValue) b \(parent.rawValue) c", "\(child.rawValue) left of \(parent.rawValue)")
            let right = TLA.infix(child, Self.b, Self.c)
            check(.infix(parent, Self.a, right),
                plain: "a \(parent.rawValue) b \(child.rawValue) c", "\(child.rawValue) right of \(parent.rawValue)")
        }
    }

    @Test(arguments: TLAPrefixOperator.allCases)
    func prefixAndInfix(prefix: TLAPrefixOperator) {
        let gap = prefix.rawValue.first!.isLetter ? " " : ""
        // SUBSET, UNION and DOMAIN are bracketed for SANY before and after its 2026 change (see `TLAOperators`),
        // so the library parser alone cannot say which of their brackets are needless.
        let twoReadings: Set<TLAPrefixOperator> = [.powerSet, .bigUnion, .domain]
        for infix in TLAInfixOperator.allCases {
            let plain: String? = twoReadings.contains(prefix) ? nil : "\(prefix.rawValue)\(gap)a \(infix.rawValue) b"
            check(.prefix(prefix, .infix(infix, Self.a, Self.b)), plain: plain, "\(infix.rawValue) under \(prefix.rawValue)")
            check(.infix(infix, .prefix(prefix, Self.a), Self.b), plain: plain, "\(prefix.rawValue) left of \(infix.rawValue)")
            // No needless-bracket check here: see `prefixOnTheRightIsBracketedUnlessItBindsTighter`.
            check(.infix(infix, Self.a, .prefix(prefix, Self.b)), plain: nil, "\(prefix.rawValue) right of \(infix.rawValue)")
        }
        for inner in TLAPrefixOperator.allCases {
            let innerGap = inner.rawValue.first!.isLetter ? " " : ""
            check(.prefix(prefix, .prefix(inner, Self.a)),
                plain: "\(prefix.rawValue)\(gap)\(inner.rawValue)\(innerGap)a", "\(inner.rawValue) under \(prefix.rawValue)")
        }
    }

    @Test func anEmptyRecordHasOnePossibleValue() {
        let value = TLA.record([])
        let domain = TLA.recordSet([])
        #expect(value.text == "<<>>")
        #expect(domain.text == "{<<>>}")
        check(.infix(.isIn, value, domain), plain: nil, "empty record membership")
    }

    @Test func primeAndApplication() {
        for infix in TLAInfixOperator.allCases {
            check(.infix(infix, .prime(Self.a), Self.b), plain: "a' \(infix.rawValue) b", "prime left of \(infix.rawValue)")
            check(.infix(infix, Self.a, .prime(Self.b)), plain: "a \(infix.rawValue) b'", "prime right of \(infix.rawValue)")
            check(.prime(.infix(infix, Self.a, Self.b)), plain: "a \(infix.rawValue) b'", "\(infix.rawValue) under prime")
            check(.apply(.infix(infix, Self.a, Self.b), [Self.c]), plain: "a \(infix.rawValue) b[c]", "\(infix.rawValue) applied")
        }
        check(.prime(.apply(Self.a, [Self.b])), plain: "a[b]'", "application under prime")
        check(.apply(.apply(Self.a, [Self.b]), [Self.c]), plain: "a[b][c]", "application of application")
    }

    /// SANY accepts `a * ~b`, but whatever is written after it then falls under the `~`:
    /// `a * ~b + c` reads as `a * ~(b + c)`. So a prefix operator on the right is left bare only
    /// when it binds tighter than the operator before it, and no later text can be captured.
    @Test func prefixOnTheRightIsBracketedUnlessItBindsTighter() {
        let product = TLA.infix(.times, Self.a, .prefix(.not, Self.b))
        #expect(product.text == "a * (~b)")
        check(.infix(.plus, product, Self.c), plain: nil, "sum after a product ending in ~")
        #expect(TLA.infix(.and, Self.a, .prefix(.not, Self.b)).text == "a /\\ ~b")
        #expect(TLA.infix(.isIn, Self.a, .prefix(.powerSet, Self.b)).text == "a \\in SUBSET b")
        #expect(TLA.infix(.plus, Self.a, .prefix(.negate, Self.b)).text == "a + -b")
        #expect(TLA.infix(.implies, Self.a, .prefix(.always, Self.b)).text == "a => []b")
    }

    @Test func setPrefixOperatorsAreBracketedForBothSANYReadings() {
        #expect(TLA.prefix(.powerSet, .infix(.plus, Self.a, Self.b)).text == "SUBSET (a + b)")
        #expect(TLA.prefix(.powerSet, .infix(.union, Self.a, Self.b)).text == "SUBSET (a \\union b)")
        #expect(TLA.infix(.union, .prefix(.powerSet, Self.a), Self.b).text == "(SUBSET a) \\union b")
        #expect(TLA.infix(.plus, .prefix(.domain, Self.a), Self.b).text == "(DOMAIN a) + b")
        #expect(TLA.infix(.isIn, Self.a, .prefix(.powerSet, Self.b)).text == "a \\in SUBSET b")
        #expect(TLA.infix(.equal, .prefix(.domain, Self.a), Self.b).text == "DOMAIN a = b")
        #expect(TLA.prefix(.domain, .apply(Self.a, [Self.b])).text == "DOMAIN a[b]")
    }

    @Test func openFormsAreBracketedAsOperands() {
        let choice = TLA.ifThenElse(Self.a, Self.b, Self.c)
        #expect(TLA.infix(.plus, choice, Self.a).text == "(IF a THEN b ELSE c) + a")
        #expect(TLA.infix(.plus, Self.a, choice).text == "a + (IF a THEN b ELSE c)")
        #expect(TLA.ifThenElse(choice, Self.a, choice).text == "IF IF a THEN b ELSE c THEN a ELSE IF a THEN b ELSE c")
        #expect(TLA.set([choice, Self.a]).text == "{IF a THEN b ELSE c, a}")
    }

    @Test func familiarExpressionsCarryNoNeedlessBrackets() {
        let count = TLA.name(TLAName("count")!), amount = TLA.name(TLAName("amount")!), limit = TLA.name(TLAName("limit")!)
        #expect(TLA.infix(.lessOrEqual, .infix(.plus, count, amount), limit).text == "count + amount <= limit")
        #expect(TLA.infix(.equal, .prime(count), .infix(.plus, count, amount)).text == "count' = count + amount")
        #expect(TLA.infix(.times, .infix(.plus, Self.a, Self.b), Self.c).text == "(a + b) * c")
        #expect(TLA.infix(.plus, Self.a, .infix(.times, Self.b, Self.c)).text == "a + b * c")
        #expect(TLA.infix(.and, .infix(.and, Self.a, Self.b), Self.c).text == "a /\\ b /\\ c")
        #expect(TLA.infix(.or, .infix(.and, Self.a, Self.b), Self.c).text == "(a /\\ b) \\/ c")
        #expect(TLA.infix(.times, Self.a, .int(-2)).text == "a * (-2)")
        #expect(TLA.int(-2).text == "-2")
        #expect(TLA.call(TLAName("Max")!, [Self.a, .infix(.plus, Self.b, Self.c)]).text == "Max(a, b + c)")
        #expect(TLA.infix(.isIn, Self.a, .infix(.range, .int(1), .int(3))).text == "a \\in 1..3")
    }

    @Test func namesAreChecked() {
        #expect(TLAName("count") != nil)
        #expect(TLAName("IF") == nil)
        #expect(TLAName("two words") == nil)
        #expect(TLAName("") == nil)
    }

    /// `built` must print to text that parses to its own tree; and if `plain` already parses to
    /// that tree, the builder must have produced exactly `plain`.
    private func check(_ built: TLA, plain: String?, _ label: String, sourceLocation: Testing.SourceLocation = #_sourceLocation) {
        let wanted = shape(built.syntax)
        let reparsed = ExprSyntax(stringLiteral: built.text)
        #expect(!reparsed.hasError, "\(label): `\(built.text)` does not parse", sourceLocation: sourceLocation)
        #expect(shape(reparsed) == wanted, "\(label): `\(built.text)` parses to a different tree", sourceLocation: sourceLocation)
        guard let plain else { return }
        let unbracketed = ExprSyntax(stringLiteral: plain)
        if !unbracketed.hasError, unbracketed.description == plain, shape(unbracketed) == wanted {
            // Spacing is not the subject here (`1..3` is written tight), only brackets.
            let brackets = built.text.filter { $0 == "(" }.count
            #expect(brackets == 0, "\(label): a needless bracket in `\(built.text)`", sourceLocation: sourceLocation)
        }
    }

    /// The tree without brackets and spacing, as nested lists of token texts.
    private func shape(_ node: some SyntaxProtocol) -> String {
        if let paren = node.as(ParenExprSyntax.self) { return shape(paren.expression) }
        if let token = node.as(TokenSyntax.self) { return token.text }
        let children = node.children(viewMode: .sourceAccurate).map { shape($0) }
        return children.count == 1 ? children[0] : "[" + children.joined(separator: " ") + "]"
    }
}
