import SwiftSyntax
import SwiftTLACheckedModel

/// Swift the gate cannot translate to TLA+ still runs.
///
/// Translation comes first: a statement the gate can read as TLA+ is read that way, and TLC judges it. Only when the
/// gate refuses a statement of an action's own body does that statement, with everything after it, become
/// `Stmt.untranslated`. The check runs it as the author's compiled Swift, the purity scan checks everything it can
/// reach, and the export takes its writes from a table of what the check saw (`UntranslatedResults`). So each construct the gate
/// learns to translate leaves this path by itself.
///
/// The model may hold only plain stored state: no members, links, queues, outputs, process positions or services. The
/// rest of the action may not hold anything that only the gate can read: a `#when` or other macro, `assert`,
/// `previous`, `try`, `await`, `throw` or `return`. Those keep the gate's refusal, and so does a refusal that says the
/// Swift itself is wrong, such as a type that does not match.
extension StmtReader {
    func untranslated(_ rest: ArraySlice<CodeBlockItemSyntax>, _ scope: Scope) -> Stmt? {
        // A model with members, links, queues, outputs or process positions keeps the gate's refusal for now.
        // A model with services keeps it too: a request is answered by the service, which only the gate can place.
        guard let first = rest.first, let last = rest.last, scope.fields.allSatisfy({ $0.storage == .state }),
              expressions.requests.isEmpty else { return nil }
        let plain = scope.fields.filter { $0.storage == .state }.map(\.name)
        let other = Set(scope.fields.filter { $0.storage != .state }.map(\.name))
        let finder = UntranslatedSyntax(stored: Set(plain), other: other)
        for item in rest { finder.walk(item) }
        guard !finder.onlyTheGateReads else { return nil }
        let from = expressions.span(first)
        let to = expressions.span(last)
        let span = SourceSpan(file: from.file, utf8: from.utf8.lowerBound..<to.utf8.upperBound)
        var reads: [Expr] = []
        for (index, field) in scope.fields.enumerated() where field.storage == .state {
            reads.append(.field(FieldID(index), field.type, at: span))
        }
        for (index, parameter) in scope.parameters.enumerated() {
            reads.append(.parameter(ParameterID(index), parameter.type, at: span))
        }
        let writes: Set<Int> = finder.writesAll
            ? Set(scope.fields.indices.filter { scope.fields[$0].storage == .state })
            : Set(finder.written.compactMap { name in scope.fields.firstIndex { $0.name == name && $0.storage == .state } })
        let source = rest.map { $0.trimmedDescription }.joined(separator: "\n")
        return .untranslated(Untranslated(source: source, span: span, reads: reads, writes: writes))
    }
}

/// What untranslated statements write, and whether they hold something only the gate may read.
private final class UntranslatedSyntax: SyntaxVisitor {
    let stored: Set<String>
    let other: Set<String>
    var onlyTheGateReads = false
    var written: Set<String> = []
    /// A call to one of the model's own mutating methods, or a write to `self`, can write any field.
    var writesAll = false

    init(stored: Set<String>, other: Set<String>) {
        self.stored = stored
        self.other = other
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: MacroExpansionExprSyntax) -> SyntaxVisitorContinueKind { onlyTheGateReads = true; return .skipChildren }
    override func visit(_ node: MacroExpansionDeclSyntax) -> SyntaxVisitorContinueKind { onlyTheGateReads = true; return .skipChildren }
    override func visit(_ node: TryExprSyntax) -> SyntaxVisitorContinueKind { onlyTheGateReads = true; return .skipChildren }
    override func visit(_ node: AwaitExprSyntax) -> SyntaxVisitorContinueKind { onlyTheGateReads = true; return .skipChildren }
    override func visit(_ node: ThrowStmtSyntax) -> SyntaxVisitorContinueKind { onlyTheGateReads = true; return .skipChildren }
    override func visit(_ node: ReturnStmtSyntax) -> SyntaxVisitorContinueKind { onlyTheGateReads = true; return .skipChildren }
    /// A build condition: the check runs one build, and the app may run another.
    override func visit(_ node: IfConfigDeclSyntax) -> SyntaxVisitorContinueKind { onlyTheGateReads = true; return .skipChildren }

