import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport

/// Lowers the continuation of an authored process to the same labeled steps used by Algorithm.
/// Each await owns one existing label. Swift control between awaits selects the next label.
enum ProcessFlow {
    enum ResultKind: Equatable {
        case unit
        case boolean
        case value
        case optional
        case progressUnit
        case progressBoolean
        case progressValue
    }

    struct Value {
        let expression: StateExpr
        let type: CompiledValueType
    }

    struct Continuations {
        let pending: [AlgorithmStatementModel]
        let completed: [AlgorithmStatementModel]
        let onTrue: [AlgorithmStatementModel]
        let onFalse: [AlgorithmStatementModel]
    }

    struct Step {
        let label: AlgorithmLabelModel
        let parameterLabels: [String?]
        let parameterTypes: [CompiledValueType]
        let kind: ResultKind
        /// The step decoder establishes that this post-turn read supplies the completed result.
        let forwarded: Value?
        let lower: (FunctionCallExprSyntax, [StateExpr], Continuations) throws -> [AlgorithmStatementModel]
    }

    static func stepNames(in statements: CodeBlockItemListSyntax) -> Set<String> {
        let collector = AwaitedNames(viewMode: .sourceAccurate)
        collector.walk(statements)
        return collector.names
    }

    static func bindsResult(of step: String, in statements: CodeBlockItemListSyntax) -> Bool {
        let collector = AwaitedNames(viewMode: .sourceAccurate)
        collector.walk(statements)
        return collector.boundResults.contains(step)
    }

    static func lower(
        _ statements: CodeBlockItemListSyntax,
        processParameter: String?,
        steps: [String: Step]
    ) throws -> [AlgorithmStepModel] {
        let block = try parse(statements)
        var lowerer = Lowerer(steps: steps, processParameter: processParameter)
        let result = try lowerer.lower(block, continuingTo: .done, breakingTo: nil, bindings: .init())
        guard !result.isEmpty else {
            throw SourceParseDiagnostic(message: "A @Process body needs an awaited step.", source: statements)
        }
        return result
    }

    private struct Invocation {
        let name: String
        let call: FunctionCallExprSyntax

        init?(_ expression: ExprSyntax) {
            guard let awaited = expression.as(AwaitExprSyntax.self),
                  let call = awaited.expression.as(FunctionCallExprSyntax.self),
                  let name = Self.methodName(call.calledExpression),
                  call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty else { return nil }
            self.name = name
            self.call = call
        }

        private static func methodName(_ expression: ExprSyntax) -> String? {
            let reference: DeclReferenceExprSyntax
            if let direct = expression.as(DeclReferenceExprSyntax.self) {
                reference = direct
            } else if let member = expression.as(MemberAccessExprSyntax.self),
                      member.base?.as(DeclReferenceExprSyntax.self)?.baseName.tokenKind == .keyword(.self) {
                reference = member.declName
            } else {
                return nil
            }
            guard reference.argumentNames == nil else { return nil }
            return reference.baseName.sourceIdentifierName
        }
    }

    private final class AwaitedNames: SyntaxVisitor {
        var names: Set<String> = []
        var boundResults: Set<String> = []
        var foundAwait = false

        override func visit(_ node: PatternBindingSyntax) -> SyntaxVisitorContinueKind {
            if let value = node.initializer?.value, let invocation = Invocation(value) { boundResults.insert(invocation.name) }
            return .visitChildren
        }

        override func visit(_ node: AwaitExprSyntax) -> SyntaxVisitorContinueKind {
            foundAwait = true
            if let invocation = Invocation(ExprSyntax(node)) { names.insert(invocation.name) }
            return .visitChildren
        }
    }

    private enum Endpoint {
        case step(AlgorithmLabelModel)
        case done

        var statements: [AlgorithmStatementModel] {
            switch self {
            case .step(let label): [.goto(label)]
            case .done: [.stop]
            }
        }
    }

