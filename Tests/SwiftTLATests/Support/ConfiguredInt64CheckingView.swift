import TLAPlusParser
import TLAPlusSyntax
import SwiftTLA
import SwiftTLAIntegerEncoding

typealias ConfiguredInt64 = ConfiguredInteger

extension ConfiguredInt64 {
    /// Decode the configured view used by mathematical source checks. The actual
    /// helper block has to match before any of its callers can change meaning.
    static func checkingModuleView(_ text: String) throws -> String {
        try checkingModuleComponents(text).view
    }

    static func checkingModuleComponents(_ text: String) throws -> (wire: Self?, view: String) {
        guard isDeclared(in: text) else { return (nil, text) }
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        let markers = lines.dropFirst().prefix(while: { $0.hasPrefix("\\*") })
            .indices.filter { lines[$0] == Substring(declaration) }
        guard markers.count == 1, let marker = markers.first else { throw invalidCheckingView() }
        lines.remove(at: marker)
        let body = lines.joined(separator: "\n")
        let bytes = Array(body.utf8)
        let file = Parser.parse(source: body)
        guard !file.hasError else { throw invalidCheckingView() }
        // A copy in a comment, or a longer definition sharing the expected prefix,
        // is not the local arithmetic instance selected by this module.
        let locals = file.module.units.filter(\.isLocal)
        let localDefinitions = Set(locals.compactMap { $0.as(OperatorDeclSyntax.self)?.definedName })
        let helpers = try locals.compactMap { local -> (Self, Range<AbsolutePosition>)? in
            guard let instance = local.as(ModuleDefinitionDeclSyntax.self),
                  instance.instantiation.moduleName.text == "Integers" else { return nil }
            let name = instance.signature.name.text
            guard name.hasSuffix("Math"), name.count > 4 else { return nil }
            let prefix = String(name.dropLast(4))
            let base = ConfiguredInt64(prefix: prefix)
            let wire = ConfiguredInt64(prefix: prefix, hasSubtraction: localDefinitions.contains(base.subtract),
                hasMultiplication: localDefinitions.contains(base.multiply))
            let start = local.positionAfterSkippingLeadingTrivia
            let definitions = try wire.definitions.utf8
            let end = start.advanced(by: definitions.count)
            guard end.utf8Offset <= bytes.count,
                  bytes[start.utf8Offset..<end.utf8Offset].elementsEqual(definitions),
                  locals.contains(where: { $0.endPositionBeforeTrailingTrivia == end }) else { return nil }
            return (wire, start..<end)
        }
        guard helpers.count == 1, let (wire, range) = helpers.first else { throw invalidCheckingView() }
        // The view defines the Swift Int checks where the helpers were, under names the module does not use.
        let names = Set(file.tokens(viewMode: .sourceAccurate).map(\.text))
        return (wire, try wire.decode(Syntax(file), bytes: bytes, removing: range,
            arithmetic: SwiftArithmeticOperators(reserving: names)))
    }

    /// The text overload is for an existing source boundary. Compiled operands
    /// that already have a syntax tree keep their positioned children.
    func checkingView(_ text: String) throws -> String {
        guard let parsed = ExprSyntax.parsed(text) else { throw Self.invalidCheckingView() }
        return try checkingView(parsed)
    }

    func checkingView(_ expression: ExprSyntax) throws -> String {
        try decode(Syntax(expression), bytes: expression.syntaxTextBytes)
    }

    private enum DecodeStep {
        case visit(Syntax)
        case apply(OperatorApplicationExprSyntax, String, Int)
    }

