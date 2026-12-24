import SwiftSyntax

/// A place a value can live, for the data-flow closure.
enum Symbol: Hashable {
    /// A stored field, a configuration `let`, or an owned member.
    case field(String)
    /// A linked member, through its projected role `$name`.
    case member(String)
    /// A local, a parameter or a pattern binding inside one method.
    case local(SyntaxIdentifier, String)
    /// The value a method or computed property returns.
    case returned(String)
    /// Leaves the model: an output payload or an action's result.
    case leaves
}

/// One method body (or computed property getter) with the names bound inside it.
struct Scope {
    let id: SyntaxIdentifier
    let name: String
    let locals: Set<String>
}

/// The data flow inside one model: which symbol each value flows into, and from where.
final class DataFlow {
    let model: Model
    /// target <- sources.
    private(set) var edges: [Symbol: Set<Symbol>] = [:]
    private(set) var scopes: [String: Scope] = [:]
    /// Linked members used other than by `send`: they must stay.
    private(set) var forcedMembers: Set<String> = []

    init(model: Model) {
        self.model = model
        for (name, function) in model.methods {
            guard let body = function.body else { continue }
            let scope = Scope(id: function.id, name: name,
                              locals: Set(function.parameterNames).union(boundNames(in: Syntax(body))))
            scopes[name] = scope
        }
        for (name, variable) in model.computed {
            guard let accessor = variable.bindings.first?.accessorBlock else { continue }
            scopes[name] = Scope(id: variable.id, name: name, locals: boundNames(in: Syntax(accessor)))
        }
        for (name, function) in model.methods {
            guard let body = function.body, let scope = scopes[name] else { continue }
            collect(Syntax(body), scope: scope)
            // R2: a value an action returns leaves M; a value a step returns steers M's process, which the gate
            // will not let branch on a fresh choice, so it is kept as if it left.
            if model.methodRoles[name] == .action || model.methodRoles[name] == .step,
               function.signature.returnClause != nil {
                add(.leaves, [.returned(name)])
            }
            if function.signature.returnClause != nil { implicitReturn(body.statements, scope: scope) }
        }
        for (name, variable) in model.computed {
            guard let accessor = variable.bindings.first?.accessorBlock, let scope = scopes[name] else { continue }
            collect(Syntax(accessor), scope: scope)
            if case .getter(let items) = accessor.accessors { implicitReturn(items, scope: scope) }
        }
    }

    func scope(of function: FunctionDeclSyntax) -> Scope? { scopes[function.name.text] }

    // MARK: Reading expressions

    /// The symbols an expression reads directly.
    func reads(_ node: some SyntaxProtocol, in scope: Scope) -> Set<Symbol> {
        var result: Set<Symbol> = []
        for reference in node.descendants(DeclReferenceExprSyntax.self, includingSelf: true) {
            result.formUnion(resolve(reference, in: scope))
        }
        return result
    }

    /// What one name stands for. A name that is both a local and a field is both: the closure only grows.
    func resolve(_ reference: DeclReferenceExprSyntax, in scope: Scope) -> Set<Symbol> {
        if reference.parent?.is(KeyPathPropertyComponentSyntax.self) == true { return [] }
        let name = reference.baseName.text
        if let access = reference.parent?.as(MemberAccessExprSyntax.self), access.declName.id == reference.id {
            guard access.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "self" else { return [] }
            return resolveModelName(name)
        }
        if reference.baseName.tokenKind == .keyword(.self) || name == "self" { return [] }
        if name.hasPrefix("$") { return [.member(String(name.dropFirst()))] }
        var result = resolveModelName(name)
        if scope.locals.contains(name) { result.insert(.local(scope.id, name)) }
        return result
    }

    private func resolveModelName(_ name: String) -> Set<Symbol> {
        if model.isField(name) { return [.field(name)] }
        if model.methods[name] != nil || model.computed[name] != nil { return [.returned(name)] }
        return []
    }

    /// The symbols a written place (`a`, `a[i].b`, `self.a`) belongs to, and the expressions used to index it.
    func root(of expression: ExprSyntax, in scope: Scope) -> (symbols: Set<Symbol>, indices: [Syntax])? {
        if let reference = expression.as(DeclReferenceExprSyntax.self) {
            let symbols = resolve(reference, in: scope)
            return symbols.isEmpty ? nil : (symbols, [])
        }
        if let access = expression.as(MemberAccessExprSyntax.self), let base = access.base {
            if base.as(DeclReferenceExprSyntax.self)?.baseName.text == "self" {
                let symbols = resolveModelName(access.declName.baseName.text)
                return symbols.isEmpty ? nil : (symbols, [])
            }
            return root(of: base, in: scope)
        }
        if let subscriptCall = expression.as(SubscriptCallExprSyntax.self) {
            guard let inner = root(of: subscriptCall.calledExpression, in: scope) else { return nil }
            return (inner.symbols, inner.indices + [Syntax(subscriptCall.arguments)])
        }
        if let unwrap = expression.as(ForceUnwrapExprSyntax.self) { return root(of: unwrap.expression, in: scope) }
        if let chain = expression.as(OptionalChainingExprSyntax.self) { return root(of: chain.expression, in: scope) }
        return nil
    }

