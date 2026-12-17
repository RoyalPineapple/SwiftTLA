import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport

extension ParserSession {
    /// Resolve calls and their continuations before the existing scheduler, type checker and two backends.
    func registerProcess(
        _ process: StructModelSyntax.ProcessMethod, model: StructModelSyntax,
        helpers: StructActionHelpers, captures: StructHelperCaptures, into components: inout TLASpec
    ) throws {
        let population = try process.parameter.map { try parameterDomain($0, model: model.typeName) }
        let procedures = try authoredProcessProcedures(model)
        let calls = Dictionary(uniqueKeysWithValues: procedures.map { ($0.source.swiftName, $0) })
        let steps = try lowerProcessTurns(process, actions: model.actions.filter(\.isProcessTurn),
            processType: population?.element, procedures: calls, helpers: helpers, captures: captures)
        let declarations = try procedures.map { procedure -> AlgorithmComponentModel in
            let source = procedure.source
            let steps: [AlgorithmStepModel]
            if source.isAsync {
                let names = Set(source.turns.map(\.swiftName))
                let flow = StructModelSyntax.ProcessMethod(function: source.function, name: source.name, parameter: nil, names: names)
                steps = try lowerProcessTurns(flow, actions: source.turns, processType: nil, procedures: calls,
                    parameters: procedure.parameters, owner: source.name, helpers: helpers, captures: captures)
            } else {
                let action = source.turns[0]
                let label = AlgorithmLabelModel(name: action.formalName)
                let scope = procedure.parameters.reduce(sourceScope) { scope, parameter in
                    scope.extending(binding: parameter.key, to: parameter.value.expression, shape: parameter.value.type)
                }
                let paths = ProcessFlow.Continuations(pending: [.goto(label)], completed: [.return],
                    onTrue: [], onFalse: [], onNil: nil)
                let statements = try processBody(action, scope: scope, helpers: helpers, forwarded: nil,
                    paths: paths, procedures: [:])
                if let conflict = captures.reorderedRead(in: statements) {
                    throw SourceParseDiagnostic(message: "Helper '\(conflict.helper)' reads '\(conflict.field)' after a write.",
                        source: action.function)
                }
                recordProcessTurn(action, procedure: source.name)
                steps = [.init(label: label, statements: statements)]
            }
            return .procedure(.init(name: source.name, parameters: procedure.slots, components: steps.map(AlgorithmComponentModel.step)))
        }
        let instructions = steps.map(AlgorithmComponentModel.step)
        if let population, let parameter = process.parameter {
            let (fairness, excluded) = try processFairness(process, model: model)
            declarationLocations.processDomains.append((parameter.domain?.positionAfterSkippingLeadingTrivia
                ?? parameter.syntax.positionAfterSkippingLeadingTrivia).utf8Offset)
            let family = AlgorithmProcessModel(typeName: population.element.swiftType, population: .family(population.domain),
                fairness: fairness, components: instructions, resolvedElementType: population.element, fairnessExcludedLabels: excluded)
            components.sourceAlgorithms.append(Algorithm(model: .init(name: process.name, displayLabel: process.displayLabel,
                components: declarations + [.process(family)])))
        } else if declarations.isEmpty, steps.count == 1, let step = steps.first,
                  step.statements.last == .goto(step.label),
                  !model.definitionNodes.contains(where: { $0.tokens(viewMode: .sourceAccurate).contains { $0.text == "isFinished" } }) {
            let loop = AlgorithmStepModel(label: step.label, statements: Array(step.statements.dropLast()),
                loopCondition: .value(.bool(true)))
            components.sourceAlgorithms.append(Algorithm(model: .init(name: process.name, displayLabel: process.displayLabel,
                components: [.step(loop)])))
        } else {
            components.sourceAlgorithms.append(Algorithm(model: .init(name: process.name, displayLabel: process.displayLabel,
                components: declarations + instructions)))
        }
    }

