import SwiftSyntax
import SwiftTLA
import SwiftTLACheckedModel
import SwiftTLACompilerSupport

extension ParserSession {
    /// Keep a step result even if the field it came from changes before its next use.
    /// The machine stores the optional as an empty or one-element sequence in its snapshot.
    func checkedTurns(
        _ model: StructModelSyntax, process: SwiftTLACheckedModel.Model.Process, plan: SwiftTLACheckedModel.Model.Process.Plan,
        population: (domain: StateExpr, element: CompiledValueType)?,
        helpers: StructActionHelpers, captures: StructHelperCaptures, into components: inout TLASpec
    ) throws -> [(owner: String?, step: AlgorithmStepModel)] {
        let turns = model.processTurns
        let frames = model.storesProcedureFrames ? plan.turns.map(\.frame) : []
        let names = Dictionary(uniqueKeysWithValues: model.procedures.map { ($0.function.name.text, $0.name) })
        func turn(_ index: Int) throws -> StructModelSyntax.ActionMethod {
            let name = process.positions.cases[index].name
            guard let found = turns.first(where: { $0.turn.function.name.text == name }) else {
                throw SourceParseDiagnostic(message: "Missing the checked step '\(name)'.", source: model.model)
            }
            return found.turn
        }
        let locals = plan.storedLocals
        for local in locals {
            var initial: StateExpr
            var type: CompiledValueType
            if let lower = local.start {
                initial = .value(.int(lower))
                type = .int
            } else {
                guard let producer = plan.turns.firstIndex(where: { $0.result == local.field }),
                      let payload = try turn(producer).payloadType else {
                    throw SourceParseDiagnostic(message: "Missing the step that returns '\(local.name)'.", source: model.model)
                }
                let wrapped = payload.as(OptionalTypeSyntax.self)?.wrappedType ?? payload
                initial = .tupleLiteral([])
                type = .array(try sourceTypeResolver.resolve(wrapped))
            }
            if let population {
                initial = .functionLiteral(population.domain, "__process_member", initial)
                type = .dictionary(population.element, type)
            }
            components.variables.append(.init(name: local.storageName, initialization: .expression(initial),
                generatedSwiftType: type.swiftType, resolvedValueType: type, origin: .compiler))
        }
        return try plan.turns.enumerated().map { index, call in
            let action = try turn(index)
            let owner = frames.isEmpty ? nil : frames[index].flatMap { names[$0.procedure] }
            recordProcessTurn(action, procedure: owner)
            let label = AlgorithmLabelModel(name: action.formalName)
            let bindings = CheckedCall(process: process, locals: locals, source: action.function, index: index,
                frames: frames, names: names)
            let decision = plan.immediateDecision(call)
            let completed = try bindings.move(decision?.yes ?? call.completed)
            let other = try (decision?.no ?? call.otherwise).map(bindings.move) ?? completed
            let paths = try TurnPaths(pending: [.goto(label)], completed: completed,
                onFalse: other, onNil: decision.map { try bindings.move($0.absent) })
            let inputs = try StructModelSyntax.parameters(of: action.function)
            var scope = sourceScope
            let arguments = try bindings.arguments(call.bindings).suffix(inputs.count)
            for (input, value) in zip(inputs, arguments) {
                scope = scope.extending(binding: input.name, to: value, shape: try sourceTypeResolver.resolve(input.type))
            }
            let save: ((StateExpr?) -> [AlgorithmStatementModel])?
            if let field = call.result, plan.forwarded[field] != nil {
                save = { value in value == nil ? other : completed }
            } else if let field = call.result, decision == nil {
                let storage = try bindings.target(field)
                save = { value in
                    let stored = AlgorithmStatementModel.set(target: storage, value: .tupleLiteral(value.map { [$0] } ?? []))
                    return [stored] + (value == nil ? other : completed)
                }
            } else {
                save = nil
            }
            let body = try processBody(action, scope: scope, helpers: helpers, paths: paths, save: save)
            if let conflict = captures.reorderedRead(in: body) {
                throw SourceParseDiagnostic(message: "Helper '\(conflict.helper)' reads '\(conflict.field)' after a write.",
                    source: action.function)
            }
            return (owner, .init(label: label, statements: body))
        }
    }
}