    // MARK: Collecting edges

    private func add(_ target: Symbol, _ sources: Set<Symbol>) {
        guard !sources.isEmpty else { return }
        edges[target, default: []].formUnion(sources)
    }

    private func add(_ targets: Set<Symbol>, _ sources: Set<Symbol>) {
        for target in targets { add(target, sources) }
    }

    private func names(in pattern: some SyntaxProtocol, scope: Scope) -> Set<Symbol> {
        Set(pattern.descendants(IdentifierPatternSyntax.self, includingSelf: true).map { .local(scope.id, $0.identifier.text) })
    }

    private func collect(_ body: Syntax, scope: Scope) {
        for item in body.descendants(CodeBlockItemSyntax.self) {
            collectStatement(item, scope: scope)
        }
        for binding in body.descendants(PatternBindingSyntax.self) {
            if let value = binding.initializer?.value {
                add(names(in: binding.pattern, scope: scope), reads(value, in: scope))
            }
        }
        for call in body.descendants(FunctionCallExprSyntax.self) {
            collectCall(call, scope: scope)
        }
        for switchExpr in body.descendants(SwitchExprSyntax.self) {
            let subject = reads(switchExpr.subject, in: scope)
            for case .switchCase(let switchCase) in switchExpr.cases {
                add(names(in: switchCase.label, scope: scope), subject)
            }
        }
        for condition in body.descendants(MatchingPatternConditionSyntax.self) {
            add(names(in: condition.pattern, scope: scope), reads(condition.initializer.value, in: scope))
        }
        for condition in body.descendants(OptionalBindingConditionSyntax.self) {
            let sources = condition.initializer.map { reads($0.value, in: scope) }
                ?? names(in: condition.pattern, scope: scope)
            add(names(in: condition.pattern, scope: scope), sources)
        }
        for loop in body.descendants(ForStmtSyntax.self) {
            add(names(in: loop.pattern, scope: scope), reads(loop.sequence, in: scope))
        }
        for returnStmt in body.descendants(ReturnStmtSyntax.self) where !returnStmt.isInsideClosure(of: body) {
            if let value = returnStmt.expression { add(.returned(scope.name), reads(value, in: scope)) }
        }
    }

    private func implicitReturn(_ items: CodeBlockItemListSyntax, scope: Scope) {
        guard items.count == 1, let item = items.first, let expression = item.expression,
              assignment(in: expression) == nil else { return }
        add(.returned(scope.name), reads(expression, in: scope))
    }

    /// Statements that write: `a = e`, `a += e`, `a[i].b = e`, `a.append(e)`, `try member.action(e)`.
    private func collectStatement(_ item: CodeBlockItemSyntax, scope: Scope) {
        guard let expression = item.expression?.unwrappingEffects else { return }
        if let written = assignment(in: expression) {
            guard let root = root(of: written.target, in: scope) else { return }
            var sources = written.value.reduce(into: Set<Symbol>()) { $0.formUnion(reads($1, in: scope)) }
            for index in root.indices { sources.formUnion(reads(index, in: scope)) }
            add(root.symbols, sources)
            return
        }
        if let call = expression.as(FunctionCallExprSyntax.self), let callee = call.calledExpression.as(MemberAccessExprSyntax.self),
           let base = callee.base, !base.isSelfReference, !base.isOutputs, !base.isProjectedRole,
           let root = root(of: base, in: scope) {
            var sources = reads(call.arguments, in: scope)
            for closure in call.trailingClosures { sources.formUnion(reads(closure, in: scope)) }
            for index in root.indices { sources.formUnion(reads(index, in: scope)) }
            add(root.symbols, sources)
        }
    }

    private func collectCall(_ call: FunctionCallExprSyntax, scope: Scope) {
        if let callee = call.calledExpression.as(MemberAccessExprSyntax.self), let base = callee.base {
            if base.isOutputs {
                add(.leaves, reads(call.arguments, in: scope))
                return
            }
            if let role = base.as(DeclReferenceExprSyntax.self), role.baseName.text.hasPrefix("$") {
                let member = String(role.baseName.text.dropFirst())
                if callee.declName.baseName.text == "send" {
                    add(.member(member), reads(call.arguments, in: scope))
                } else {
                    forcedMembers.insert(member)
                    add(.leaves, reads(call.arguments, in: scope))
                }
                return
            }
        }
        guard let calleeName = call.modelMethodName, let callee = model.methods[calleeName],
              let calleeScope = scopes[calleeName] else { return }
        for (argument, parameter) in zip(call.arguments, callee.parameterNames) {
            add(.local(calleeScope.id, parameter), reads(argument.expression, in: scope))
        }
    }

    // MARK: Closures

    /// Every symbol a set of targets needs: backward reachability.
    func needed(from targets: Set<Symbol>) -> Set<Symbol> {
        var result = targets
        var work = Array(targets)
        while let target = work.popLast() {
            for source in edges[target] ?? [] where result.insert(source).inserted {
                work.append(source)
            }
        }
        return result
    }