    private func lowerProcessTurns(
        _ process: StructModelSyntax.ProcessMethod, actions: [StructModelSyntax.ActionMethod], processType: CompiledValueType?,
        procedures: [String: AuthoredProcessProcedure], parameters: [String: ProcessFlow.Value] = [:], owner: String? = nil,
        helpers: StructActionHelpers, captures: StructHelperCaptures
    ) throws -> [AlgorithmStepModel] {
        guard let body = process.function.body else { return [] }
        let immediateBooleanResults = ProcessFlow.immediateBooleanResultSteps(in: body.statements)
        var returnSites: [AlgorithmLabelModel: ([AlgorithmStatementModel], FunctionDeclSyntax)] = [:]
        var turns: [String: ProcessFlow.Step] = [:]
        for action in actions {
            let inputs = try StructModelSyntax.parameters(of: action.function)
            let types = try inputs.map { try sourceTypeResolver.resolve($0.type) }
            var entry = sourceScope
            if let first = inputs.first, let processType {
                entry = entry.extending(binding: first.name, to: .currentProcess, shape: processType)
            }
            guard turns[action.swiftName] == nil else {
                throw SourceParseDiagnostic(message: "An awaited method must have one definition.", source: action.function)
            }
            let forwarded: ProcessFlow.Value?
            if immediateBooleanResults.contains(action.swiftName) {
                guard action.resultKind == .optional, let optional = action.payloadType?.as(OptionalTypeSyntax.self),
                      (try? sourceTypeResolver.resolve(optional.wrappedType)) == .bool else {
                    throw SourceParseDiagnostic(message: "Use a step returning `Bool?` for an immediate process result test.",
                        source: action.function.signature)
                }
                forwarded = nil
            } else {
                forwarded = try processResult(of: action, in: entry, process: process)
                if owner != nil, forwarded != nil {
                    throw SourceParseDiagnostic(message: "An awaited procedure result may control the next turn. Use a procedure parameter for data.",
                        source: action.function)
                }
            }
            let label = AlgorithmLabelModel(name: action.formalName)
            turns[action.swiftName] = ProcessFlow.Step(label: label,
                parameterLabels: inputs.map { $0.syntax.firstName.text == "_" ? nil : $0.syntax.firstName.sourceIdentifierName },
                parameterTypes: types, kind: action.resultKind, forwarded: forwarded) { [self] _, arguments, paths in
                var scope = sourceScope
                for (index, argument) in arguments.enumerated() {
                    scope = scope.extending(binding: inputs[index].name, to: argument, shape: types[index])
                }
                // The generated machine calls the author's method with the value an earlier turn returned. That value
                // waits in the field the lowering reads here; record it so the machine reads the same field.
                let handed = arguments.map { argument in
                    ProcessResultStorage(expression: argument).map { GeneratedSurface.HandedValue(field: $0.root, indexed: $0.indexed) }
                }
                if owner == nil, handed.contains(where: { $0 != nil }) { processHandedValues[action.swiftName] = handed }
                let statements = try processBody(action, scope: scope, helpers: helpers, forwarded: forwarded,
                    paths: paths, procedures: procedures)
                if Self.endsWithProcedureCall(statements) {
                    returnSites[label] = (paths.completed, action.function)
                }
                if let conflict = captures.reorderedRead(in: statements) {
                    throw SourceParseDiagnostic(message: "Helper '\(conflict.helper)' reads '\(conflict.field)' after a write.",
                        source: action.function)
                }
                return statements
            }
            recordProcessTurn(action, procedure: owner)
        }
        let steps = try ProcessFlow.lower(body.statements, processParameter: process.parameter?.name, steps: turns,
            procedureParameters: parameters, returnsFromProcedure: owner != nil)
        try validateProcessResults(steps, forwarded: turns.values.compactMap(\.forwarded), process: process)
        for (index, step) in steps.enumerated() {
            guard let (resume, source) = returnSites[step.label] else { continue }
            let next: [AlgorithmStatementModel] = steps.indices.contains(index + 1) ? [.goto(steps[index + 1].label)] : [.stop]
            guard resume == next else {
                throw SourceParseDiagnostic(message: "A @Procedure must return to the next labeled process turn.", source: source)
            }
        }
        return steps
    }

    private func recordProcessTurn(_ action: StructModelSyntax.ActionMethod, procedure: String?) {
        let name = procedure.map { "procedure.\($0).\(action.formalName)" } ?? action.formalName
        authoredActionNames[name] = procedure == nil ? action.swiftName : name
        declarationLocations.actions[name, default: []].append(action.function.positionAfterSkippingLeadingTrivia.utf8Offset)
    }