    /// The parser supplies argument boundaries, including commas nested in binders.
    /// Collapse each call after its operands and copy every untouched byte verbatim.
    private func decode(
        _ root: Syntax, bytes: [UInt8], removing helpers: Range<AbsolutePosition>? = nil,
        arithmetic: SwiftArithmeticOperators = SwiftArithmeticOperators(reserving: [])
    ) throws -> String {
        var operators = [add: "+", less: "<", lessEqual: "<=", greater: ">", greaterEqual: ">="]
        var guards: [String: SwiftArithmeticOperators.Check] = [canAdd: .add]
        if hasSubtraction {
            operators[subtract] = "-"
            guards[canSubtract] = .subtract
        }
        if hasMultiplication {
            operators[multiply] = "*"
            guards[canMultiply] = .multiply
        }
        let names = Set(operators.keys).union(guards.keys).union([inRange])
        let internalNames: Set<String> = [subtract, canSubtract, multiply, canMultiply, multiplyOutcome]
        let marker = "\"\(Self.tag)\""
        var edits: [SourceEdit] = []
        var pending: [DecodeStep] = [.visit(root)]
        let start = root.position.utf8Offset

        func render(_ range: Range<AbsolutePosition>, _ changes: ArraySlice<SourceEdit>) -> String {
            var output: [UInt8] = []
            var cursor = range.lowerBound.utf8Offset - start
            for edit in changes {
                output += bytes[cursor..<(edit.range.lowerBound.utf8Offset - start)]
                output += edit.replacementBytes
                cursor = edit.range.upperBound.utf8Offset - start
            }
            output += bytes[cursor..<(range.upperBound.utf8Offset - start)]
            return String(decoding: output, as: UTF8.self)
        }

        while let step = pending.popLast() {
            switch step {
            case .visit(let node):
                if let helpers, node.is(DeclSyntax.self), helpers.contains(node.positionAfterSkippingLeadingTrivia) {
                    if node.positionAfterSkippingLeadingTrivia == helpers.lowerBound {
                        edits.append(SourceEdit(range: helpers, replacement: ""))
                    }
                } else if let call = node.as(OperatorApplicationExprSyntax.self),
                          let name = call.callee.referenceName, names.contains(name) {
                    guard call.arguments.arguments.count == (name == inRange ? 1 : 2) else { throw Self.invalidCheckingView() }
                    pending.append(.apply(call, name, edits.count))
                    for argument in call.arguments.arguments.reversed() { pending.append(.visit(Syntax(argument.value))) }
                } else if let product = node.as(InfixOperatorExprSyntax.self),
                          let interval = try Self.checkedIntegerProduct(product, marker: marker) {
                    edits.append(SourceEdit(range: product.trimmedRange, replacement: interval))
                } else if let tuple = node.as(TupleExprSyntax.self),
                          let tag = tuple.elements.first?.expression, tag.is(StringLiteralExprSyntax.self),
                          tag.trimmedDescription == marker {
                    let operands = tuple.elements.map(\.expression)
                    let limbs = operands.dropFirst().compactMap { field -> Int? in
                        let text = field.trimmedDescription
                        guard let number = Int(text), String(number) == text else { return nil }
                        return number
                    }
                    guard operands.count == 5, let value = Self.checkedLiteralValue(limbs) else {
                        throw Self.invalidCheckingView()
                    }
                    edits.append(SourceEdit(range: tuple.trimmedRange,
                        replacement: CheckedIntegerSyntax.checkedIntegerLiteral(value)))
                } else if let token = node.as(TokenSyntax.self) {
                    guard token.text != marker, !names.contains(token.text), !internalNames.contains(token.text) else {
                        throw Self.invalidCheckingView()
                    }
                } else {
                    for child in node.children(viewMode: .sourceAccurate).reversed() { pending.append(.visit(child)) }
                }

            case .apply(let call, let name, let index):
                var children = edits[index...]
                let operands = call.arguments.arguments.map { operand in
                    // The argument's own range ends before its separating comma.
                    let range = operand.value.trimmedRange
                    let changes = children.prefix { $0.range.lowerBound < range.upperBound }
                    children.removeFirst(changes.count)
                    return render(range, changes)
                }
                let replacement: String
                if name == inRange {
                    replacement = CheckedIntegerSyntax.initialIntStatePredicate(named: operands[0])
                } else if let op = operators[name] {
                    replacement = "(\(operands[0]) \(op) \(operands[1]))"
                } else if let check = guards[name] {
                    let sources = try operands.map { operand throws(TLASyntaxAssemblyError) in
                        guard let expression = ExprSyntax.parsed(operand) else { throw TLASyntaxAssemblyError(spelling: operand) }
                        return TLAExpressionSource.syntax(expression)
                    }
                    replacement = try arithmetic.check(check, sources).description
                } else {
                    throw Self.invalidCheckingView()
                }
                edits.removeSubrange(index...)
                edits.append(SourceEdit(range: call.trimmedRange, replacement: replacement))
            }
        }
        if let helpers, let index = edits.firstIndex(where: { $0.range == helpers }) {
            edits[index] = SourceEdit(range: helpers, replacement: arithmetic.definitions.joined(separator: "\n"))
        }
        return render(root.range, edits[...])
    }