    private indirect enum Flow {
        case call(Invocation, binding: TokenSyntax?)
        case branch(Invocation, then: [Flow], otherwise: [Flow])
        case conditionalLoop(Invocation, binding: TokenSyntax?, body: [Flow])
        case infiniteLoop([Flow])
        case loopBreak(BreakStmtSyntax)
        case stop

        var firstInvocation: Invocation? {
            switch self {
            case .call(let invocation, _), .branch(let invocation, _, _), .conditionalLoop(let invocation, _, _): invocation
            case .infiniteLoop(let body): body.first?.firstInvocation
            case .loopBreak, .stop: nil
            }
        }

        var canFallThrough: Bool {
            switch self {
            case .call, .conditionalLoop: true
            case .branch(_, let then, let otherwise):
                (then.last?.canFallThrough ?? true) || (otherwise.last?.canFallThrough ?? true)
            case .infiniteLoop(let body): body.contains(where: \.breaksCurrentLoop)
            case .loopBreak, .stop: false
            }
        }

        var breaksCurrentLoop: Bool {
            switch self {
            case .loopBreak: true
            case .branch(_, let then, let otherwise):
                then.contains(where: \.breaksCurrentLoop) || otherwise.contains(where: \.breaksCurrentLoop)
            case .call, .conditionalLoop, .infiniteLoop, .stop: false
            }
        }
    }

    private static func parse(_ statements: CodeBlockItemListSyntax) throws -> [Flow] {
        var block: [Flow] = []
        for statement in statements {
            if block.last?.canFallThrough == false {
                throw SourceParseDiagnostic(message: "This process statement follows a path that cannot fall through.", source: statement)
            }
            block.append(try parse(statement))
        }
        return block
    }

    private static func parse(_ statement: CodeBlockItemSyntax) throws -> Flow {
        if let loop = statement.item.as(WhileStmtSyntax.self) {
            return try parse(loop)
        }
        if let guardStatement = statement.item.as(GuardStmtSyntax.self) {
            return try parse(guardStatement)
        }
        if let leave = statement.item.as(BreakStmtSyntax.self), leave.label == nil {
            return .loopBreak(leave)
        }
        if let end = statement.item.as(ReturnStmtSyntax.self), end.expression == nil {
            return .stop
        }
        if let expression = statement.item.as(ExprSyntax.self) ?? statement.item.as(ExpressionStmtSyntax.self)?.expression {
            if let invocation = Invocation(expression) { return .call(invocation, binding: nil) }
            if let branch = expression.as(IfExprSyntax.self) { return try parse(branch) }
        }
        if let declaration = statement.item.as(VariableDeclSyntax.self), declaration.bindingSpecifier.text == "let",
           declaration.bindings.count == 1, let binding = declaration.bindings.first, binding.accessorBlock == nil,
           let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
           let value = binding.initializer?.value, let invocation = Invocation(value) {
            guard binding.typeAnnotation == nil, declaration.attributes.isEmpty, declaration.modifiers.isEmpty else {
                throw SourceParseDiagnostic(message: "Infer the type of the process binding from the awaited step.", source: binding)
            }
            return .call(invocation, binding: name)
        }
        throw SourceParseDiagnostic(message: "Use an awaited model step, `let` of an awaited result, an awaited "
            + "condition, `while true`, bare `break`, or bare `return` in a @Process body.", source: statement)
    }