    private func processBody(
        _ action: StructModelSyntax.ActionMethod, scope: TypedFacadeScope, helpers: StructActionHelpers,
        forwarded: ProcessFlow.Value?, paths: ProcessFlow.Continuations,
        procedures: [String: AuthoredProcessProcedure]
    ) throws -> [AlgorithmStatementModel] {
        algorithmParseFailure = nil
        algorithmSourceDiagnostic = nil
        let kind = action.resultKind
        let isAsync = action.function.signature.effectSpecifiers?.asyncSpecifier != nil
        func result(_ syntax: ExprSyntax, _ local: TypedFacadeScope) -> [AlgorithmStatementModel]? {
            func pass(_ value: StateExpr, to destination: [AlgorithmStatementModel]) -> [AlgorithmStatementModel] {
                // A failed read belongs to the producing turn, even if the consumer never runs.
                [.letBinding(variable: .local(structuralBinderName(.expression, of: syntax)), value: value, destination)]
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
                if let onNil = paths.onNil {
                    return immediateBooleanReturn(syntax, scope: local, paths: paths, onNil: onNil)
                }
                if kind == .optional && syntax.is(NilLiteralExprSyntax.self) { return paths.onFalse }
                guard let forwarded, decodeTypedFacadeValue(syntax, scope: local) == forwarded.expression else { return nil }
                return pass(forwarded.expression, to: kind == .optional ? paths.onTrue : paths.completed)
            }
        }

        if kind != .unit, let value = Self.singleExpression(in: action.body), let direct = result(value, scope) {
            return direct
        }
        guard let statements = parseAlgorithmStatements(action.body, macros: specBindings.statementMacros, scope: scope,
            helpers: helpers, processReturn: kind == .unit ? nil : result,
            processProcedures: kind == .unit ? procedures.filter { $0.value.source.isAsync == isAsync } : [:]) else {
            throw algorithmSourceDiagnostic ?? SourceParseDiagnostic(
                message: algorithmParseFailure ?? "Unsupported process step.", source: action.function)
        }
        if kind == .unit {
            let callsProcedure = Self.endsWithProcedureCall(statements)
            guard !isAsync || callsProcedure else {
                throw SourceParseDiagnostic(message: "An asynchronous turn must end by awaiting a @Procedure.", source: action.function)
            }
            return callsProcedure ? statements : statements + paths.completed
        }
        guard Self.finishesTurn(statements) else {
            throw SourceParseDiagnostic(message: "End every branch with a step result. No statements may follow a return.",
                source: action.function)
        }
        return statements
    }

    private func immediateBooleanReturn(
        _ syntax: ExprSyntax,
        scope: TypedFacadeScope,
        paths: ProcessFlow.Continuations,
        onNil: [AlgorithmStatementModel]
    ) -> [AlgorithmStatementModel]? {
        if let group = syntax.as(TupleExprSyntax.self), group.elements.count == 1,
           let element = group.elements.first, element.label == nil {
            return immediateBooleanReturn(element.expression, scope: scope, paths: paths, onNil: onNil)
        }
        if syntax.is(NilLiteralExprSyntax.self) { return onNil }
        if let member = syntax.as(MemberAccessExprSyntax.self), member.base == nil, member.declName.argumentNames == nil,
           member.declName.baseName.text == "none" { return onNil }
        if let conditional = Self.swiftConditional(syntax),
           let test = decodeTypedFacadeValue(conditional.condition, scope: scope, expectedType: .bool),
           let yes = immediateBooleanReturn(conditional.then, scope: scope, paths: paths, onNil: onNil),
           let no = immediateBooleanReturn(conditional.else, scope: scope, paths: paths, onNil: onNil) {
            return [.ifElse(test, yes, no)]
        }
        if let call = syntax.as(FunctionCallExprSyntax.self), let member = call.calledExpression.as(MemberAccessExprSyntax.self),
           member.base == nil, member.declName.argumentNames == nil, member.declName.baseName.text == "some",
           call.arguments.count == 1, let argument = call.arguments.first, argument.label == nil,
           call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
           let value = decodeTypedFacadeValue(argument.expression, scope: scope, expectedType: .bool) {
            return [.ifElse(value, paths.onTrue, paths.onFalse)]
        }
        if let value = decodeTypedFacadeValue(syntax, scope: scope, expectedType: .bool), Self.producesBoolean(value) {
            return [.ifElse(value, paths.onTrue, paths.onFalse)]
        }
        algorithmSourceDiagnostic = .init(message: "Return `nil`, a Boolean expression, or `.some(value)` from this process step.",
            source: syntax)
        return nil
    }

    /// A possibly absent Swift lookup can decode to a payload expression. An implicit
    /// promotion needs a Boolean-producing operation rather than such a lookup.
    private static func producesBoolean(_ value: StateExpr) -> Bool {
        switch value {
        case .value(.bool), .equal, .notEqual, .lessThan, .lessOrEqual, .greaterThan, .greaterOrEqual,
             .not, .and, .or, .exists, .forAll: true
        default: false
        }
    }

    private static func finishesTurn(_ statements: [AlgorithmStatementModel]) -> Bool {
        guard let last = statements.last else { return false }
        switch last {
        case .goto, .stop, .return: return true
        case .letBinding(_, _, let body), .with(_, _, let body): return finishesTurn(body)
        case .ifElse(_, let yes, let no): return finishesTurn(yes) && finishesTurn(no)
        default: return false
        }
    }
}
