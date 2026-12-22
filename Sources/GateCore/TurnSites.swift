import SwiftSyntax
import SwiftTLACheckedModel

/// The assertions and choice arms a turn reaches. A sibling type can keep the
/// turn's body unresolved in a single declaration, so these come from the
/// statements themselves. Both readings of the declaration find the same sites.
struct TurnSites {
    private let expressions: ExprReader
    private let helpers: [String: FunctionDeclSyntax]
    private let methods: [String: FunctionDeclSyntax]
    private(set) var assertions: Set<SourceSpan> = []
    private(set) var arms: [SourceSpan] = []
    /// The first assertion the turn reaches that the machine could not check before running the author's step.
    private(set) var refused: (node: Syntax, message: String)?
    private var expanding: Set<String> = []

    init(helpers: [String: FunctionDeclSyntax], methods: [String: FunctionDeclSyntax] = [:], expressions: ExprReader) {
        self.helpers = helpers
        self.methods = methods
        self.expressions = expressions
    }

    /// The first assertion `step` can reach that the machine cannot check first. It needs only the model's own
    /// declaration, so the attached macro refuses it even when a sibling the body names is out of view.
    static func refusal(in step: FunctionDeclSyntax, of model: StructDeclSyntax) -> (node: Syntax, message: String)? {
        guard let body = step.body else { return nil }
        var sites = TurnSites(helpers: helpers(of: model), methods: methods(of: model), expressions: ExprReader(file: ""))
        sites.read(body.statements)
        return sites.refused
    }