    /// Each product of a configured range denotes a contiguous interval of words.
    /// Products that would leave a hole between values cannot be read as an integer range.
    private static func checkedIntegerProduct(_ product: InfixOperatorExprSyntax, marker: String) throws -> String? {
        guard product.operator.text == "\\X" else { return nil }
        var pending = [product.rightOperand, product.leftOperand]
        var factors: [ExprSyntax] = []
        while let factor = pending.popLast() {
            if let nested = factor.as(InfixOperatorExprSyntax.self), nested.operator.text == "\\X" {
                pending.append(nested.rightOperand)
                pending.append(nested.leftOperand)
            } else {
                factors.append(factor)
            }
        }
        guard let tagSet = factors.first?.as(SetEnumerationExprSyntax.self),
              tagSet.elements.first?.expression.trimmedDescription == marker else { return nil }
        guard tagSet.elements.count == 1, factors.count == 5 else { throw invalidCheckingView() }

        func ungrouped(_ expression: ExprSyntax) -> ExprSyntax {
            var result = expression
            while let group = result.as(ParenExprSyntax.self) { result = group.expression }
            return result
        }
        func integer(_ syntax: ExprSyntax) -> Int? {
            let text = ungrouped(syntax).trimmedDescription
            return Int(text).flatMap { String($0) == text ? $0 : nil }
        }
        let fields = try factors.dropFirst().map { expression -> ClosedRange<Int> in
            let field = ungrouped(expression)
            if let set = field.as(SetEnumerationExprSyntax.self), set.elements.count == 1,
               let element = set.elements.first, let value = integer(element.expression) {
                return value...value
            }
            guard let interval = field.as(InfixOperatorExprSyntax.self), interval.operator.text == "..",
                  let low = integer(interval.leftOperand), let high = integer(interval.rightOperand), low < high else {
                throw invalidCheckingView()
            }
            return low...high
        }
        if let varying = fields.firstIndex(where: { $0.lowerBound != $0.upperBound }),
           !fields.dropFirst(varying + 1).allSatisfy({ $0 == 0...65535 }) {
            throw invalidCheckingView()
        }
        guard let low = checkedLiteralValue(fields.map(\.lowerBound)), let high = checkedLiteralValue(fields.map(\.upperBound)) else {
            throw invalidCheckingView()
        }
        let first = CheckedIntegerSyntax.checkedIntegerLiteral(low)
        let last = CheckedIntegerSyntax.checkedIntegerLiteral(high)
        return low == high ? "{\(first)}" : "\(first)..\(last)"
    }

    private static func checkedLiteralValue(_ limbs: [Int]) -> Int? {
        guard limbs.count == 4, let high = Int16(exactly: limbs[0]),
              let first = UInt16(exactly: limbs[1]), let second = UInt16(exactly: limbs[2]),
              let low = UInt16(exactly: limbs[3]) else { return nil }
        let bits = UInt64(UInt16(bitPattern: high)) << 48 | UInt64(first) << 32
            | UInt64(second) << 16 | UInt64(low)
        return Int(exactly: Int64(bitPattern: bits))
    }

    static func invalidCheckingView() -> CompilationDiagnostic {
        .init(code: .unsupportedGeneratedValueShape, stage: .lowering,
              path: "nativeMachine.rendering.configuredInt64",
              expected: "a statically resolved native Swift value shape",
              actual: "expected canonical configured integer literals and calls with a matching emitted helper definition",
              nextSafeAction: "Use a concrete typed value and an operation supported by native machine generation.")
    }
}
