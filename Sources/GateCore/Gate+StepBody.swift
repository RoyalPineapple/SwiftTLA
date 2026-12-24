import SwiftSyntax

extension Gate {
    /// A step's straight-line statements and how it leaves them. Keep indices
    /// into the Swift blocks so the reader can bind them to the statements.
    package struct StepBody: Sendable {
        private let count: Int
        private let end: End

        private indirect enum End: Sendable {
            case advance, pending, payload(progress: Bool), continuation
            case branch(yes: StepBody, no: StepBody, after: StepBody?)
        }

        struct Block {
            let statements: ArraySlice<CodeBlockItemSyntax>
            let exit: Exit
        }

        indirect enum Exit {
            /// `pending` keeps the `return .pending` it came from.
            case advance(ExprSyntax?), pending(Syntax), continuation
            case branch(ConditionElementListSyntax, then: Block, else: Block, after: Block?, at: Syntax)
        }

        static func read(
            _ items: [CodeBlockItemSyntax], result: StepResult, at node: some SyntaxProtocol,
            continuing: Bool = false, implicit: Bool = false
        ) throws(HeaderError) -> Self {
            func returned(_ value: ExprSyntax?, at source: some SyntaxProtocol) throws(HeaderError) -> End {
                if result.kind.mayPend {
                    let unit = result.kind == .progressUnit
                    if let value, let progress = ProgressReturn(value) {
                        switch progress {
                        case .pending: return .pending
                        case .completed(let payload) where (payload == nil) == unit:
                            return unit ? .advance : .payload(progress: true)
                        default: break
                        }
                    }
                    throw HeaderError(message: unit ? "Return `.pending` or `.completed()`." : "Return `.pending` or `.completed(value)`.",
                        source: value.map(Syntax.init) ?? Syntax(source))
                }
                if result.kind == .unit {
                    guard value == nil else { throw HeaderError(message: "This step returns nothing.", source: source) }
                    return .advance
                }
                guard value != nil else { throw HeaderError(message: "This way through the step returns nothing.", source: source) }
                return .payload(progress: false)
            }

            if implicit, result.kind != .unit, items.count == 1, let only = expression(items[0]),
               !hasReturn(only) {
                return try .init(count: 0, end: returned(only, at: only))
            }
            for (index, item) in items.enumerated() {
                if let statement = item.item.as(ReturnStmtSyntax.self) {
                    guard index == items.count - 1 else {
                        throw HeaderError(message: "No statements may follow a return.", source: items[index + 1])
                    }
                    return try .init(count: index, end: returned(statement.expression, at: statement))
                }
                guard let branch = split(item, rest: items[(index + 1)...], checking: true) else { continue }
                guard branch.test != nil else {
                    throw HeaderError(message: "Before a `return` in a step, a condition is one Bool; join several with `&&`.",
                        source: branch.conditions)
                }
                let after: Self?
                if branch.after.isEmpty { after = nil } else {
                    after = try read(Array(branch.after), result: result, at: item, continuing: continuing)
                }
                let resumes = continuing || after != nil
                let yes = try read(branch.yes, result: result, at: item, continuing: resumes)
                let no = try read(branch.no, result: result, at: item, continuing: !branch.guardStatement && resumes)
                return .init(count: index, end: .branch(yes: yes, no: no, after: after))
            }
            guard continuing || result.kind == .unit else {
                throw HeaderError(message: "This way through the step returns nothing.", source: items.last.map(Syntax.init) ?? Syntax(node))
            }
            return .init(count: items.count, end: continuing ? .continuation : .advance)
        }

        /// Reattach the checked paths to the corresponding syntax tree. A
        /// differently shaped block is an error, never a new interpretation.
        func bind(_ items: [CodeBlockItemSyntax]) throws(HeaderError) -> Block {
            func mismatch() -> HeaderError {
                HeaderError(message: "Missing the checked step result.", source: CodeBlockItemListSyntax(items))
            }
            guard items.count >= count else { throw mismatch() }
            let exit: Exit
            switch end {
            case .pending:
                guard items.indices.contains(count) else { throw mismatch() }
                exit = .pending(Syntax(items[count]))
            case .advance: exit = .advance(nil)
            case .continuation: exit = .continuation
            case .payload(let progress):
                guard items.indices.contains(count),
                      let value = items[count].item.as(ReturnStmtSyntax.self)?.expression ?? Self.expression(items[count]) else {
                    throw mismatch()
                }
                if progress {
                    guard let payload = value.as(FunctionCallExprSyntax.self)?.arguments.first?.expression else { throw mismatch() }
                    exit = .advance(payload)
                } else {
                    exit = .advance(value)
                }
            case .branch(let yes, let no, let after):
                guard items.indices.contains(count), let branch = Self.split(items[count], rest: items[(count + 1)...], checking: false),
                      branch.test != nil else { throw mismatch() }
                let tail: Block?
                if let after { tail = try after.bind(Array(branch.after)) } else { tail = nil }
                exit = try .branch(branch.conditions, then: yes.bind(branch.yes), else: no.bind(branch.no), after: tail, at: branch.source)
            }
            return Block(statements: items.prefix(count), exit: exit)
        }

        private static func expression(_ item: CodeBlockItemSyntax) -> ExprSyntax? {
            item.item.as(ExprSyntax.self) ?? item.item.as(ExpressionStmtSyntax.self)?.expression
        }

        private static func hasReturn(_ expression: some SyntaxProtocol) -> Bool {
            expression.tokens(viewMode: .sourceAccurate).contains { $0.tokenKind == .keyword(.return) }
        }

        private struct Branch {
            let source: Syntax, conditions: ConditionElementListSyntax
            let yes: [CodeBlockItemSyntax], no: [CodeBlockItemSyntax], after: ArraySlice<CodeBlockItemSyntax>
            var guardStatement: Bool { source.is(GuardStmtSyntax.self) }
            var test: ExprSyntax? {
                guard conditions.count == 1, case .expression(let value)? = conditions.first?.condition else { return nil }
                return value
            }
        }

        private static func split(_ item: CodeBlockItemSyntax, rest: ArraySlice<CodeBlockItemSyntax>, checking: Bool) -> Branch? {
            if let statement = item.item.as(GuardStmtSyntax.self) {
                // `guard condition else { throw reason }` says no, like `#when`; it is not a way through the step.
                if Gate.refusalCondition(statement) != nil { return nil }
                return Branch(source: Syntax(statement), conditions: statement.conditions,
                    yes: Array(rest), no: Array(statement.body.statements), after: [])
            }
            guard let branch = expression(item)?.as(IfExprSyntax.self), !checking || hasReturn(branch) else { return nil }
            let other: [CodeBlockItemSyntax]
            switch branch.elseBody {
            case .none: other = []
            case .codeBlock(let block): other = Array(block.statements)
            case .ifExpr(let chained): other = [CodeBlockItemSyntax(item: .expr(ExprSyntax(chained)))]
            }
            return Branch(source: Syntax(branch), conditions: branch.conditions, yes: Array(branch.body.statements), no: other, after: rest)
        }
    }
}