    override func visit(_ node: DeclReferenceExprSyntax) -> SyntaxVisitorContinueKind {
        let name = node.baseName.text
        if other.contains(name) || Self.modelWords.contains(name) { onlyTheGateReads = true }
        // `Int.max` and `MemoryLayout<T>.size` differ by platform; `values.max()` is a call and stays.
        if Self.platformWords.contains(name), node.parent?.is(FunctionCallExprSyntax.self) != true,
           node.parent?.as(MemberAccessExprSyntax.self).map({ $0.parent?.is(FunctionCallExprSyntax.self) != true }) ?? true {
            onlyTheGateReads = true
        }
        return .visitChildren
    }

    override func visit(_ node: InfixOperatorExprSyntax) -> SyntaxVisitorContinueKind {
        let assigns = node.operator.is(AssignmentExprSyntax.self)
            || node.operator.as(BinaryOperatorExprSyntax.self).map { Self.isCompoundAssignment($0.operator.text) } == true
        if assigns { write(node.leftOperand) }
        return .visitChildren
    }

    override func visit(_ node: InOutExprSyntax) -> SyntaxVisitorContinueKind {
        write(node.expression)
        return .visitChildren
    }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        // `place.method(...)` may mutate the place; `method(...)` or `self.method(...)` may be the model's own
        // mutating method.
        if let access = node.calledExpression.as(MemberAccessExprSyntax.self) {
            if let base = access.base {
                if Self.isSelf(base) { writesAll = true } else { write(base) }
            }
        } else if node.calledExpression.is(DeclReferenceExprSyntax.self) {
            writesAll = true
        }
        return .visitChildren
    }

    /// The stored property a place starts from: `queue` in `queue[0].name`.
    private func write(_ place: ExprSyntax) {
        var current = place
        while true {
            if let access = current.as(MemberAccessExprSyntax.self) {
                guard let base = access.base else { return }
                if Self.isSelf(base) { written.insert(access.declName.baseName.text); return }
                current = base
            } else if let subscripted = current.as(SubscriptCallExprSyntax.self) {
                current = subscripted.calledExpression
            } else if let forced = current.as(ForceUnwrapExprSyntax.self) {
                current = forced.expression
            } else if let optional = current.as(OptionalChainingExprSyntax.self) {
                current = optional.expression
            } else if let reference = current.as(DeclReferenceExprSyntax.self) {
                if reference.baseName.tokenKind == .keyword(.self) { writesAll = true; return }
                if stored.contains(reference.baseName.text) { written.insert(reference.baseName.text) }
                return
            } else if let tuple = current.as(TupleExprSyntax.self) {
                for element in tuple.elements { write(element.expression) }
                return
            } else {
                return
            }
        }
    }

    /// Words the model's macros give a meaning: an assertion the checker reports, and the claims' views of history.
    private static let modelWords: Set<String> = ["assert", "previous", "lastOutputs"]
    /// Reads of the platform, which the compiler folds to one platform's constant, and of where the code was built.
    private static let platformWords: Set<String> = ["MemoryLayout", "bitWidth", "max", "min"]

    private static func isSelf(_ node: ExprSyntax) -> Bool {
        node.as(DeclReferenceExprSyntax.self)?.baseName.tokenKind == .keyword(.self)
    }

    private static func isCompoundAssignment(_ text: String) -> Bool {
        text.hasSuffix("=") && !["==", "!=", "<=", ">=", "===", "!=="].contains(text)
    }
}

extension Refusal {
    /// Whether the gate read the Swift and found it wrong, rather than finding Swift it cannot translate.
    var saysTheSwiftIsWrong: Bool {
        switch rule {
        case .typeMismatch, .resultType, .argumentLabel, .argumentType, .lastOutputsOutsideInvariant, .foreignModelWord,
             .markerPlacement, .optionalTry, .unknownName, .unknownMember,
             .modelFunctionCall: true
        default: false
        }
    }
}
