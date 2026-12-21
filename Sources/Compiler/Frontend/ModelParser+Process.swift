import SwiftSyntax
import SwiftTLA
import SwiftTLACheckedModel
import SwiftTLACompilerSupport
import SwiftTLAGateCore

extension ParserSession {
    /// Adapt the checked turns to the scheduler's control layout.
    func registerProcess(
        _ process: StructModelSyntax.ProcessMethod, model: StructModelSyntax,
        helpers: StructActionHelpers, captures: StructHelperCaptures, into components: inout TLASpec
    ) throws {
        let population = try process.parameter.map { try parameterDomain($0, model: model.typeName) }
        guard let checked = process.checked, let plan = checked.plan else {
            throw process.diagnostic ?? SourceParseDiagnostic(message: "The gate could not resolve this process.",
                source: process.function)
        }
        let name = checked.name.tla ?? Name.unescaped(checked.name.swift)
        let turns = try checkedTurns(model, process: checked, plan: plan, population: population,
            helpers: helpers, captures: captures, into: &components)
        let steps = turns.compactMap { $0.owner == nil ? $0.step : nil }
        // Preserve declaration order for position numbering. A stored procedure
        // has at least one turn of its own, all sharing the same checked frame.
        let declarations = try (plan.storesFrames ? model.procedures : []).map { procedure -> AlgorithmComponentModel in
            guard let step = procedure.turns.first,
                  let frame = plan.turns.first(where: { $0.name == step.swiftName })?.frame else {
                throw SourceParseDiagnostic(message: "Missing a checked procedure frame.", source: procedure.function.name)
            }
            let parameters = try frame.arguments.enumerated().map { index, argument -> AlgorithmProcedureParameterModel in
                guard let type = CompiledValueType.checkedStorage(argument.type),
                      let initial = AlgorithmProcedureParameterModel.initialValue(for: type) else {
                    throw SourceParseDiagnostic(message: "Missing a checked procedure argument.", source: procedure.function.name)
                }
                return .init(root: AlgorithmProcedureParameterModel.rootName(at: index), initial: .value(initial), swiftTypeName: type.swiftType)
            }
            let body = turns.compactMap { $0.owner == frame.procedure ? AlgorithmComponentModel.step($0.step) : nil }
            return .procedure(.init(name: frame.procedure, parameters: parameters, components: body))
        }
        let startsFinished = plan.entry == nil
        let instructions = steps.map(AlgorithmComponentModel.step)
        // Give each instance one obligation over its turns. An unrelated input cannot
        // satisfy it, even when the process has no ID and shares the model with actions.
        if let fair = plan.turns.first(where: { $0.fairness != .none })?.fairness {
            let eligible = plan.turns.compactMap { $0.fairness == fair ? $0.action : nil }
            let strong = fair == .strong || fair == .strongEach
            components.fairness.append(fairnessGroup(eligible, strong: strong, each: checked.family != nil))
        }
        if let population, let parameter = process.parameter {
            declarationLocations.processDomains.append((parameter.domain?.positionAfterSkippingLeadingTrivia
                ?? parameter.syntax.positionAfterSkippingLeadingTrivia).utf8Offset)
            let family = AlgorithmProcessModel(typeName: population.element.swiftType, population: .family(population.domain),
                fairness: .none, components: instructions, resolvedElementType: population.element)
            components.sourceAlgorithms.append(Algorithm(model: .init(name: name, startsFinished: startsFinished,
                components: declarations + [.process(family)])))
        } else if plan.canOmitPosition, let step = steps.first, step.statements.last == .goto(step.label) {
            let loop = AlgorithmStepModel(label: step.label, statements: Array(step.statements.dropLast()),
                loopCondition: .value(.bool(true)))
            components.sourceAlgorithms.append(Algorithm(model: .init(name: name,
                components: [.step(loop)])))
        } else {
            components.sourceAlgorithms.append(Algorithm(model: .init(name: name, startsFinished: startsFinished,
                components: declarations + instructions)))
        }
    }

    struct TurnPaths {
        let pending: [AlgorithmStatementModel]
        let completed: [AlgorithmStatementModel]
        let onFalse: [AlgorithmStatementModel]
        let onNil: [AlgorithmStatementModel]?
    }

