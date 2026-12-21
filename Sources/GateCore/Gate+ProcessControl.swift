import SwiftSyntax

extension Gate {
    /// A step can use the spelling of Swift's terminal case as its TLA+ name.
    package static func finishedLabel(among steps: [String]) -> String {
        var terminal = "finished"
        while steps.contains(terminal) { terminal += "_" }
        return terminal
    }

    /// Where the process waits after a step.
    package enum ProcessNext: Hashable {
        case site(Int)
        case finished
        /// The head of a `while true` loop, known once its body is read.
        case loop(Int)
        /// Entering a range resets its counter. A completed iteration advances it.
        indirect case enter(Int, ProcessNext)
        case advance(Int)
        indirect case test(TokenSyntax, ProcessNext, ProcessNext)

        package var first: ProcessNext {
            if case .enter(_, let body) = self { return body.first }
            return self
        }
    }

    package enum ProcessExit: Hashable {
        case plain(ProcessNext)
        /// The step gives a `Bool` that picks the way on.
        case decision(onTrue: ProcessNext, onFalse: ProcessNext)
    }

    package struct ProcessBinding {
        package let identifier: TokenSyntax
        package let conditional: Bool
        package let node: Syntax
        package var name: String { identifier.text }

        /// A binding may outlive its Swift scope in the checked state. Only the body that
        /// introduced the binding may read it. A guard introduces its name after the else block.
        package var visible: Range<Int> {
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

    /// The gate alone follows Swift control between suspension points. The
    /// model reader resolves each call in its typed scope. The frame writer
    /// can also use this walk when a declaration lacks its module context.
    package protocol ProcessControl {
        associatedtype Failure: Error
        var loops: [ProcessNext?] { get set }
        func refuse(_ node: some SyntaxProtocol, _ message: String) -> Failure
        func afterRange(_ index: Int) -> ProcessNext
        mutating func orderedLoop(_ loop: ForStmtSyntax, then next: ProcessNext) throws(Failure) -> ProcessNext
        mutating func returnedPosition(_ returned: ReturnStmtSyntax) throws(Failure) -> ProcessNext
        mutating func awaitedPosition(_ value: ExprSyntax, kept: ProcessBinding?, exit: ProcessExit) throws(Failure) -> ProcessNext
    }
}

private extension CodeBlockSyntax {
    var trimmedRange: Range<Int> {
        positionAfterSkippingLeadingTrivia.utf8Offset..<endPositionBeforeTrailingTrivia.utf8Offset
    }
}

extension Gate.ProcessControl {
    package func resolve(_ next: Gate.ProcessNext) -> Gate.ProcessNext {
        var next = next
        var seen: Set<Int> = []
        while case .loop(let index) = next, seen.insert(index).inserted, let target = loops[index] { next = target }
        return next
    }

    /// A test of a kept value takes no turn. A path back to a loop through tests
    /// alone would spin forever before either the checker or Swift could run a step.
    private func reachesLoop(_ index: Int, from next: Gate.ProcessNext) -> Bool {
        switch resolve(next) {
        case .loop(let target): target == index
        case .test(_, let yes, let no): reachesLoop(index, from: yes) || reachesLoop(index, from: no)
        case .advance(let range): reachesLoop(index, from: afterRange(range))
        case .enter(_, let body): reachesLoop(index, from: body)
        case .site, .finished: false
        }
    }

    package mutating func sequence(
        _ items: [CodeBlockItemSyntax], then next: Gate.ProcessNext, breakTo: Gate.ProcessNext?
    ) throws(Failure) -> Gate.ProcessNext {
        var next = next
        for item in items.reversed() { next = try statement(item, then: next, breakTo: breakTo) }
        return next
    }

    private mutating func statement(
        _ item: CodeBlockItemSyntax, then next: Gate.ProcessNext, breakTo: Gate.ProcessNext?
    ) throws(Failure) -> Gate.ProcessNext {
        if item.item.is(BreakStmtSyntax.self) {
            guard let breakTo else { throw refuse(item, "`break` leaves a loop; there is none here.") }
            return breakTo
        }
        if let returned = item.item.as(ReturnStmtSyntax.self) {
            return try returnedPosition(returned)
        }
        if let loop = item.item.as(ForStmtSyntax.self) {
            return try orderedLoop(loop, then: next)
        }
        if let loop = item.item.as(WhileStmtSyntax.self) {
            let index = loops.count
            loops.append(nil)
            let body = try sequence(Array(loop.body.statements), then: .loop(index), breakTo: next)
            let entry: Gate.ProcessNext
            if loop.conditions.count == 1, case .expression(let test)? = loop.conditions.first?.condition,
                test.as(BooleanLiteralExprSyntax.self)?.literal.tokenKind == .keyword(.true) {
                guard case .site = resolve(body).first else {
                    throw refuse(loop.whileKeyword, "A loop in a process awaits a `@Step`; otherwise it never gives way.")
                }
                entry = body
            } else {
                entry = try condition(loop.conditions, yes: body, no: next)
            }
            if reachesLoop(index, from: entry) {
                throw refuse(loop.whileKeyword, "Each path back to a process loop must await a step.")
            }
            loops[index] = entry
            return entry
        }
        if let guarded = item.item.as(GuardStmtSyntax.self) {
            let otherwise = try sequence(Array(guarded.body.statements), then: next, breakTo: breakTo)
            return try condition(guarded.conditions, yes: next, no: otherwise)
        }
        if let declaration = item.item.as(VariableDeclSyntax.self) {
            guard declaration.bindingSpecifier.tokenKind == .keyword(.let), declaration.bindings.count == 1,
                let binding = declaration.bindings.first, let name = binding.pattern.as(IdentifierPatternSyntax.self),
                let source = binding.initializer?.value
            else { throw refuse(declaration, "A process keeps a value from a step: `let name = try await step()`.") }
            let kept = Gate.ProcessBinding(identifier: name.identifier, conditional: false, node: Syntax(name))
            return try awaitedPosition(source, kept: kept, exit: .plain(next))
        }
        var expression = item.item.as(ExprSyntax.self)
        if let wrapped = item.item.as(ExpressionStmtSyntax.self) { expression = wrapped.expression }
        guard let expression else { throw refuse(item, "This kind of statement is not in a process yet.") }
        if let branch = expression.as(IfExprSyntax.self) { return try self.branch(branch, then: next, breakTo: breakTo) }
        return try awaitedPosition(expression, kept: nil, exit: .plain(next))
    }

    mutating func condition(
        _ conditions: ConditionElementListSyntax, yes: Gate.ProcessNext, no: Gate.ProcessNext
    ) throws(Failure) -> Gate.ProcessNext {
        let exit = Gate.ProcessExit.decision(onTrue: yes, onFalse: no)
        if conditions.count == 1, let only = conditions.first {
            switch only.condition {
            case .expression(let test):
                if let name = test.as(DeclReferenceExprSyntax.self)?.baseName {
                    return .test(name, yes, no)
                }
                return try awaitedPosition(test, kept: nil, exit: exit)
            case .optionalBinding(let binding):
                if binding.bindingSpecifier.tokenKind == .keyword(.let), let name = binding.pattern.as(IdentifierPatternSyntax.self),
                    let source = binding.initializer?.value {
                    let kept = Gate.ProcessBinding(identifier: name.identifier, conditional: true, node: Syntax(binding))
                    return try awaitedPosition(source, kept: kept, exit: exit)
                }
            default: break
            }
        }
        throw refuse(conditions, "Test one awaited Bool or bind one optional with `let value = try await step()`.")
    }

    private mutating func branch(
        _ node: IfExprSyntax, then next: Gate.ProcessNext, breakTo: Gate.ProcessNext?
    ) throws(Failure) -> Gate.ProcessNext {
        let yes = try sequence(Array(node.body.statements), then: next, breakTo: breakTo)
        var no = next
        switch node.elseBody {
        case .none: break
        case .codeBlock(let block): no = try sequence(Array(block.statements), then: next, breakTo: breakTo)
        case .ifExpr(let chained): no = try branch(chained, then: next, breakTo: breakTo)
        }
        return try condition(node.conditions, yes: yes, no: no)
    }
}