    /// Every symbol whose value depends on one of the given ones: forward reachability.
    func tainted(from sources: Set<Symbol>) -> Set<Symbol> {
        var forward: [Symbol: Set<Symbol>] = [:]
        for (target, targetSources) in edges {
            for source in targetSources { forward[source, default: []].insert(target) }
        }
        var result = sources
        var work = Array(sources)
        while let source = work.popLast() {
            for target in forward[source] ?? [] where result.insert(target).inserted {
                work.append(target)
            }
        }
        return result
    }

    /// The dropped fields a symbol's value comes from, for the header.
    func droppedOrigins(of symbols: Set<Symbol>, dropped: Set<String>) -> [String] {
        var origins: Set<String> = []
        for symbol in needed(from: symbols) {
            if case .field(let name) = symbol, dropped.contains(name) { origins.insert(name) }
        }
        return model.fields.filter(origins.contains)
    }
}

/// Every name a pattern binds below a node (lets, vars, case bindings, loop variables, optional bindings).
func boundNames(in node: Syntax) -> Set<String> {
    Set(node.descendants(IdentifierPatternSyntax.self).map(\.identifier.text))
}

/// `a = e` or `a op= e` at the top of a sequence: the target and the value's parts.
func assignment(in expression: ExprSyntax) -> (target: ExprSyntax, value: [ExprSyntax])? {
    guard let sequence = expression.as(SequenceExprSyntax.self) else { return nil }
    let elements = Array(sequence.elements)
    guard elements.count >= 3 else { return nil }
    let isAssignment: Bool
    if elements[1].is(AssignmentExprSyntax.self) {
        isAssignment = true
    } else if let op = elements[1].as(BinaryOperatorExprSyntax.self)?.operator.text {
        isAssignment = op.hasSuffix("=") && !["==", "!=", "<=", ">=", "===", "!=="].contains(op)
    } else {
        isAssignment = false
    }
    return isAssignment ? (elements[0], Array(elements[2...])) : nil
}

extension SyntaxProtocol {
    /// Every node of a kind below this one, in source order.
    func descendants<T: SyntaxProtocol>(_ kind: T.Type, includingSelf: Bool = false) -> [T] {
        var found: [T] = []
        func walk(_ node: Syntax) {
            if let match = node.as(T.self) { found.append(match) }
            for child in node.children(viewMode: .sourceAccurate) { walk(child) }
        }
        if includingSelf {
            walk(Syntax(self))
        } else {
            for child in Syntax(self).children(viewMode: .sourceAccurate) { walk(child) }
        }
        return found
    }

    func isInsideClosure(of ancestor: Syntax) -> Bool {
        var node = parent
        while let current = node, current.id != ancestor.id {
            if current.is(ClosureExprSyntax.self) || current.is(FunctionDeclSyntax.self) { return true }
            node = current.parent
        }
        return false
    }
}

extension CodeBlockItemSyntax {
    /// The expression of an expression statement.
    var expression: ExprSyntax? {
        switch item {
        case .expr(let expression): return expression
        case .stmt(let statement): return statement.as(ExpressionStmtSyntax.self)?.expression
        case .decl: return nil
        }
    }
}

extension ExprSyntax {
    /// The expression under `try` and `await`.
    var unwrappingEffects: ExprSyntax {
        if let tryExpr = self.as(TryExprSyntax.self) { return tryExpr.expression.unwrappingEffects }
        if let awaitExpr = self.as(AwaitExprSyntax.self) { return awaitExpr.expression.unwrappingEffects }
        return self
    }

    var isSelfReference: Bool { self.as(DeclReferenceExprSyntax.self)?.baseName.text == "self" }
    var isOutputs: Bool { self.as(DeclReferenceExprSyntax.self)?.baseName.text == "outputs" }
    var isProjectedRole: Bool { self.as(DeclReferenceExprSyntax.self)?.baseName.text.hasPrefix("$") == true }

    /// `#name(...)`.
    func macroName() -> String? {
        self.as(MacroExpansionExprSyntax.self)?.macroName.text
    }
}

extension FunctionCallExprSyntax {
    /// `name(...)` or `self.name(...)`: a call that may be to one of the model's own methods.
    var modelMethodName: String? {
        if let reference = calledExpression.as(DeclReferenceExprSyntax.self) { return reference.baseName.text }
        if let access = calledExpression.as(MemberAccessExprSyntax.self), access.base?.isSelfReference == true {
            return access.declName.baseName.text
        }
        return nil
    }

    /// Whether the call is the operand of a `try` (through `await`).
    var isUnderTry: Bool {
        var node = parent
        while let current = node {
            if current.is(TryExprSyntax.self) { return true }
            if !current.is(AwaitExprSyntax.self) { return false }
            node = current.parent
        }
        return false
    }

    /// `$role.send(...)`.
    var isSend: Bool {
        guard let callee = calledExpression.as(MemberAccessExprSyntax.self) else { return false }
        return callee.base?.isProjectedRole == true && callee.declName.baseName.text == "send"
    }

    var trailingClosures: [ClosureExprSyntax] {
        (trailingClosure.map { [$0] } ?? []) + additionalTrailingClosures.map(\.closure)
    }
}