    func processBody(
        _ action: StructModelSyntax.ActionMethod, scope: TypedFacadeScope, helpers: StructActionHelpers,
        paths: TurnPaths,
        save: ((StateExpr?) -> [AlgorithmStatementModel])? = nil
    ) throws -> [AlgorithmStatementModel] {
        algorithmParseFailure = nil
        algorithmSourceDiagnostic = nil
        let kind = action.turnResult.kind
        func result(_ payload: ExprSyntax, _ local: TypedFacadeScope) -> [AlgorithmStatementModel]? {
            if let onNil = paths.onNil {
                return immediateBooleanReturn(payload, scope: local, paths: paths, onNil: onNil)
            }
            if let save {
                let expression: ExprSyntax
                switch Gate.OptionalValue(payload) {
                case .absent: return save(nil)
                case .present(let value): expression = value
                case nil: expression = payload
                }
                guard let value = decodeTypedFacadeValue(expression, scope: local) else { return nil }
                return save(value)
            }
            guard let value = decodeTypedFacadeValue(payload, scope: local) else { return nil }
            guard kind == .boolean || kind == .progressBoolean else { return nil }
            return [.ifElse(value, paths.completed, paths.onFalse)]
        }

        func instructions(
            _ block: Gate.StepBody.Block, in local: TypedFacadeScope, continuing next: [AlgorithmStatementModel]?
        ) -> [AlgorithmStatementModel]? {
            // A plain step's transfer follows the complete lexical block.
            if kind == .unit, case .advance(nil) = block.exit {
                return parseAlgorithmStatements(block.statements, scope: local, helpers: helpers).map { $0 + paths.completed }
            }
            return parseAlgorithmStatements(block.statements, scope: local, helpers: helpers) { scope in
                switch block.exit {
                case .continuation: return next
                case .pending: return paths.pending
                case .advance(nil): return paths.completed
                case .advance(let value?): return result(value, scope)
                case .branch(let tests, let yes, let no, let after, let site):
                    guard let predicate = self.parseSwiftIfConditions(tests, scope: scope, primitives: helpers.primitives)
                    else { return nil }
                    let tail: [AlgorithmStatementModel]?
                    if let after {
                        guard let rest = instructions(after, in: scope, continuing: next) else { return nil }
                        tail = rest
                    } else {
                        tail = next
                    }
                    guard let yes = instructions(yes, in: scope, continuing: tail),
                          let no = instructions(no, in: scope, continuing: tail) else { return nil }
                    if predicate.observesChoice, let start = site.firstToken(viewMode: .sourceAccurate) {
                        let fallback = site.as(IfExprSyntax.self)?.elseKeyword ?? site.as(GuardStmtSyntax.self)?.elseKeyword
                        let selected = self.markingChoice(yes, at: start, through: tests)
                        let other = fallback.map { self.markingChoice(no, at: $0, through: $0) } ?? no
                        return [predicate.branch(selected, otherwise: other)]
                    }
                    return [predicate.branch(yes, otherwise: no)]
                }
            }
        }

        guard let exits = action.turnResult.body else {
            throw SourceParseDiagnostic(message: "Missing the checked step results.", source: action.function)
        }
        let block: Gate.StepBody.Block
        do { block = try exits.bind(Array(action.body)) } catch {
            throw SourceParseDiagnostic(message: error.message, source: error.source)
        }
        guard let statements = instructions(block, in: scope, continuing: nil) else {
            throw algorithmSourceDiagnostic ?? SourceParseDiagnostic(
                message: algorithmParseFailure ?? "Unsupported process step.", source: action.function)
        }
        return effectBinding == nil ? statements : ProcessStepRequests.assignedOnce(statements)
    }

    private func immediateBooleanReturn(
        _ syntax: ExprSyntax,
        scope: TypedFacadeScope,
        paths: TurnPaths,
        onNil: [AlgorithmStatementModel]
    ) -> [AlgorithmStatementModel]? {
        if let group = syntax.as(TupleExprSyntax.self), group.elements.count == 1,
           let element = group.elements.first, element.label == nil {
            return immediateBooleanReturn(element.expression, scope: scope, paths: paths, onNil: onNil)
        }
        if let constructor = Gate.OptionalValue(syntax) {
            switch constructor {
            case .absent: return onNil
            case .present(let payload):
                guard let value = decodeTypedFacadeValue(payload, scope: scope, expectedType: .bool) else { return nil }
                return [.ifElse(value, paths.completed, paths.onFalse)]
            }
        }
        if let conditional = Self.swiftConditional(syntax),
           let test = decodeTypedFacadeValue(conditional.condition, scope: scope, expectedType: .bool),
           let yes = immediateBooleanReturn(conditional.then, scope: scope, paths: paths, onNil: onNil),
           let no = immediateBooleanReturn(conditional.else, scope: scope, paths: paths, onNil: onNil) {
            return [.ifElse(test, yes, no)]
        }
        guard let value = decodeTypedFacadeValue(syntax, scope: scope, expectedType: .bool) else { return nil }
        return [.ifElse(value, paths.completed, paths.onFalse)]
    }
}
