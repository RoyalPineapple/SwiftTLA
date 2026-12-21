import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport
import SwiftTLAGateCore

extension ParserSession {
    /// Resolve calls and their continuations before the existing scheduler, type checker and two backends.
    func registerProcess(
        _ process: StructModelSyntax.ProcessMethod, model: StructModelSyntax,
        helpers: StructActionHelpers, captures: StructHelperCaptures, into components: inout TLASpec
    ) throws {
        let population = try process.parameter.map { try parameterDomain($0, model: model.typeName) }
        let procedures = model.storesProcedureFrames || model.checkedProcess == nil ? try authoredProcessProcedures(model) : []
        guard let checked = model.checkedProcess, let plan = checked.plan else {
            throw model.processDiagnostic ?? SourceParseDiagnostic(message: "The gate could not resolve this process.",
                source: process.function)
        }
        let turns = try checkedTurns(model, process: checked, plan: plan, population: population,
            helpers: helpers, captures: captures, into: &components)
        let steps = turns.compactMap { $0.owner == nil ? $0.step : nil }
        let blocks = procedures.map { procedure in
            (procedure: procedure, steps: turns.compactMap { $0.owner == procedure.source.name ? $0.step : nil })
        }
        if !procedures.isEmpty {
            processProcedureCalls = try procedureCalls(process: steps, procedures: blocks, at: process.function.name)
        }
        let declarations = blocks.map { procedure, steps -> AlgorithmComponentModel in
            .procedure(.init(name: procedure.source.name, parameters: procedure.slots, components: steps.map(AlgorithmComponentModel.step)))
        }
        let startsFinished = plan.entry == nil
        let instructions = steps.map(AlgorithmComponentModel.step)
        // Give each instance one obligation over its turns. An unrelated input cannot
        // satisfy it, even when the process has no ID and shares the model with actions.
        let eligible = model.processTurns.compactMap { turn, action in
            StructModelSyntax.attribute(named: "Unfair", in: turn.function.attributes) == nil ? action : nil
        }
        if !eligible.isEmpty {
            components.fairness.append(fairnessGroup(eligible, strong: process.stronglyFair, each: population != nil))
        }
        if let population, let parameter = process.parameter {
            declarationLocations.processDomains.append((parameter.domain?.positionAfterSkippingLeadingTrivia
                ?? parameter.syntax.positionAfterSkippingLeadingTrivia).utf8Offset)
            let family = AlgorithmProcessModel(typeName: population.element.swiftType, population: .family(population.domain),
                fairness: .none, components: instructions, resolvedElementType: population.element)
            components.sourceAlgorithms.append(Algorithm(model: .init(name: process.name, startsFinished: startsFinished,
                components: declarations + [.process(family)])))
        } else if !startsFinished, declarations.isEmpty, steps.count == 1, let step = steps.first,
                  model.checkedProcess?.plan?.turns.first?.bindings.isEmpty != false,
                  step.statements.last == .goto(step.label),
                  !model.definitionNodes.contains(where: Self.readsFinishedPosition) {
            let loop = AlgorithmStepModel(label: step.label, statements: Array(step.statements.dropLast()),
                loopCondition: .value(.bool(true)))
            components.sourceAlgorithms.append(Algorithm(model: .init(name: process.name,
                components: [.step(loop)])))
        } else {
            components.sourceAlgorithms.append(Algorithm(model: .init(name: process.name, startsFinished: startsFinished,
                components: declarations + instructions)))
        }
    }

