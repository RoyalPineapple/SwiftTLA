import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport

extension ParserSession {
    /// Resolve calls and their continuations before the existing scheduler, type checker and two backends.
    func registerProcess(
        _ process: StructModelSyntax.ProcessMethod, model: StructModelSyntax,
        helpers: StructActionHelpers, captures: StructHelperCaptures, into components: inout TLASpec
    ) throws {
        guard let body = process.function.body else { return }
        let population = try process.parameter.map { try parameterDomain($0, model: model.typeName) }
        var turns: [String: ProcessFlow.Step] = [:]
        for action in model.actions {
            let parameters = try StructModelSyntax.parameters(of: action.function)
            let types = try parameters.map { try sourceTypeResolver.resolve($0.type) }
            var entry = sourceScope
            if let first = parameters.first, let population {
                entry = entry.extending(binding: first.name, to: .currentProcess, shape: population.element)
            }
            guard turns[action.swiftName] == nil else {
                throw SourceParseDiagnostic(message: "An awaited method must have one definition.", source: action.function)
            }
            let forwarded = try processResult(of: action, in: entry, process: process)
            turns[action.swiftName] = ProcessFlow.Step(label: .init(name: action.formalName),
                parameterLabels: parameters.map { $0.syntax.firstName.text == "_" ? nil : $0.syntax.firstName.sourceIdentifierName },
                parameterTypes: types, kind: action.resultKind, forwarded: forwarded) { [self] _, arguments, paths in
                var scope = sourceScope
                for (index, argument) in arguments.enumerated() {
                    scope = scope.extending(binding: parameters[index].name, to: argument, shape: types[index])
                }
                let statements = try processBody(action, scope: scope, helpers: helpers, forwarded: forwarded, paths: paths)
                if let conflict = captures.reorderedRead(in: statements) {
                    throw SourceParseDiagnostic(message: "Helper '\(conflict.helper)' reads '\(conflict.field)' after a write.",
                        source: action.function)
                }
                return statements
            }
            authoredActionNames[action.formalName] = action.swiftName
            declarationLocations.actions[action.formalName, default: []].append(action.function.positionAfterSkippingLeadingTrivia.utf8Offset)
        }
        let steps = try ProcessFlow.lower(body.statements, processParameter: process.parameter?.name, steps: turns)
        try validateProcessResults(steps, forwarded: turns.values.compactMap(\.forwarded), process: process)
        let instructions = steps.map(AlgorithmComponentModel.step)
        if let population, let parameter = process.parameter {
            let (fairness, excluded) = try processFairness(model)
            declarationLocations.processDomains.append((parameter.domain?.positionAfterSkippingLeadingTrivia
                ?? parameter.syntax.positionAfterSkippingLeadingTrivia).utf8Offset)
            let family = AlgorithmProcessModel(typeName: population.element.swiftType, population: .family(population.domain),
                fairness: fairness, components: instructions, resolvedElementType: population.element, fairnessExcludedLabels: excluded)
            components.sourceAlgorithms.append(Algorithm(model: .init(name: process.name, components: [.process(family)])))
        } else if steps.count == 1, let step = steps.first, step.statements.last == .goto(step.label),
                  !model.definitionNodes.contains(where: { $0.tokens(viewMode: .sourceAccurate).contains { $0.text == "isFinished" } }) {
            // Keep the authored PlusCal loop. AlgorithmLowering can omit its redundant
            // program counter without losing the source algorithm or its configuration.
            let loop = AlgorithmStepModel(label: step.label, statements: Array(step.statements.dropLast()),
                loopCondition: .value(.bool(true)))
            components.sourceAlgorithms.append(Algorithm(model: .init(name: process.name, components: [.step(loop)])))
        } else {
            components.sourceAlgorithms.append(Algorithm(model: .init(name: process.name, components: instructions)))
        }
    }

    private func processBody(
        _ action: StructModelSyntax.ActionMethod, scope: TypedFacadeScope, helpers: StructActionHelpers,
        forwarded: ProcessFlow.Value?, paths: ProcessFlow.Continuations
    ) throws -> [AlgorithmStatementModel] {
        algorithmParseFailure = nil
        algorithmSourceDiagnostic = nil
        let kind = action.resultKind
        func result(_ syntax: ExprSyntax, _ local: TypedFacadeScope) -> [AlgorithmStatementModel]? {
            func pass(_ value: StateExpr, to destination: [AlgorithmStatementModel]) -> [AlgorithmStatementModel] {
                // A failed read belongs to the producing turn, even if the consumer never runs.
                [.letBinding(variable: structuralBinderName(.expression, of: syntax), value: value, destination)]
            }
            switch kind {
            case .unit:
                return nil
            case .boolean:
                guard let condition = decodeTypedFacadeValue(syntax, scope: local) else { return nil }
                if let forwarded {
                    guard condition == forwarded.expression else { return nil }
                    return pass(condition, to: paths.completed)
                }
                return [.ifElse(condition, paths.onTrue, paths.onFalse)]
            case .progressUnit, .progressBoolean, .progressValue:
                if let pending = syntax.as(MemberAccessExprSyntax.self), pending.base == nil, pending.declName.argumentNames == nil,
                   pending.declName.baseName.text == "pending" { return paths.pending }
                guard let call = syntax.as(FunctionCallExprSyntax.self),
                      let member = call.calledExpression.as(MemberAccessExprSyntax.self),
                      member.base == nil, member.declName.argumentNames == nil, member.declName.baseName.text == "completed",
                      call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty else { return nil }
                if kind == .progressUnit { return call.arguments.isEmpty ? paths.completed : nil }
                guard call.arguments.count == 1, let argument = call.arguments.first, argument.label == nil,
                      let value = decodeTypedFacadeValue(argument.expression, scope: local) else { return nil }
                if kind == .progressBoolean { return [.ifElse(value, paths.onTrue, paths.onFalse)] }
                guard let forwarded, value == forwarded.expression else { return nil }
                return pass(forwarded.expression, to: paths.completed)
            case .optional, .value:
                if kind == .optional && syntax.is(NilLiteralExprSyntax.self) { return paths.onFalse }
                guard let forwarded, decodeTypedFacadeValue(syntax, scope: local) == forwarded.expression else { return nil }
                return pass(forwarded.expression, to: kind == .optional ? paths.onTrue : paths.completed)
            }
        }

        if kind != .unit, let value = Self.singleExpression(in: action.body), let direct = result(value, scope) {
            return direct
        }
        guard let statements = parseAlgorithmStatements(action.body, macros: specBindings.statementMacros, scope: scope,
            helpers: helpers, processReturn: kind == .unit ? nil : result) else {
            throw algorithmSourceDiagnostic ?? SourceParseDiagnostic(
                message: algorithmParseFailure ?? "Unsupported process step.", source: action.function)
        }
        if kind == .unit { return statements + paths.completed }
        guard Self.finishesTurn(statements) else {
            throw SourceParseDiagnostic(message: "End every branch with a step result. No statements may follow a return.",
                source: action.function)
        }
        return statements
    }

    private static func finishesTurn(_ statements: [AlgorithmStatementModel]) -> Bool {
        guard let last = statements.last else { return false }
        switch last {
        case .goto, .stop: return true
        case .letBinding(_, _, let body), .with(_, _, let body): return finishesTurn(body)
        case .ifElse(_, let yes, let no): return finishesTurn(yes) && finishesTurn(no)
        default: return false
        }
    }
}