    private static func parse(_ loop: WhileStmtSyntax) throws -> Flow {
        guard loop.conditions.count == 1, let condition = loop.conditions.first else {
            throw SourceParseDiagnostic(message: "A process loop has one condition.", source: loop.conditions)
        }
        switch condition.condition {
        case .expression(let expression):
            if expression.as(BooleanLiteralExprSyntax.self)?.literal.text == "true" {
                let body = try parse(loop.body.statements)
                guard body.first?.firstInvocation != nil else {
                    throw SourceParseDiagnostic(message: "An unconditional process loop must begin with an awaited step.", source: loop)
                }
                return .infiniteLoop(body)
            }
            if let invocation = Invocation(expression) {
                return .conditionalLoop(invocation, binding: nil, body: try parse(loop.body.statements))
            }
        case .optionalBinding(let binding):
            if binding.bindingSpecifier.text == "let", let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
               let value = binding.initializer?.value, let invocation = Invocation(value) {
                guard binding.typeAnnotation == nil else {
                    throw SourceParseDiagnostic(message: "Infer the type of the process binding from the awaited step.", source: binding)
                }
                return .conditionalLoop(invocation, binding: name, body: try parse(loop.body.statements))
            }
        default: break
        }
        throw SourceParseDiagnostic(message: "Use `while true`, `while await predicate()`, or "
            + "`while let value = await step()` in a @Process body.", source: condition)
    }

    private static func parse(_ branch: IfExprSyntax) throws -> Flow {
        let invocation = try predicate(in: branch.conditions)
        let otherwise: [Flow]
        switch branch.elseBody {
        case .ifExpr(let next)?: otherwise = [try parse(next)]
        case .codeBlock(let block)?: otherwise = try parse(block.statements)
        case nil: otherwise = []
        }
        return .branch(invocation, then: try parse(branch.body.statements), otherwise: otherwise)
    }

    private static func parse(_ branch: GuardStmtSyntax) throws -> Flow {
        let invocation = try predicate(in: branch.conditions)
        let otherwise = try parse(branch.body.statements)
        guard otherwise.last?.canFallThrough == false else {
            throw SourceParseDiagnostic(message: "A process `guard` must exit its scope on the false branch.", source: branch.body)
        }
        return .branch(invocation, then: [], otherwise: otherwise)
    }

    private static func predicate(in conditions: ConditionElementListSyntax) throws -> Invocation {
        guard conditions.count == 1, let condition = conditions.first,
              case .expression(let expression) = condition.condition, let invocation = Invocation(expression) else {
            throw SourceParseDiagnostic(message: "A process branch tests one awaited Boolean step.", source: conditions)
        }
        return invocation
    }

    /// A carrier may be read by the next turn. Keep expired names in the lexical scope
    /// so a later use cannot silently resolve to a model property with the same spelling.
    private struct Bindings {
        var values: [String: Value] = [:]
        var available: Set<String> = []

        mutating func receive(_ value: Value, as name: String) {
            values[name] = value
            available.insert(name)
        }
    }

    private struct Lowerer {
        let steps: [String: Step]
        let processParameter: String?
        private var usedLabels: Set<AlgorithmLabelModel> = []

        init(steps: [String: Step], processParameter: String?) {
            self.steps = steps
            self.processParameter = processParameter
        }