    /// Where the calls stand at each step inside a procedure, as the formal steps leave them. A call pushes a frame with
    /// the procedure, the step after the calling step, and every parameter slot as it was; then it sets the callee's
    /// slots to the arguments. A return restores the frame. Each procedure is awaited at one place, so following the calls
    /// from the process function gives each procedure one stack and one set of slot values. A slot starts at its
    /// initial value, and outside every call it holds that value again.
    /// Calls that do not follow that shape are rejected: the machine runs the author's methods and could not say what
    /// each frame and slot holds.
    private func procedureCalls(
        process: [AlgorithmStepModel], procedures: [(procedure: AuthoredProcessProcedure, steps: [AlgorithmStepModel])],
        at location: TokenSyntax
    ) throws -> GeneratedSurface.ProcedureCalls {
        typealias Value = GeneratedSurface.ProcedureValue
        func unsupported(_ actual: String, _ action: String) -> SourceParseDiagnostic {
            SourceParseDiagnostic(message: "The machine cannot follow this process's procedure calls: \(actual).",
                source: location, expected: "procedure calls whose frames and parameter slots the machine can follow",
                actual: actual, nextSafeAction: action)
        }
        func value(_ expression: StateExpr, in slots: [String: Value]) -> Value? {
            switch expression {
            case .currentProcess: .process
            case .value(.int(let number)): .int(number)
            case .value(.bool(let flag)): .bool(flag)
            case .value(.string(let text)): .string(text)
            case .variable(let root): slots[root]
            default: nil
            }
        }
        var initial: [String: Value] = [:]
        for slot in procedures.flatMap({ $0.procedure.slots }) {
            // Two procedures that name a slot alike would share it.
            guard initial[slot.root] == nil else {
                throw unsupported("two procedures name the parameter slot '\(slot.root)'",
                    "Give each procedure's parameters names no other procedure uses.")
            }
            guard let start = value(slot.initial, in: [:]) else {
                throw unsupported("the parameter slot '\(slot.root)' starts at a value that is not a literal",
                    "Start each procedure parameter at an Int, Bool or String literal.")
            }
            initial[slot.root] = start
        }
        var contexts: [String: GeneratedSurface.ProcedureContext] = [:]
        var called: Set<String> = []
        var work: [(owner: String?, steps: [AlgorithmStepModel], frames: [GeneratedSurface.ProcedureFrame], slots: [String: Value])]
            = [(nil, process, [], initial)]
        while let item = work.popLast() {
            let (owner, steps, frames, slots) = item
            func action(_ step: AlgorithmStepModel) -> String {
                owner.map { "procedure.\($0).\(step.label.name)" } ?? step.label.name
            }
            for (index, step) in steps.enumerated() {
                if owner != nil {
                    contexts[action(step)] = .init(frames: frames, slots: slots)
                }
                for (target, arguments) in Self.procedureCallStatements(in: step.statements) {
                    // A call returns to the step listed after the calling step, or to the end after the last one.
                    let returns = steps.indices.contains(index + 1) ? action(steps[index + 1]) : nil
                    guard called.insert(target).inserted else {
                        throw unsupported("procedure '\(target)' is called more than once",
                            "Call each procedure from one place.")
                    }
                    guard owner == nil || returns != nil else {
                        throw unsupported("procedure '\(target)' is called by the last step of another procedure",
                            "Add a step after the call in the calling procedure.")
                    }
                    guard let callee = procedures.first(where: { $0.procedure.source.name == target }),
                          callee.procedure.slots.count == arguments.count else {
                        throw unsupported("the call of procedure '\(target)' does not pass one argument for each parameter",
                            "Pass one argument for each parameter of '\(target)'.")
                    }
                    var inner = slots
                    for (slot, argument) in zip(callee.procedure.slots, arguments) {
                        guard let passed = value(argument, in: slots) else {
                            throw unsupported("the call of procedure '\(target)' passes an argument that is neither a "
                                + "literal, the process identifier nor a parameter",
                                "Pass each procedure a literal, the process identifier or a parameter.")
                        }
                        inner[slot.root] = passed
                    }
                    let frame = GeneratedSurface.ProcedureFrame(procedure: target, returnAction: returns, slots: slots)
                    work.append((target, callee.steps, [frame] + frames, inner))
                }
            }
        }
        guard called.count == procedures.count else {
            throw unsupported("a procedure is never called from the process function",
                "Call every procedure from the process function or another procedure it calls, or delete it.")
        }
        return .init(initialSlots: initial, contexts: contexts)
    }