    /// Every instance method of the model, by name.
    static func methods(of declaration: StructDeclSyntax) -> [String: FunctionDeclSyntax] {
        let methods = declaration.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }.filter { method in
            !method.modifiers.contains { $0.name.tokenKind == .keyword(.static) }
        }
        return Dictionary(methods.map { ($0.name.text, $0) }) { first, _ in first }
    }

    /// The private methods a step can call as a statement.
    static func helpers(of declaration: StructDeclSyntax) -> [String: FunctionDeclSyntax] {
        let methods = declaration.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }.filter(Gate.runsAsStatement)
        return Dictionary(methods.map { ($0.name.text, $0) }) { first, _ in first }
    }

    /// `assert(test)` or `Swift.assert(test)`, unless a method of the model takes the plain name.
    static func assertion(_ expression: ExprSyntax, helpers: [String: FunctionDeclSyntax]) -> ExprSyntax? {
        guard case .site(let test)? = Gate.Assertion(expression, modelNamesAssert: helpers["assert"] != nil) else { return nil }
        return test
    }

    static func call(_ expression: ExprSyntax, helpers: [String: FunctionDeclSyntax]) -> (name: TokenSyntax, method: FunctionDeclSyntax)? {
        guard let callee = expression.as(FunctionCallExprSyntax.self)?.calledExpression else { return nil }
        let name: TokenSyntax
        if let reference = callee.as(DeclReferenceExprSyntax.self) {
            name = reference.baseName
        } else if let member = callee.as(MemberAccessExprSyntax.self),
                  member.base?.as(DeclReferenceExprSyntax.self)?.baseName.tokenKind == .keyword(.self) {
            name = member.declName.baseName
        } else { return nil }
        return helpers[name.text].map { (name, $0) }
    }

    /// The statement's expression, without the `try` that marks a call which can refuse.
    static func expression(_ item: CodeBlockItemSyntax) -> ExprSyntax? {
        let value = item.item.as(ExprSyntax.self) ?? item.item.as(ExpressionStmtSyntax.self)?.expression
        guard let attempt = value?.as(TryExprSyntax.self), attempt.questionOrExclamationMark == nil else { return value }
        return attempt.expression
    }

    /// `chosen` holds the names whose value came from a `#oneOf` earlier in the step.
    mutating func read(_ items: some Sequence<CodeBlockItemSyntax>, chosen: Set<String> = []) {
        var chosen = chosen
        for item in items {
            if let declaration = item.item.as(VariableDeclSyntax.self) {
                for binding in declaration.bindings {
                    guard let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text else { continue }
                    if let value = binding.initializer?.value, observesChoice(value, chosen) { chosen.insert(name) } else { chosen.remove(name) }
                }
            } else if let statement = item.item.as(GuardStmtSyntax.self) {
                let observes = conditions(statement.conditions, &chosen)
                if observes { arm(from: statement.guardKeyword, through: statement.conditions) }
                if observes { arm(from: statement.elseKeyword, through: statement.elseKeyword) }
                read(statement.body.statements, chosen: chosen)
            } else if let expression = Self.expression(item) {
                read(expression, item: item, chosen: chosen)
            }
        }
    }

    private mutating func read(_ expression: ExprSyntax, item: CodeBlockItemSyntax, chosen: Set<String>) {
        switch Gate.Assertion(expression, modelNamesAssert: methods["assert"] != nil || helpers["assert"] != nil) {
        case .site?:
            assertions.insert(expressions.span(item))
            return
        case .malformed?:
            refuse(expression, Gate.Assertion.malformedMessage)
            return
        case .shadowed? where helpers["assert"] == nil:
            refuse(expression, Gate.Assertion.shadowedMessage)
            return
        case .shadowed?, nil: break
        }
        checkEscapes(in: item)
        if let (name, method) = Self.call(expression, helpers: helpers), let call = expression.as(FunctionCallExprSyntax.self) {
            guard let body = method.body, expanding.insert(name.text).inserted else { return }
            defer { expanding.remove(name.text) }
            let parameters = zip(method.signature.parameterClause.parameters, call.arguments).compactMap { parameter, argument in
                observesChoice(argument.expression, chosen) ? (parameter.secondName ?? parameter.firstName).text : nil
            }
            read(body.statements, chosen: Set(parameters))
        } else if let branch = expression.as(IfExprSyntax.self) {
            read(branch, chosen: chosen, followsChoice: false)
        } else if let choice = expression.as(SwitchExprSyntax.self) {
            let observes = observesChoice(choice.subject, chosen)
            for case .switchCase(let entry) in choice.cases {
                if observes, let keyword = entry.label.firstToken(viewMode: .sourceAccurate) { arm(from: keyword, through: entry.label) }
                read(entry.statements, chosen: chosen)
            }
        }
    }

    private mutating func refuse(_ node: some SyntaxProtocol, _ message: String) {
        if refused == nil { refused = (Syntax(node), message) }
    }

    /// A method that is no statement helper runs inside an expression, so its assertions cannot be checked first.
    private mutating func checkEscapes(in item: CodeBlockItemSyntax) {
        for call in Calls.in(item) {
            guard let name = Self.calleeName(call), helpers[name] == nil, let method = methods[name] else { continue }
            var visited: Set<String> = []
            if asserts(method, visited: &visited) {
                refuse(call, "`\(name)` asserts, so it is a private helper with no result or attributes, called on its own line.")
            }
        }
    }

    private func asserts(_ method: FunctionDeclSyntax, visited: inout Set<String>) -> Bool {
        guard visited.insert(method.name.text).inserted, let body = method.body else { return false }
        let namesAssert = methods["assert"] != nil
        for call in Calls.in(body) {
            if Gate.Assertion(ExprSyntax(call), modelNamesAssert: namesAssert) != nil { return true }
            if let name = Self.calleeName(call), let callee = methods[name], asserts(callee, visited: &visited) { return true }
        }
        return false
    }

    private final class Calls: SyntaxVisitor {
        private var found: [FunctionCallExprSyntax] = []

        static func `in`(_ node: some SyntaxProtocol) -> [FunctionCallExprSyntax] {
            let visitor = Calls(viewMode: .sourceAccurate)
            visitor.walk(node)
            return visitor.found
        }

        override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
            found.append(node)
            return .visitChildren
        }
    }

    private static func calleeName(_ call: FunctionCallExprSyntax) -> String? {
        if let reference = call.calledExpression.as(DeclReferenceExprSyntax.self) { return reference.baseName.text }
        guard let member = call.calledExpression.as(MemberAccessExprSyntax.self),
              member.base?.as(DeclReferenceExprSyntax.self)?.baseName.tokenKind == .keyword(.self) else { return nil }
        return member.declName.baseName.text
    }

    private mutating func read(_ branch: IfExprSyntax, chosen: Set<String>, followsChoice: Bool) {
        var inside = chosen
        let observes = conditions(branch.conditions, &inside) || followsChoice
        if observes { arm(from: branch.ifKeyword, through: branch.conditions) }
        read(branch.body.statements, chosen: inside)
        switch branch.elseBody {
        case .ifExpr(let next)?: read(next, chosen: chosen, followsChoice: observes)
        case .codeBlock(let block)?:
            if observes, let keyword = branch.elseKeyword { arm(from: keyword, through: keyword) }
            read(block.statements, chosen: chosen)
        case nil: break
        }
    }

    /// Whether a condition depends on a choice. A name it binds keeps that dependence.
    private func conditions(_ list: ConditionElementListSyntax, _ chosen: inout Set<String>) -> Bool {
        var observes = false
        for element in list {
            guard case .optionalBinding(let binding) = element.condition, let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text
            else {
                observes = observes || observesChoice(element, chosen)
                continue
            }
            let depends = binding.initializer.map { observesChoice($0.value, chosen) } ?? chosen.contains(name)
            if depends { chosen.insert(name) } else { chosen.remove(name) }
            observes = observes || depends
        }
        return observes
    }

    private func observesChoice(_ syntax: some SyntaxProtocol, _ chosen: Set<String>) -> Bool {
        syntax.tokens(viewMode: .sourceAccurate).contains { token in
            if token.text == Vocabulary.oneOf { return token.parent?.is(MacroExpansionExprSyntax.self) == true }
            guard chosen.contains(token.text), let reference = token.parent?.as(DeclReferenceExprSyntax.self) else { return false }
            return reference.parent?.as(MemberAccessExprSyntax.self)?.declName.id != reference.id
        }
    }

    private mutating func arm(from start: TokenSyntax, through end: some SyntaxProtocol) {
        let first = expressions.span(start)
        let span = SourceSpan(file: first.file, utf8: first.utf8.lowerBound..<expressions.span(end).utf8.upperBound)
        if !arms.contains(span) { arms.append(span) }
    }
}

