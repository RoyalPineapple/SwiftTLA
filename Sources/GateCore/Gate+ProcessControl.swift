import SwiftSyntax

extension Gate {
    /// Where the process waits after a step.
    enum ProcessNext: Hashable {
        case site(Int)
        case finished
        /// The head of a `while true` loop, known once its body is read.
        case loop(Int)
        /// Entering a range resets its counter. A completed iteration advances it.
        indirect case enter(Int, ProcessNext)
        case advance(Int)
        indirect case test(TokenSyntax, ProcessNext, ProcessNext)

        var first: ProcessNext {
            if case .enter(_, let body) = self { return body.first }
            return self
        }
    }

    enum ProcessExit: Hashable {
        case plain(ProcessNext)
        /// The step gives a `Bool` that picks the way on.
        case decision(onTrue: ProcessNext, onFalse: ProcessNext)
    }

    struct ProcessBinding {
        let identifier: TokenSyntax
        let conditional: Bool
        let node: Syntax
        var generated = false
        var name: String { identifier.text }

        /// A binding may outlive its Swift scope in the checked state. Only the body that
        /// introduced the binding may read it. A guard introduces its name after the else block.
        var visible: Range<Int> {
            if generated { return 0..<Int.max }
            var node = self.node
            var start = node.endPosition.utf8Offset
            while let parent = node.parent {
                if let branch = parent.as(IfExprSyntax.self) { return branch.body.trimmedRange }
                if let loop = parent.as(WhileStmtSyntax.self) { return loop.body.trimmedRange }
                if parent.is(GuardStmtSyntax.self) || parent.is(VariableDeclSyntax.self) { start = parent.endPosition.utf8Offset }
                if parent.is(CodeBlockSyntax.self) { return start..<parent.endPosition.utf8Offset }
                node = parent
            }
            return start..<start
        }
    }
}

private extension CodeBlockSyntax {
    var trimmedRange: Range<Int> {
        positionAfterSkippingLeadingTrivia.utf8Offset..<endPositionBeforeTrailingTrivia.utf8Offset
    }
}

extension ProcessControl {
    func resolve(_ next: Gate.ProcessNext) -> Gate.ProcessNext {
        var next = next
        var seen: Set<Int> = []
        while case .loop(let index) = next, seen.insert(index).inserted, let target = loops[index] { next = target }
        return next
    }

    /// A test of a kept value takes no turn. A path back to a loop through tests
    /// alone would spin forever before either the checker or Swift could run a step.
    private func reachesLoop(_ index: Int, from next: Gate.ProcessNext) -> Bool {
        switch resolve(next) {
        case .loop(let target): return target == index
        case .test(_, let yes, let no): return reachesLoop(index, from: yes) || reachesLoop(index, from: no)
        case .advance(let range): return reachesLoop(index, from: ranges[range].after)
        case .enter(_, let body): return reachesLoop(index, from: body)
        case .site(let site):
            guard !sites[site].suspends else { return false }
            switch sites[site].exit {
            case .plain(let following): return reachesLoop(index, from: following)
            case .decision(let yes, let no): return reachesLoop(index, from: yes) || reachesLoop(index, from: no)
            }
        case .finished: return false
        }
    }

    mutating func sequence(
        _ items: [CodeBlockItemSyntax], then next: Gate.ProcessNext, breakTo: Gate.ProcessNext?
    ) throws(Refusal) -> Gate.ProcessNext {
        var next = next
        var synchronous: [CodeBlockItemSyntax] = []
        let items = items.filter { !Self.isRequestDeclaration($0, in: items) }
        for (index, item) in items.enumerated().reversed() {
            if isSynchronous(item), index == 0 || !tests(item, resultOf: items[index - 1]) {
                synchronous.append(item)
            } else {
                next = try region(Array(synchronous.reversed()), then: next)
                synchronous.removeAll()
                next = try statement(item, then: next, breakTo: breakTo)
            }
        }
        next = try region(Array(synchronous.reversed()), then: next)
        return next
    }

    /// `let open = try await serve()` and then `guard open else { return }`. The guard only picks the way on, like
    /// `if open`, so it takes no turn of its own.
    private func tests(_ item: CodeBlockItemSyntax, resultOf previous: CodeBlockItemSyntax) -> Bool {
        guard let guarded = item.item.as(GuardStmtSyntax.self), guarded.conditions.count == 1,
              guarded.body.statements.count == 1, case .expression(let test)? = guarded.conditions.first?.condition,
              let name = test.as(DeclReferenceExprSyntax.self)?.baseName,
              let declaration = previous.item.as(VariableDeclSyntax.self), declaration.bindings.count == 1,
              let binding = declaration.bindings.first, let value = binding.initializer?.value,
              Gate.AwaitedCall(value) != nil else { return false }
        return binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == name.text
    }

