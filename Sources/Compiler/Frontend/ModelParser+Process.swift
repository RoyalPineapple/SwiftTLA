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
        let steps: [AlgorithmStepModel], declarations: [AlgorithmComponentModel]
        let startsFinished: Bool
        if let checked = model.checkedProcess, let plan = checked.plan {
            steps = try checkedTurns(model, process: checked, plan: plan, population: population,
                helpers: helpers, captures: captures, into: &components)
            // A run-to-completion loop can execute in place when only the position is hidden.
            if plan.storedLocals.isEmpty { try recordDestinations(process: steps, procedures: [], at: process.function.name) }
            declarations = []
            startsFinished = plan.entry == nil
        } else {
            startsFinished = false
            (steps, declarations) = try procedureTurns(process, model: model, population: population,
                helpers: helpers, captures: captures)
        }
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

    private func procedureTurns(
        _ process: StructModelSyntax.ProcessMethod, model: StructModelSyntax,
        population: (domain: StateExpr, element: CompiledValueType)?,
        helpers: StructActionHelpers, captures: StructHelperCaptures
    ) throws -> ([AlgorithmStepModel], [AlgorithmComponentModel]) {
        let procedures = try authoredProcessProcedures(model)
        let calls = Dictionary(uniqueKeysWithValues: procedures.map { procedure in
            let labels = procedure.source.parameters.map { parameter -> String? in
                parameter.syntax.firstName.text == "_" ? nil : parameter.syntax.firstName.sourceIdentifierName
            }
            return (procedure.source.swiftName,
                ProcessFlow.Callee(name: procedure.source.name, parameterLabels: labels, parameterTypes: procedure.types))
        })
        // Each procedure is awaited at one place, so the step a process stands at also says which calls it is inside.
        let bodies = ([process.function] + procedures.map(\.source.function)).compactMap(\.body).map { Gate.AwaitedCalls(in: $0) }
        for procedure in procedures {
            let count = bodies.reduce(0) { $0 + $1.counts[procedure.source.swiftName, default: 0] }
            guard count <= 1 else {
                throw SourceParseDiagnostic(message: "Await each procedure at one place.", source: procedure.source.function.name)
            }
        }
        let steps = try lowerProcessTurns(process, actions: model.actions.filter(\.isProcessTurn),
            processType: population?.element, procedures: calls, helpers: helpers, captures: captures)
        let procedureSteps = try procedures.map { procedure -> [AlgorithmStepModel] in
            let source = procedure.source
            let flow = StructModelSyntax.ProcessMethod(function: source.function, name: source.name, parameter: nil,
                names: Set(source.turns.map(\.swiftName)))
            return try lowerProcessTurns(flow, actions: source.turns, processType: nil, procedures: calls,
                parameters: procedure.parameters, owner: source.name, helpers: helpers, captures: captures)
        }
        if population != nil {
            for step in procedureSteps.joined() {
                if let field = conflictingProcessResult(in: step.statements) {
                    throw SourceParseDiagnostic(message: "A procedure in another process could change the saved result in '\(field)'.",
                        source: process.function)
                }
            }
        }
        let declarations = zip(procedures, procedureSteps).map { procedure, steps -> AlgorithmComponentModel in
            .procedure(.init(name: procedure.source.name, parameters: procedure.slots, components: steps.map(AlgorithmComponentModel.step)))
        }
        if !procedures.isEmpty {
            processProcedureCalls = try procedureCalls(process: steps,
                procedures: zip(procedures, procedureSteps).map { (procedure: $0, steps: $1) }, at: process.function.name)
        }
        try recordDestinations(process: steps, procedures: zip(procedures, procedureSteps).map {
            (name: $0.source.name, steps: $1)
        }, at: process.function.name)
        return (steps, declarations)
    }

    /// Resolve the continuations already used by the formal turns to action identities, including procedure entry
    /// and return. The generated Swift machine consumes these same destinations when the authored method returns.
    private func recordDestinations(
        process: [AlgorithmStepModel], procedures: [(name: String, steps: [AlgorithmStepModel])], at location: TokenSyntax
    ) throws {
        let blocks: [(name: String?, steps: [AlgorithmStepModel])] = [(nil, process)]
            + procedures.map { (Optional($0.name), $0.steps) }
        func name(_ label: String, owner: String?) -> String {
            owner.map { "procedure.\($0).\(label)" } ?? label
        }
        func destination(_ statements: [AlgorithmStatementModel], owner: String?, from action: String) throws -> String? {
            guard statements.count == 1, let statement = statements.first else {
                throw SourceParseDiagnostic(message: "A process result must lead to one continuation.", source: location)
            }
            switch statement {
            case .goto(let label): return name(label.name, owner: owner)
            case .stop: return nil
            case .return:
                guard let frame = processProcedureCalls?.contexts[action]?.frames.first else {
                    throw SourceParseDiagnostic(message: "A procedure return needs a calling frame.", source: location)
                }
                return frame.returnAction
            case .call(let target, _):
                guard let first = procedures.first(where: { $0.name == target })?.steps.first else {
                    throw SourceParseDiagnostic(message: "A procedure call needs an entry step.", source: location)
                }
                return name(first.label.name, owner: target)
            default:
                throw SourceParseDiagnostic(message: "A process result must lead to a step, call or return.", source: location)
            }
        }
        for (owner, steps) in blocks {
            for step in steps {
                let action = name(step.label.name, owner: owner)
                guard let paths = processContinuations[action] else {
                    throw SourceParseDiagnostic(message: "Missing process continuation for '\(action)'.", source: location)
                }
                processDestinations[action] = try .init(
                    completed: destination(paths.completed, owner: owner, from: action),
                    onTrue: destination(paths.onTrue, owner: owner, from: action),
                    onFalse: destination(paths.onFalse, owner: owner, from: action),
                    onNil: paths.onNil.flatMap { try destination($0, owner: owner, from: action) })
            }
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
                    let arguments = procedureStepArguments[action(step)]?.map { value($0, in: slots) }
                    guard let arguments, arguments.allSatisfy({ $0 != nil }) else {
                        throw unsupported("step '\(action(step))' passes an argument that is neither a literal, the process "
                            + "identifier nor a parameter", "Pass each procedure a literal, the process identifier or a parameter.")
                    }
                    contexts[action(step)] = .init(frames: frames, slots: slots, arguments: arguments.compactMap { $0 })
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

    private func lowerProcessTurns(
        _ process: StructModelSyntax.ProcessMethod, actions: [StructModelSyntax.ActionMethod], processType: CompiledValueType?,
        procedures: [String: ProcessFlow.Callee], parameters: [String: ProcessFlow.Value] = [:], owner: String? = nil,
        helpers: StructActionHelpers, captures: StructHelperCaptures
    ) throws -> [AlgorithmStepModel] {
        guard let body = process.function.body else { return [] }
        let immediateBooleanResults = ProcessFlow.immediateBooleanResultSteps(in: body.statements)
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
                parameterTypes: types, kind: action.resultKind, forwarded: forwarded) { [self] call, arguments, paths in
                // The generated machine calls the author's method with the value an earlier turn returned. That value
                // waits in the field the lowering reads here; record it so the machine reads the same field.
                let handed = arguments.map { argument in
                    ProcessResultStorage(expression: argument).map { GeneratedSurface.HandedValue(field: $0.root, indexed: $0.indexed) }
                }
                if owner == nil, handed.contains(where: { $0 != nil }) { processHandedValues[action.swiftName] = handed }
                // Swift passes a value to the next turn. A completing consumer may overwrite the field
                // carrying it, so bind the argument before the first write, even if it is read again later.
                var scope = sourceScope
                var incoming: [(String, StateExpr)] = []
                for (index, argument) in arguments.enumerated() {
                    let value: StateExpr
                    if owner == nil, handed[index] != nil, !action.resultKind.mayPend {
                        let name = structuralBinderName(.statement, of: call, ordinal: index)
                        incoming.append((name, argument))
                        value = .variable(name)
                    } else {
                        value = argument
                    }
                    scope = scope.extending(binding: inputs[index].name, to: value, shape: types[index])
                }
                if let owner { procedureStepArguments["procedure.\(owner).\(action.formalName)"] = arguments }
                let formal = owner.map { "procedure.\($0).\(action.formalName)" } ?? action.formalName
                processContinuations[formal] = paths
                let statements = try processBody(action, scope: scope, helpers: helpers, forwarded: forwarded, paths: paths)
                if let conflict = captures.reorderedRead(in: statements) {
                    throw SourceParseDiagnostic(message: "Helper '\(conflict.helper)' reads '\(conflict.field)' after a write.",
                        source: action.function)
                }
                return incoming.reversed().reduce(statements) { body, input in
                    [.letBinding(variable: .local(input.0), value: input.1, body)]
                }
            }
            recordProcessTurn(action, procedure: owner)
        }
        let steps = try ProcessFlow.lower(body.statements, processParameter: process.parameter?.name, steps: turns,
            procedures: procedures, procedureParameters: parameters, returnsFromProcedure: owner != nil)
        try validateProcessResults(steps, forwarded: turns.values.compactMap(\.forwarded), process: process)
        return steps
    }

    func recordProcessTurn(_ action: StructModelSyntax.ActionMethod, procedure: String?) {
        let name = procedure.map { "procedure.\($0).\(action.formalName)" } ?? action.formalName
        authoredActionNames[name] = procedure == nil ? action.swiftName : name
        declarationLocations.actions[name, default: []].append(action.function.positionAfterSkippingLeadingTrivia.utf8Offset)
    }

    func processBody(
        _ action: StructModelSyntax.ActionMethod, scope: TypedFacadeScope, helpers: StructActionHelpers,
        forwarded: ProcessFlow.Value?, paths: ProcessFlow.Continuations,
        save: ((StateExpr?) -> [AlgorithmStatementModel])? = nil
    ) throws -> [AlgorithmStatementModel] {
        algorithmParseFailure = nil
        algorithmSourceDiagnostic = nil
        let kind = action.resultKind
        func result(_ syntax: ExprSyntax, _ local: TypedFacadeScope) -> [AlgorithmStatementModel]? {
            func pass(_ value: StateExpr, to destination: [AlgorithmStatementModel]) -> [AlgorithmStatementModel] {
                // A failed read belongs to the producing turn, even if the consumer never runs.
                [.letBinding(variable: .local(structuralBinderName(.expression, of: syntax)), value: value, destination)]
            }
            if let save {
                let payload: ExprSyntax
                if kind.mayPend {
                    if syntax.as(MemberAccessExprSyntax.self)?.declName.baseName.text == "pending" { return paths.pending }
                    guard let call = syntax.as(FunctionCallExprSyntax.self),
                          call.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName.text == "completed",
                          let argument = call.arguments.first else { return nil }
                    payload = argument.expression
                } else {
                    payload = syntax
                }
                if payload.is(NilLiteralExprSyntax.self) || payload.as(MemberAccessExprSyntax.self)?.declName.baseName.text == "none" {
                    return save(nil)
                }
                let expression: ExprSyntax
                if let call = payload.as(FunctionCallExprSyntax.self),
                   call.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName.text == "some",
                   let argument = call.arguments.first {
                    expression = argument.expression
                } else {
                    expression = payload
                }
                guard let value = decodeTypedFacadeValue(expression, scope: local) else { return nil }
                return save(value)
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
                if let onNil = paths.onNil, let argument = call.arguments.first {
                    return immediateBooleanReturn(argument.expression, scope: local, paths: paths, onNil: onNil)
                }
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
        case .goto, .stop, .return, .call: return true
        case .letBinding(_, _, let body), .with(_, _, let body): return finishesTurn(body)
        case .ifElse(_, let yes, let no): return finishesTurn(yes) && finishesTurn(no)
        default: return false
        }
    }
}