        mutating func lower(
            _ block: [Flow],
            continuingTo exit: Endpoint,
            breakingTo loopExit: Endpoint?,
            bindings initialBindings: Bindings
        ) throws -> [AlgorithmStepModel] {
            var bindings = initialBindings
            var result: [AlgorithmStepModel] = []
            for index in block.indices {
                let next = try endpoint(of: block.dropFirst(index + 1).first, fallingThroughTo: exit, breakingTo: loopExit)
                switch block[index] {
                case .call(let invocation, let binding):
                    let step = try step(for: invocation)
                    let value = try resultBinding(binding, of: invocation, step: step)
                    result.append(try lower(invocation, step: step, bindings: bindings,
                        continuations: continuations(for: step, completed: next, otherwise: next)))
                    bindings.available.removeAll()
                    if let value { bindings.receive(value.value, as: value.name) }
                case .branch(let invocation, let then, let otherwise):
                    let step = try conditionalStep(for: invocation, binding: nil)
                    let whenTrue = try endpoint(of: then.first, fallingThroughTo: next, breakingTo: loopExit)
                    let whenFalse = try endpoint(of: otherwise.first, fallingThroughTo: next, breakingTo: loopExit)
                    result.append(try lower(invocation, step: step, bindings: bindings,
                        continuations: continuations(for: step, completed: whenTrue, otherwise: whenFalse)))
                    bindings.available.removeAll()
                    result += try lower(then, continuingTo: next, breakingTo: loopExit, bindings: bindings)
                    result += try lower(otherwise, continuingTo: next, breakingTo: loopExit,
                        bindings: bindings)
                case .conditionalLoop(let invocation, let binding, let body):
                    bindings.available.removeAll()
                    let step = try conditionalStep(for: invocation, binding: binding)
                    let entry = Endpoint.step(step.label)
                    let whenTrue = try endpoint(of: body.first, fallingThroughTo: entry, breakingTo: next)
                    var loopBindings = bindings
                    if let binding {
                        let value = try forwardedValue(of: invocation, step: step, binding: binding)
                        loopBindings.receive(value, as: binding.sourceIdentifierName)
                    }
                    result.append(try lower(invocation, step: step, bindings: bindings,
                        continuations: continuations(for: step, completed: whenTrue, otherwise: next)))
                    result += try lower(body, continuingTo: entry, breakingTo: next,
                        bindings: loopBindings)
                case .infiniteLoop(let body):
                    bindings.available.removeAll()
                    let entry = try endpoint(of: body.first, fallingThroughTo: .done, breakingTo: next)
                    result += try lower(body, continuingTo: entry, breakingTo: next,
                        bindings: bindings)
                case .loopBreak(let syntax):
                    _ = try breakTarget(loopExit, source: syntax)
                case .stop: break
                }
            }
            return result
        }

        private func endpoint(of flow: Flow?, fallingThroughTo next: Endpoint, breakingTo loopExit: Endpoint?) throws -> Endpoint {
            guard let flow else { return next }
            if case .loopBreak(let syntax) = flow { return try breakTarget(loopExit, source: syntax) }
            guard let invocation = flow.firstInvocation else { return .done }
            return .step(try step(for: invocation).label)
        }

        private func breakTarget(_ target: Endpoint?, source: BreakStmtSyntax) throws -> Endpoint {
            guard let target else {
                throw SourceParseDiagnostic(message: "A process `break` must be inside a loop.", source: source)
            }
            return target
        }

        private func step(for invocation: Invocation) throws -> Step {
            guard let step = steps[invocation.name] else {
                throw SourceParseDiagnostic(message: "'\(invocation.name)' does not name a process step.", source: invocation.call)
            }
            return step
        }

        private func conditionalStep(for invocation: Invocation, binding: TokenSyntax?) throws -> Step {
            let step = try step(for: invocation)
            let allowed: [ResultKind] = binding == nil ? [.boolean, .progressBoolean] : [.optional]
            guard allowed.contains(step.kind) else {
                let expected = binding == nil ? "Bool or Progress<Bool>" : "an optional value"
                throw SourceParseDiagnostic(message: "This awaited condition must return \(expected).", source: invocation.call)
            }
            return step
        }

        private func resultBinding(_ binding: TokenSyntax?, of invocation: Invocation, step: Step)
            throws -> (name: String, value: Value)? {
            guard let binding else {
                guard step.kind == .unit || step.kind == .progressUnit else {
                    throw SourceParseDiagnostic(message: "Use the result of '\(invocation.name)' in a process condition or a `let`.",
                        source: invocation.call)
                }
                return nil
            }
            guard step.kind == .value || step.kind == .progressValue || step.kind == .boolean else {
                throw SourceParseDiagnostic(message: "Bind a value-returning step with `let` or unwrap an optional step with `while let`.",
                    source: binding)
            }
            return (binding.sourceIdentifierName, try forwardedValue(of: invocation, step: step, binding: binding))
        }