    private func isSynchronous(_ item: CodeBlockItemSyntax) -> Bool {
        // Loops with no suspension would never return control to the checker.
        guard !item.item.is(WhileStmtSyntax.self), !item.item.is(ForStmtSyntax.self),
              !Gate.AwaitedCalls(in: item).foundAwait else { return false }
        if let guarded = item.item.as(GuardStmtSyntax.self),
           let last = guarded.body.statements.last?.item.as(ReturnStmtSyntax.self), last.expression == nil { return true }
        guard !item.item.is(ReturnStmtSyntax.self) else { return false }
        return !LoopBreaks.leave(item)
    }

    /// Whether `item` holds a `break` that leaves a loop around it. A `break` inside a `switch` or loop of the
    /// statement itself stays in that statement.
    private final class LoopBreaks: SyntaxVisitor {
        private var found = false

        static func leave(_ item: CodeBlockItemSyntax) -> Bool {
            let visitor = LoopBreaks(viewMode: .sourceAccurate)
            visitor.walk(item)
            return visitor.found
        }

        override func visit(_ node: BreakStmtSyntax) -> SyntaxVisitorContinueKind {
            found = true
            return .skipChildren
        }

        override func visit(_ node: SwitchExprSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
        override func visit(_ node: WhileStmtSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
        override func visit(_ node: ForStmtSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
        override func visit(_ node: RepeatStmtSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
        override func visit(_ node: ClosureExprSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    }

    private mutating func statement(
        _ item: CodeBlockItemSyntax, then next: Gate.ProcessNext, breakTo: Gate.ProcessNext?
    ) throws(Refusal) -> Gate.ProcessNext {
        if item.item.is(BreakStmtSyntax.self) {
            guard let breakTo else { throw expressions.refuse(item, "`break` leaves a loop; there is none here.") }
            return breakTo
        }
        if let returned = item.item.as(ReturnStmtSyntax.self) {
            return try returnedPosition(returned)
        }
        if let loop = item.item.as(ForStmtSyntax.self) {
            return try orderedLoop(loop, then: next)
        }
        if let loop = item.item.as(WhileStmtSyntax.self) {
            let firstSite = sites.count
            let index = loops.count
            loops.append(nil)
            let body = try sequence(Array(loop.body.statements), then: .loop(index), breakTo: next)
            let entry: Gate.ProcessNext
            if loop.conditions.count == 1, case .expression(let test)? = loop.conditions.first?.condition,
                test.as(BooleanLiteralExprSyntax.self)?.literal.tokenKind == .keyword(.true) {
                guard case .site = resolve(body).first else {
                    throw expressions.refuse(loop.whileKeyword, "A loop in a process awaits a `@Step`; otherwise it never gives way.")
                }
                entry = body
            } else {
                entry = try condition(loop.conditions, yes: body, no: next)
            }
            if reachesLoop(index, from: entry) {
                throw expressions.refuse(loop.whileKeyword, "Each path back to a process loop must await a step.")
            }
            guard sites[firstSite...].contains(where: \.suspends) else {
                throw expressions.refuse(loop.whileKeyword, "A loop in a process awaits a `@Step`; otherwise it never gives way.")
            }
            loops[index] = entry
            return entry
        }
        if let guarded = item.item.as(GuardStmtSyntax.self) {
            let otherwise = try sequence(Array(guarded.body.statements), then: next, breakTo: breakTo)
            return try condition(guarded.conditions, yes: next, no: otherwise)
        }
        if let attempt = item.item.as(DoStmtSyntax.self) {
            return try self.attempt(attempt, then: next, breakTo: breakTo)
        }
        if let declaration = item.item.as(VariableDeclSyntax.self) {
            guard declaration.bindingSpecifier.tokenKind == .keyword(.let), declaration.bindings.count == 1,
                let binding = declaration.bindings.first, let name = binding.pattern.as(IdentifierPatternSyntax.self),
                let source = binding.initializer?.value
            else { throw expressions.refuse(declaration, "A process keeps a value from a step: `let name = try await step()`.") }
            let kept = Gate.ProcessBinding(identifier: name.identifier, conditional: false, node: Syntax(name))
            let expected = try binding.typeAnnotation.map { annotation throws(Refusal) in
                try TypeReader(expressions: expressions).read(annotation.type)
            }
            return try wait(source, kept: kept, exit: .plain(next), expecting: expected)
        }
        var expression = item.item.as(ExprSyntax.self)
        if let wrapped = item.item.as(ExpressionStmtSyntax.self) { expression = wrapped.expression }
        guard let expression else { throw expressions.refuse(item, "This kind of statement is not in a process yet.") }
        if let branch = expression.as(IfExprSyntax.self) { return try self.branch(branch, then: next, breakTo: breakTo) }
        if let assignment = expression.as(InfixOperatorExprSyntax.self), assignment.operator.is(AssignmentExprSyntax.self),
           let invocation = Gate.AwaitedCall(assignment.rightOperand) {
            // The assignment below is detached from the source file when it becomes a resumed region.
            if assignment.leftOperand.is(DiscardAssignmentExprSyntax.self) {
                throw expressions.refuse(assignment.leftOperand, "Keep or test the awaited result instead of discarding it.")
            }
            let kept = generatedBinding(for: invocation)
            let update = assignment.with(\.rightOperand, ExprSyntax(DeclReferenceExprSyntax(baseName: kept.identifier)))
            // Make the assignment part of the resumed region, which may also
            // perform more synchronous writes or issue a second request.
            let resumed = try region([CodeBlockItemSyntax(item: .expr(ExprSyntax(update)))], then: next)
            let target: String?
            if let reference = assignment.leftOperand.as(DeclReferenceExprSyntax.self) {
                target = reference.baseName.text
            } else if let member = assignment.leftOperand.as(MemberAccessExprSyntax.self),
                      member.base?.as(DeclReferenceExprSyntax.self)?.baseName.tokenKind == .keyword(.self) {
                target = member.declName.baseName.text
            } else { target = nil }
            let field = target.flatMap { state.field($0) }
            let waiting = try wait(assignment.rightOperand, kept: kept, exit: .plain(resumed), expecting: field?.1)
            if case .site(let index) = waiting, let field {
                sites[index].linked?.assignment = (field.0, next)
            }
            return waiting
        }
        return try wait(expression, kept: nil, exit: .plain(next))
    }

    mutating func condition(
        _ conditions: ConditionElementListSyntax, yes: Gate.ProcessNext, no: Gate.ProcessNext
    ) throws(Refusal) -> Gate.ProcessNext {
        let exit = Gate.ProcessExit.decision(onTrue: yes, onFalse: no)
        if conditions.count == 1, let only = conditions.first {
            switch only.condition {
            case .expression(let test):
                if let name = test.as(DeclReferenceExprSyntax.self)?.baseName {
                    if state.field(name.text) != nil, !ProcessLexicalBindings(in: reader.declaration).isLocal(name) {
                        throw expressions.refuse(test, "A branch that contains an await tests a Bool kept by the process, not changing model state.")
                    }
                    return .test(name, yes, no)
                }
                guard Gate.AwaitedCall(test) != nil else {
                    throw expressions.refuse(test, "A branch that contains an await tests a Bool kept by the process, or an awaited result.")
                }
                return try wait(test, kept: nil, exit: exit)
            case .optionalBinding(let binding):
                if binding.bindingSpecifier.tokenKind == .keyword(.let), let name = binding.pattern.as(IdentifierPatternSyntax.self),
                    let source = binding.initializer?.value {
                    let kept = Gate.ProcessBinding(identifier: name.identifier, conditional: true, node: Syntax(binding))
                    return try wait(source, kept: kept, exit: exit)
                }
            default: break
            }
        }
        throw expressions.refuse(conditions, "Test one awaited Bool or bind one optional with `let value = try await step()`.")
    }

    private mutating func branch(
        _ node: IfExprSyntax, then next: Gate.ProcessNext, breakTo: Gate.ProcessNext?
    ) throws(Refusal) -> Gate.ProcessNext {
        var no = next
        switch node.elseBody {
        case .none: break
        case .codeBlock(let block): no = try sequence(Array(block.statements), then: next, breakTo: breakTo)
        case .ifExpr(let chained): no = try branch(chained, then: next, breakTo: breakTo)
        }
        let yes = try sequence(Array(node.body.statements), then: next, breakTo: breakTo)
        if node.conditions.count == 1, case .expression(let test)? = node.conditions.first?.condition,
           !Gate.AwaitedCalls(in: test).foundAwait, let joined = try joinedRequest(when: test, yes: yes, no: no) {
            return joined
        }
        return try condition(node.conditions, yes: yes, no: no)
    }
}