    /// The calls one step makes, each once. A step whose paths reach one call in more than one branch repeats it.
    private static func procedureCallStatements(in statements: [AlgorithmStatementModel]) -> [(target: String, arguments: [StateExpr])] {
        var seen: Set<String> = []
        var result: [(target: String, arguments: [StateExpr])] = []
        func walk(_ statements: [AlgorithmStatementModel]) {
            for statement in statements {
                switch statement {
                case .call(let target, let arguments):
                    if seen.insert(target).inserted { result.append((target, arguments)) }
                case .letBinding(_, _, let body), .with(_, _, let body), .choose(_, _, let body): walk(body)
                case .ifElse(_, let yes, let no), .either(let yes, let no):
                    walk(yes)
                    walk(no)
                default: break
                }
            }
        }
        walk(statements)
        return result
    }

    /// Whether `node` names `.finished`, the position after the process function returns. A process with one step that
    /// always loops becomes one looping step only when nothing reads `.finished`.
    private static func readsFinishedPosition(_ node: Syntax) -> Bool {
        var previous: TokenSyntax?
        for token in node.tokens(viewMode: .sourceAccurate) {
            if token.text == "finished", previous?.tokenKind == .period { return true }
            previous = token
        }
        return false
    }

    func recordProcessTurn(_ action: StructModelSyntax.ActionMethod, procedure: String?) {
        let name = procedure.map { "procedure.\($0).\(action.formalName)" } ?? action.formalName
        authoredActionNames[name] = procedure == nil ? action.swiftName : name
        declarationLocations.actions[name, default: []].append(action.function.positionAfterSkippingLeadingTrivia.utf8Offset)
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
        let kind = action.resultKind
        func result(_ syntax: ExprSyntax, _ local: TypedFacadeScope) -> [AlgorithmStatementModel]? {
            let payload: ExprSyntax
            if kind.mayPend {
                guard let progress = Gate.ProgressReturn(syntax) else { return nil }
                switch progress {
                case .pending: return paths.pending
                case .completed(let value):
                    if kind == .progressUnit { return value == nil ? paths.completed : nil }
                    guard let value else { return nil }
                    payload = value
                }
            } else {
                payload = syntax
            }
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

        // A step of a model with effects assigns its whole list of requests once, also when it makes none.
        func requesting(_ statements: [AlgorithmStatementModel]) -> [AlgorithmStatementModel] {
            effectBinding == nil ? statements : ProcessStepRequests.assignedOnce(statements)
        }
        if kind != .unit, let value = Self.singleExpression(in: action.body), let direct = result(value, scope) {
            return requesting(direct)
        }
        guard let statements = parseAlgorithmStatements(action.body, scope: scope,
            helpers: helpers, processReturn: kind == .unit ? nil : result) else {
            throw algorithmSourceDiagnostic ?? SourceParseDiagnostic(
                message: algorithmParseFailure ?? "Unsupported process step.", source: action.function)
        }
        if kind == .unit { return requesting(statements + paths.completed) }
        guard Self.finishesTurn(statements) else {
            throw SourceParseDiagnostic(message: "End every branch with a step result. No statements may follow a return.",
                source: action.function)
        }
        return requesting(statements)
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
        if let value = decodeTypedFacadeValue(syntax, scope: scope, expectedType: .bool), Self.producesBoolean(value) {
            return [.ifElse(value, paths.completed, paths.onFalse)]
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
        case .goto, .stop, .return, .call: return true
        case .letBinding(_, _, let body), .with(_, _, let body): return finishesTurn(body)
        case .ifElse(_, let yes, let no): return finishesTurn(yes) && finishesTurn(no)
        default: return false
        }
    }
}
