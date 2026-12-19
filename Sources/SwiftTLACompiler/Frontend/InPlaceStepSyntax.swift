import SwiftSyntax
import SwiftTLACompilerSupport

/// The steps of an authored struct that a run to completion can take on the state it holds, in place.
///
/// A step changes the author's struct as it runs. A machine that takes the step on the struct it holds, instead of on
/// a copy, keeps no state from before the step. So the step must not fail after it has written: a refusal or a thrown
/// error after a write would leave the step half applied. Swift marks every such point with `try`: `try #when`,
/// `try #oneOf` and each call of a throwing method. The reader takes a step in place when its body is a run of
/// `try #when(condition)` statements whose conditions only read, followed by statements with no `try`, `throw` or
/// `await`. A choice needs `try #oneOf`, so such a step has no choice and at most one outcome.
///
/// The reader works on the authored source, before `ThrowingActionSyntax` blanks its `try`s. A trap, such as an
/// overflow or an index past the end, stops the program wherever it happens, so it is no point of failure here.
/// When the reader cannot tell that a statement only reads, the step keeps the copy that `send` takes.
enum InPlaceStepSyntax {
    /// The names of the methods of `model` whose body has every refusal and throw before its first write.
    ///
    /// `randomElement(from:)` and `printValue` remember their calls across the runs of one step in a scope that only
    /// the step through `send` opens. A model that calls them anywhere keeps every step on that path.
    static func methods(of model: StructDeclSyntax) -> Set<String> {
        let scoped: Set<String> = ["randomElement", "printValue"]
        guard !model.memberBlock.tokens(viewMode: .sourceAccurate).contains(where: { scoped.contains($0.text) }) else { return [] }
        var names: Set<String> = []
        for member in model.memberBlock.members {
            guard let function = member.decl.as(FunctionDeclSyntax.self), let body = function.body,
                  !function.modifiers.contains(where: { ["static", "class"].contains($0.name.text) }),
                  refusesBeforeWriting(body.statements) else { continue }
            names.insert(function.name.text)
        }
        return names
    }

    /// The empty value of each state field declared with an array, set or dictionary type, by name.
    static func emptyValues(of fields: [MemberBlockItemSyntax]) -> [String: String] {
        var values: [String: String] = [:]
        for field in fields {
            guard let binding = field.decl.as(VariableDeclSyntax.self)?.bindings.first,
                  let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.sourceIdentifierName,
                  let type = binding.typeAnnotation?.type, let empty = emptyValue(of: type) else { continue }
            values[name] = empty
        }
        return values
    }

    private static func emptyValue(of type: TypeSyntax) -> String? {
        if type.is(ArrayTypeSyntax.self) { return "[]" }
        if type.is(DictionaryTypeSyntax.self) { return "[:]" }
        guard let named = type.as(IdentifierTypeSyntax.self), named.genericArgumentClause != nil else { return nil }
        switch named.name.text {
        case "Array", "Set": return "[]"
        case "Dictionary": return "[:]"
        default: return nil
        }
    }

    /// Whether `statements` are a run of guards that only read, then statements that cannot refuse or throw.
    static func refusesBeforeWriting(_ statements: CodeBlockItemListSyntax) -> Bool {
        var rest = statements[...]
        while let first = rest.first, isReadingGuard(first) { rest = rest.dropFirst() }
        let failing: Set<TokenKind> = [.keyword(.try), .keyword(.throw), .keyword(.await)]
        return rest.allSatisfy { item in !item.tokens(viewMode: .sourceAccurate).contains { failing.contains($0.tokenKind) } }
    }

    /// `try #when(condition)` whose condition reads and writes nothing.
    private static func isReadingGuard(_ item: CodeBlockItemSyntax) -> Bool {
        let expression = item.item.as(ExprSyntax.self) ?? item.item.as(ExpressionStmtSyntax.self)?.expression
        guard let attempt = expression?.as(TryExprSyntax.self), attempt.questionOrExclamationMark == nil,
              let word = attempt.expression.as(MacroExpansionExprSyntax.self),
              "#" + word.macroName.text == ModelPrimitive.when.rawValue, word.genericArgumentClause == nil,
              word.trailingClosure == nil, word.additionalTrailingClosures.isEmpty,
              word.arguments.count == 1, let condition = word.arguments.first, condition.label == nil else { return false }
        return PlainRead.holds(in: condition.expression)
    }
}

/// An expression that reads and writes nothing: no call, which could reach a mutating method or a choice, no
/// closure, no `&`, no assignment and no operator outside the comparisons, logic and arithmetic of the model words.
private final class PlainRead: SyntaxVisitor {
    private static let infixOperators: Set<String> = ["==", "!=", "<", "<=", ">", ">=", "&&", "||", "+", "-", "*", "/", "%",
        "..<", "...", "??"]
    private static let prefixOperators: Set<String> = ["!", "-"]
    private var readsOnly = true

    static func holds(in expression: ExprSyntax) -> Bool {
        let reader = PlainRead(viewMode: .sourceAccurate)
        reader.walk(expression)
        return reader.readsOnly
    }

    private func reject() -> SyntaxVisitorContinueKind {
        readsOnly = false
        return .skipChildren
    }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind { reject() }
    override func visit(_ node: MacroExpansionExprSyntax) -> SyntaxVisitorContinueKind { reject() }
    override func visit(_ node: ClosureExprSyntax) -> SyntaxVisitorContinueKind { reject() }
    override func visit(_ node: InOutExprSyntax) -> SyntaxVisitorContinueKind { reject() }
    override func visit(_ node: AssignmentExprSyntax) -> SyntaxVisitorContinueKind { reject() }
    override func visit(_ node: TryExprSyntax) -> SyntaxVisitorContinueKind { reject() }
    override func visit(_ node: AwaitExprSyntax) -> SyntaxVisitorContinueKind { reject() }
    override func visit(_ node: PostfixOperatorExprSyntax) -> SyntaxVisitorContinueKind { reject() }

    override func visit(_ node: BinaryOperatorExprSyntax) -> SyntaxVisitorContinueKind {
        Self.infixOperators.contains(node.operator.text) ? .visitChildren : reject()
    }

    override func visit(_ node: PrefixOperatorExprSyntax) -> SyntaxVisitorContinueKind {
        Self.prefixOperators.contains(node.operator.text) ? .visitChildren : reject()
    }
}