        private func forwardedValue(of invocation: Invocation, step: Step, binding: TokenSyntax) throws -> Value {
            guard binding.sourceIdentifierName != processParameter else {
                throw SourceParseDiagnostic(message: "A process result cannot shadow its process identifier.", source: binding)
            }
            guard let value = step.forwarded else {
                throw SourceParseDiagnostic(message: "The result of '\(invocation.name)' needs a value available at the next process step.",
                    source: invocation.call)
            }
            return value
        }

        private func continuations(for step: Step, completed: Endpoint, otherwise: Endpoint) -> Continuations {
            Continuations(pending: [.goto(step.label)], completed: completed.statements,
                onTrue: completed.statements, onFalse: otherwise.statements)
        }

        private mutating func lower(
            _ invocation: Invocation,
            step: Step,
            bindings: Bindings,
            continuations: Continuations
        ) throws -> AlgorithmStepModel {
            guard usedLabels.insert(step.label).inserted else {
                throw SourceParseDiagnostic(message: "A process step label can be awaited at only one source site.", source: invocation.call)
            }
            if invocation.call.calledExpression.is(DeclReferenceExprSyntax.self), bindings.values[invocation.name] != nil {
                throw SourceParseDiagnostic(message: "A bound process value cannot be awaited as a step.", source: invocation.call)
            }
            let arguments = invocation.call.arguments
            guard arguments.map({ $0.label?.sourceIdentifierName }) == step.parameterLabels,
                  arguments.count == step.parameterTypes.count else {
                throw SourceParseDiagnostic(message: "Await '\(invocation.name)' with its declared argument labels.", source: invocation.call)
            }
            if let processParameter {
                guard let first = arguments.first, Self.referenceName(in: first.expression) == processParameter else {
                    throw SourceParseDiagnostic(message: "Pass the process identifier '\(processParameter)' as the first step argument.",
                        source: invocation.call)
                }
            }
            var usedResults: Set<String> = []
            let values = try zip(arguments, step.parameterTypes).enumerated().map { index, pair -> StateExpr in
                let (argument, type) = pair
                if index == 0, processParameter != nil { return .currentProcess }
                let nested = AwaitedNames(viewMode: .sourceAccurate)
                nested.walk(argument.expression)
                guard !nested.foundAwait else {
                    throw SourceParseDiagnostic(message: "Bind the awaited result before passing it to another step.", source: argument)
                }
                guard let name = Self.referenceName(in: argument.expression), let value = bindings.values[name] else {
                    throw SourceParseDiagnostic(message: "Pass an earlier awaited result to this step.", source: argument)
                }
                guard bindings.available.contains(name) else {
                    throw SourceParseDiagnostic(message: "Pass the stored result '\(name)' to the next awaited step.", source: argument)
                }
                guard value.type == type else {
                    throw SourceParseDiagnostic(message: "The result '\(name)' has type \(value.type.swiftType). This step expects "
                        + "\(type.swiftType).", source: argument)
                }
                usedResults.insert(name)
                return value.expression
            }
            let statements = try step.lower(invocation.call, values, continuations)
            let carriers = Set(usedResults.compactMap { name in
                bindings.values[name].flatMap { ProcessResultStorage(expression: $0.expression)?.root }
            })
            if !carriers.isEmpty, let target = ProcessResultStorage.writes(in: statements).first(where: { carriers.contains($0.root) }) {
                throw SourceParseDiagnostic(message: "A step that consumes a stored process result cannot write '\(target.root)'. "
                    + "A pending turn must retain the result for its next attempt.", source: invocation.call)
            }
            return .init(label: step.label, statements: statements)
        }

        private static func referenceName(in expression: ExprSyntax) -> String? {
            guard let reference = expression.as(DeclReferenceExprSyntax.self), reference.argumentNames == nil else { return nil }
            return reference.baseName.sourceIdentifierName
        }
    }
}