extension Gate {
    /// The author's step up to each of its assertions. `assert` stops the program where it fails, so the machine
    /// asks this copy of the step first: a false assertion leaves it as an error that names the assertion.
    /// Helpers the step calls are copied the same way when they assert.
    static func assertionMethods(
        _ steps: [(method: FunctionDeclSyntax, body: [CodeBlockItemSyntax])], sites: [SourceSpan],
        in declaration: StructDeclSyntax, expressions: ExprReader
    ) -> [FunctionDeclSyntax] {
        guard !sites.isEmpty else { return [] }
        let helpers = TurnSites.helpers(of: declaration)
        func asserts(_ body: some Sequence<CodeBlockItemSyntax>) -> Bool {
            var found = TurnSites(helpers: helpers, expressions: expressions)
            found.read(body)
            return !found.assertions.isEmpty
        }
        let asserting = helpers.filter { $0.value.body.map { asserts($0.statements) } == true }
        let copies = steps.filter { asserts($0.body) }
            + asserting.sorted { $0.key < $1.key }.compactMap { method in method.value.body.map { (method.value, Array($0.statements)) } }
        return copies.map { method, body in
            let rewriter = AssertionStatements(sites: sites, helpers: helpers, asserting: Set(asserting.keys), expressions: expressions)
            var copy = method.detached
            copy.attributes = []
            copy.leadingTrivia = .newline
            copy.name = .identifier(assertionMethod(method.name.text))
            var effects = copy.signature.effectSpecifiers ?? FunctionEffectSpecifiersSyntax(leadingTrivia: .space, trailingTrivia: .space)
            effects.throwsClause = effects.throwsClause ?? ThrowsClauseSyntax(throwsSpecifier: .keyword(.throws))
            copy.signature.effectSpecifiers = effects
            copy.body?.statements = CodeBlockItemListSyntax(body.map { rewriter.rewrite($0).cast(CodeBlockItemSyntax.self) })
            return copy
        }
    }