/// Adapt only the gate's bindings and control statements to the existing formal
/// algorithm representation. The author's step stays a call in the native machine.
private struct CheckedCall {
    let process: SwiftTLACheckedModel.Model.Process
    let locals: [SwiftTLACheckedModel.Model.Process.Plan.Local]
    let source: FunctionDeclSyntax
    let index: Int
    let frames: [SwiftTLACheckedModel.Model.Process.Plan.Frame?]
    let names: [String: String]

    func target(_ field: FieldID) throws -> AlgorithmLValueModel {
        guard let name = process.plan?.forwarded[field] ?? locals.first(where: { $0.field == field })?.storageName else {
            throw unsupported
        }
        let root = AlgorithmLValueModel.root(name)
        return process.family == nil ? root : .function(base: root, key: .currentProcess)
    }

    var unsupported: SourceParseDiagnostic {
        .init(message: "This process call cannot be represented in the native machine.", source: source)
    }

    func arguments(_ bindings: [Stmt]) throws -> [StateExpr] {
        var bound: [LocalID: StateExpr] = [:]
        return try bindings.map { binding in
            guard case .local(let id, let value, _) = binding else { throw unsupported }
            let argument = try expression(value, in: bound)
            bound[id] = argument
            return argument
        }
    }

    func move(_ statements: [Stmt]) throws -> [AlgorithmStatementModel] {
        try statements.map { statement in
            switch statement {
            case .assign(let field, var value, _):
                if case .apply(.dictSetting, let operands) = value.kind { value = operands[2] }
                if field != process.position {
                    return .set(target: try target(field), value: try expression(value))
                }
                guard case .enumCase(let index, _) = value.kind else { throw unsupported }
                return try destination(index)
            case .branch(let test, let yes, let no, _):
                return try .ifElse(expression(test), move(yes), move(no))
            default: throw unsupported
            }
        }
    }

    /// The gate has already followed the call. Reconstruct only the physical
    /// call and return instructions that expose its frame in a native snapshot.
    private func destination(_ target: Int) throws -> AlgorithmStatementModel {
        let end = process.steps.count
        if !frames.isEmpty {
            let from = frames[index]
            if let from, target == (from.resume ?? end) { return .return }
            if target < end, let to = frames[target], to.procedure != from?.procedure {
                let resume = frames.indices.first { $0 > index && frames[$0]?.procedure == from?.procedure }
                guard resume == to.resume else {
                    throw SourceParseDiagnostic(message: "A procedure call must return to the next awaited step in source order.",
                        source: source)
                }
                guard from == nil || resume != nil else {
                    throw SourceParseDiagnostic(message: "A procedure needs a step after its call to '\(to.procedure)' to return to.",
                        source: source)
                }
                guard let name = names[to.procedure] else { throw unsupported }
                return .call(target: name, arguments: try to.arguments.map { try expression($0) })
            }
        }
        if target == end { return .stop }
        guard let plan = process.plan else { throw unsupported }
        return .goto(.init(name: plan.turns[target].sourceLabel))
    }

    func expression(_ value: SwiftTLACheckedModel.Expr, in bound: [LocalID: StateExpr] = [:]) throws -> StateExpr {
        switch value.kind {
        case .int(let number): return .value(.int(number))
        case .bool(let flag): return .value(.bool(flag))
        case .string(let text): return .value(.string(text))
        case .parameter: return .currentProcess
        case .local(let id):
            guard let argument = bound[id] else { throw unsupported }
            return argument
        case .field(let field): return try target(field).expression
        case .apply(let operation, let operands):
            let parts = try operands.map { try expression($0, in: bound) }
            switch operation {
            case .dictValue:
                // A field target is already indexed by the process. A lookup
                // inside its returned value still has the author's own key.
                if case .field = operands[0].kind, process.family != nil { return parts[0] }
                return .functionApply(parts[0], parts[1])
            case .optionalUnwrap: return .tupleHead(parts[0])
            case .intLess: return .lessThan(parts[0], parts[1])
            case .intAdd: return .add(parts[0], parts[1])
            case .intSubtract: return .subtract(parts[0], parts[1])
            case .intMultiply: return .multiply(parts[0], parts[1])
            case .equal: return .equal(parts[0], parts[1])
            default: throw unsupported
            }
        default: throw unsupported
        }
    }
}
