import SwiftSyntax
import SwiftTLA
import SwiftTLAGateCore

extension ParserSession {
    func processResult(
        of action: StructModelSyntax.ActionMethod,
        in scope: TypedFacadeScope,
        process: StructModelSyntax.ProcessMethod
    ) throws(SourceParseDiagnostic) -> ProcessFlow.Value? {
        switch action.resultKind {
        case .unit, .progressUnit, .progressBoolean: return nil
        case .boolean:
            guard let body = process.function.body,
                  Gate.AwaitedCalls(in: body).boundResults.contains(action.swiftName) else { return nil }
        case .value, .progressValue, .optional: break
        }
        guard let declared = action.payloadType else { return nil }
        let payloadType = declared.as(OptionalTypeSyntax.self)?.wrappedType ?? declared
        guard let type = try? sourceTypeResolver.resolve(payloadType), type.resolved else {
            throw SourceParseDiagnostic(message: "Declare a supported result type for this process step.", source: payloadType)
        }

        let returns = ProcessResultReturns(viewMode: .sourceAccurate)
        returns.walk(action.body)
        let returned = returns.expressions.isEmpty ? Self.singleExpression(in: action.body).map { [$0] } ?? [] : returns.expressions
        var storage: StateExpr?
        for expression in returned {
            guard let payload = try processResultPayload(expression, kind: action.resultKind) else { continue }
            guard let value = decodeTypedFacadeValue(payload, scope: scope),
                  let location = ProcessResultStorage(expression: value),
                  location.indexed == (process.parameter != nil),
                  let field = authoredStateFields.first(where: { $0.field.name == location.root }),
                  resultStorageType(field.type, process: process) == type,
                  action.resultKind != .optional || !location.indexed || payload.is(ForceUnwrapExprSyntax.self)
                    || field.isTotalMap else {
                let expected = process.parameter == nil ? "a state field" : "a state dictionary entry indexed by this process ID"
                throw SourceParseDiagnostic(message: "Return the result directly from \(expected). Use `!` when a dictionary "
                    + "read in the value branch must succeed.", source: payload)
            }
            guard storage == nil || storage == value else {
                throw SourceParseDiagnostic(message: "Each completed return of a step must read the same process result field.",
                    source: payload)
            }
            storage = value
        }
        guard let storage else {
            throw SourceParseDiagnostic(message: "This step must have a completed return that supplies its bound result.",
                source: action.function)
        }
        return ProcessFlow.Value(expression: storage, type: type)
    }

    private func resultStorageType(_ field: CompiledValueType, process: StructModelSyntax.ProcessMethod) -> CompiledValueType? {
        guard let parameter = process.parameter else { return field }
        guard case .dictionary(let key, let value) = field, (try? sourceTypeResolver.resolve(parameter.type)) == key else { return nil }
        return value
    }

    private func processResultPayload(_ expression: ExprSyntax, kind: ProcessFlow.ResultKind)
        throws(SourceParseDiagnostic) -> ExprSyntax? {
        if kind == .optional, expression.is(NilLiteralExprSyntax.self) { return nil }
        guard kind == .progressValue else { return expression }
        if let result = expression.as(MemberAccessExprSyntax.self),
           result.base == nil, result.declName.baseName.text == "pending" { return nil }
        if let call = expression.as(FunctionCallExprSyntax.self),
           let result = call.calledExpression.as(MemberAccessExprSyntax.self),
           result.base == nil, result.declName.baseName.text == "completed",
           call.arguments.count == 1, let argument = call.arguments.first, argument.label == nil,
           call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty { return argument.expression }
        throw SourceParseDiagnostic(message: "Return `.pending` or `.completed(value)` from this progress step.", source: expression)
    }

    /// Unlike the next turn, an independent action can run between the producer and consumer.
    func conflictingProcessResult(in statements: [AlgorithmStatementModel]) -> String? {
        let saved = Set(processHandedValues.values.flatMap { $0.compactMap { $0?.field } })
        guard !saved.isEmpty else { return nil }
        return ProcessResultStorage.writes(in: statements).first { saved.contains($0.root) }?.root
    }

    func validateProcessResults(
        _ steps: [AlgorithmStepModel],
        forwarded: [ProcessFlow.Value],
        process: StructModelSyntax.ProcessMethod
    ) throws(SourceParseDiagnostic) {
        guard process.parameter != nil else { return }
        let roots = Set(forwarded.compactMap { ProcessResultStorage(expression: $0.expression)?.root })
        guard !roots.isEmpty else { return }
        for step in steps {
            if let target = ProcessResultStorage.writes(in: step.statements).first(where: {
                roots.contains($0.root) && ProcessResultStorage.index(of: $0) != .currentProcess
            }) {
                throw SourceParseDiagnostic(message: "Step '\(step.label.name)' writes '\(target.root)' outside its own process slot. "
                    + "A stored process result must survive turns by other processes.", source: process.function)
            }
        }
    }
}

/// The physical field that carries a result until the awaiting process resumes.
struct ProcessResultStorage {
    let root: String
    let indexed: Bool

    init?(expression: StateExpr) {
        switch expression {
        case .variable(let root):
            self.root = root
            indexed = false
        case .functionApply(.variable(let root), .currentProcess):
            self.root = root
            indexed = true
        default: return nil
        }
    }

    static func index(of target: AlgorithmLValueModel) -> StateExpr? {
        switch target {
        case .function(.root(_), let key), .dictionaryEntry(.root(_), let key): key
        case .element(let base, _), .field(let base, _), .function(let base, _), .dictionaryEntry(let base, _): index(of: base)
        case .root: nil
        }
    }

    static func writes(in statements: [AlgorithmStatementModel]) -> [AlgorithmLValueModel] {
        var work = Array(statements.reversed())
        var result: [AlgorithmLValueModel] = []
        while let statement = work.popLast() {
            switch statement {
            case .set(let target, _): result.append(target)
            case .parallel(let assignments): result.append(contentsOf: assignments.map(\.target))
            case .letBinding(_, _, let body), .with(_, _, let body), .choose(_, _, let body):
                work.append(contentsOf: body.reversed())
            case .ifElse(_, let first, let second), .either(let first, let second):
                work.append(contentsOf: second.reversed())
                work.append(contentsOf: first.reversed())
            case .rejected, .when, .assert, .goto, .call, .return, .stop, .skip: break
            }
        }
        return result
    }
}

private final class ProcessResultReturns: SyntaxVisitor {
    var expressions: [ExprSyntax] = []

    override func visit(_ node: ReturnStmtSyntax) -> SyntaxVisitorContinueKind {
        if let expression = node.expression { expressions.append(expression) }
        return .skipChildren
    }

    override func visit(_ node: ClosureExprSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
}