    /// The name of the copy of `name`. A raw identifier, such as `` `my step` ``, keeps its backticks.
    package static func assertionMethod(_ name: String) -> String {
        let copy = "_swiftTLAAsserting_" + Name.unescaped(name)
        return copy.allSatisfy { $0 == "_" || $0.isLetter || $0.isNumber } ? copy : "`" + copy + "`"
    }

    private final class AssertionStatements: SyntaxRewriter {
        private let sites: [SourceSpan]
        private let helpers: [String: FunctionDeclSyntax]
        private let asserting: Set<String>
        private let expressions: ExprReader

        init(sites: [SourceSpan], helpers: [String: FunctionDeclSyntax], asserting: Set<String>, expressions: ExprReader) {
            self.sites = sites
            self.helpers = helpers
            self.asserting = asserting
            self.expressions = expressions
            super.init(viewMode: .sourceAccurate)
        }

        override func visit(_ node: CodeBlockItemSyntax) -> CodeBlockItemSyntax {
            func throwing(_ call: ExprSyntax) -> CodeBlockItemSyntax {
                let attempt = TryExprSyntax(tryKeyword: .keyword(.try, trailingTrivia: .space), expression: call.trimmed)
                return node.with(\.item, .expr(ExprSyntax(attempt))).with(\.leadingTrivia, node.leadingTrivia)
                    .with(\.trailingTrivia, node.trailingTrivia)
            }
            guard let expression = TurnSites.expression(node) else { return super.visit(node) }
            if let test = TurnSites.assertion(expression, helpers: helpers), let site = sites.firstIndex(of: expressions.span(node)) {
                let check = MemberAccessExprSyntax(base: DeclReferenceExprSyntax(baseName: .identifier("SwiftTLA")),
                    name: .identifier("_authoredAssertion"))
                return throwing(ExprSyntax(FunctionCallExprSyntax(calledExpression: check, leftParen: .leftParenToken(), arguments: [
                    LabeledExprSyntax(expression: IntegerLiteralExprSyntax(literal: .integerLiteral(String(site))),
                                      trailingComma: .commaToken(trailingTrivia: .space)),
                    LabeledExprSyntax(expression: test.trimmed)
                ], rightParen: .rightParenToken())))
            }
            if let (name, _) = TurnSites.call(expression, helpers: helpers), asserting.contains(name.text),
               var call = expression.as(FunctionCallExprSyntax.self) {
                call.calledExpression = ExprSyntax(MemberAccessExprSyntax(base: DeclReferenceExprSyntax(baseName: .keyword(.self)),
                    name: .identifier(Gate.assertionMethod(name.text))))
                return throwing(ExprSyntax(call))
            }
            return super.visit(node)
        }
    }
}

extension Gate {
    /// How a call asserts. The turn's sites and the statement reader both ask this, so they find the same assertions.
    enum Assertion {
        /// `assert(test)` or `Swift.assert(test)`.
        case site(ExprSyntax)
        /// An `assert` call with other arguments, which the checker cannot read.
        case malformed
        /// A plain `assert` where the model declares a method of that name.
        case shadowed

        static let malformedMessage = "Write `assert(condition)` with a Boolean condition."
        static let shadowedMessage = "Write `Swift.assert(...)` to name the model primitive."

        /// `nil` when `expression` calls no `assert`.
        init?(_ expression: ExprSyntax, modelNamesAssert: Bool) {
            guard let call = expression.as(FunctionCallExprSyntax.self) else { return nil }
            let plain = call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text == "assert"
            let member = call.calledExpression.as(MemberAccessExprSyntax.self)
            let qualified = member?.declName.baseName.text == "assert"
                && member?.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "Swift"
            guard plain || qualified else { return nil }
            if plain && modelNamesAssert {
                self = .shadowed
            } else if call.arguments.count == 1, let test = call.arguments.first, test.label == nil,
                      call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty {
                self = .site(test.expression)
            } else {
                self = .malformed
            }
        }
    }
}
