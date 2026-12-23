import SwiftSyntax

/// `do`/`catch` around a request to a service that throws a typed error:
///
///     do {
///         let receipt = try await payments.charge(total)
///         ...
///     } catch {
///         ...
///     }
///
/// The request is one step with two ways on. With a reply, the process keeps it and goes on in the `do`. With an error,
/// the process goes into the `catch`, and keeps the error when the `catch` reads it: the check tries every case.
extension ProcessControl {
    mutating func attempt(
        _ node: DoStmtSyntax, then next: Gate.ProcessNext, breakTo: Gate.ProcessNext?
    ) throws(Refusal) -> Gate.ProcessNext {
        if let thrown = node.throwsClause {
            throw expressions.refuse(thrown, "Write `do` without a thrown type: Swift reads it from the service.")
        }
        let items = Array(node.body.statements)
        guard let first = items.first, let request = request(in: first, of: node),
              let service = reader.serviceCalls[request.invocation.call.id], let failure = service.failure else {
            throw expressions.refuse(node.doKeyword, "A `do` in a process begins with `try await` on a service that throws a typed "
                + "error, as in `let reply = try await service.request()`.")
        }
        guard node.catchClauses.count == 1, let clause = node.catchClauses.first else {
            throw expressions.refuse(node.catchClauses.dropFirst().first.map(Syntax.init) ?? Syntax(node.doKeyword),
                "Catch the error with one `catch`, and switch on `error` inside it.")
        }
        let errorName = try caughtName(clause)
        let succeeded = try sequence(Array(items.dropFirst()), then: next, breakTo: breakTo)
        let failed = try sequence(Array(clause.body.statements), then: next, breakTo: breakTo)
        guard Self.references(in: clause.body).contains(where: { $0.text == errorName.text }) else {
            // The `catch` does not read the error: every failure is one outcome.
            return try serviceWait(request.invocation, step: service.checked, kept: request.kept,
                exit: .decision(onTrue: succeeded, onFalse: failed), expecting: nil)
        }
        // The binding's node is the `catch` block's brace: the error is visible in that block only.
        let caught = Gate.ProcessBinding(identifier: errorName, conditional: false, node: Syntax(clause.body.leftBrace))
        let reply = request.kept.map { Gate.ProcessBinding(identifier: $0.identifier, conditional: false, node: $0.node) }
        return try serviceWait(request.invocation, step: failure.checked, kept: reply,
            exit: .decision(onTrue: succeeded, onFalse: failed), expecting: nil, caught: caught)
    }

    /// `let reply = try await service.request()`, `try await service.request()` for a reply of nothing, or
    /// `reply = try await service.request()` for a `let reply: Reply` declared before the `do`. Swift gives the `catch`
    /// the typed error only when the request is the one thing in the `do` that throws, so the last form keeps the reply
    /// for after the `do`.
    private func request(
        in item: CodeBlockItemSyntax, of node: DoStmtSyntax
    ) -> (invocation: Gate.AwaitedCall, kept: Gate.ProcessBinding?)? {
        if let declaration = item.item.as(VariableDeclSyntax.self) {
            guard declaration.bindingSpecifier.tokenKind == .keyword(.let), declaration.bindings.count == 1,
                  let binding = declaration.bindings.first, binding.typeAnnotation == nil,
                  let name = binding.pattern.as(IdentifierPatternSyntax.self), let value = binding.initializer?.value,
                  let invocation = Gate.AwaitedCall(value) else { return nil }
            return (invocation, Gate.ProcessBinding(identifier: name.identifier, conditional: true, node: Syntax(name)))
        }
        guard let expression = item.item.as(ExprSyntax.self) ?? item.item.as(ExpressionStmtSyntax.self)?.expression else { return nil }
        if let assignment = expression.as(InfixOperatorExprSyntax.self), assignment.operator.is(AssignmentExprSyntax.self) {
            guard let target = assignment.leftOperand.as(DeclReferenceExprSyntax.self)?.baseName,
                  let invocation = Gate.AwaitedCall(assignment.rightOperand),
                  let declared = Self.declaredBefore(node, named: target.text) else { return nil }
            return (invocation, Gate.ProcessBinding(identifier: declared.identifier, conditional: true, node: Syntax(declared)))
        }
        return Gate.AwaitedCall(expression).map { ($0, nil) }
    }

    /// `let name: Type` with no value, in the block that holds `node` and before it.
    static func declaredBefore(_ node: DoStmtSyntax, named name: String) -> IdentifierPatternSyntax? {
        guard let item = node.parent?.as(CodeBlockItemSyntax.self), let list = item.parent?.as(CodeBlockItemListSyntax.self)
        else { return nil }
        for earlier in list {
            if earlier.id == item.id { break }
            guard let declaration = earlier.item.as(VariableDeclSyntax.self), declaration.bindings.count == 1,
                  let binding = declaration.bindings.first, binding.initializer == nil,
                  let pattern = binding.pattern.as(IdentifierPatternSyntax.self), pattern.identifier.text == name else { continue }
            return pattern
        }
        return nil
    }

    /// `let name: Type` with no value, given by a request in a later `do` of `items`: the request's step keeps it, so the
    /// declaration itself is no statement of the process.
    static func isRequestDeclaration(_ item: CodeBlockItemSyntax, in items: [CodeBlockItemSyntax]) -> Bool {
        guard let declaration = item.item.as(VariableDeclSyntax.self), declaration.bindings.count == 1,
              let binding = declaration.bindings.first, binding.initializer == nil,
              let pattern = binding.pattern.as(IdentifierPatternSyntax.self) else { return false }
        return items.contains { later in
            guard let attempt = later.item.as(DoStmtSyntax.self), let first = attempt.body.statements.first,
                  let expression = first.item.as(ExprSyntax.self) ?? first.item.as(ExpressionStmtSyntax.self)?.expression,
                  let assignment = expression.as(InfixOperatorExprSyntax.self) else { return false }
            return assignment.leftOperand.as(DeclReferenceExprSyntax.self)?.baseName.text == pattern.identifier.text
                && declaredBefore(attempt, named: pattern.identifier.text)?.id == pattern.id
        }
    }

    /// The name the `catch` gives the error: `error`, or the name in `catch let name`.
    private func caughtName(_ clause: CatchClauseSyntax) throws(Refusal) -> TokenSyntax {
        guard let item = clause.catchItems.first else { return .identifier("error") }
        guard clause.catchItems.count == 1, item.whereClause == nil,
              let binding = item.pattern?.as(ValueBindingPatternSyntax.self),
              binding.bindingSpecifier.tokenKind == .keyword(.let),
              let name = binding.pattern.as(IdentifierPatternSyntax.self) else {
            throw expressions.refuse(clause.catchItems, "Catch every error with `catch` or `catch let name`, and switch on it inside.")
        }
        return name.identifier
    }
}
