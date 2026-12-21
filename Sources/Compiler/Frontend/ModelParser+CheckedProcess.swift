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
        let turns = model.actions.filter(\.isProcessTurn) + model.procedures.flatMap(\.turns)
        let names = Dictionary(uniqueKeysWithValues: model.procedures.map { ($0.function.name.text, $0.name) })
        func turn(_ index: Int) throws -> StructModelSyntax.ActionMethod {
            let name = plan.turns[index].method.swift
            guard let found = turns.first(where: { $0.function.name.text == name }) else {
                throw SourceParseDiagnostic(message: "Missing the checked step '\(name)'.", source: model.model)
            }
            return found
        }
        let locals = plan.locals
        for local in locals {
            var initial: StateExpr
            var type: CompiledValueType
            if let lower = local.start {
                initial = .value(.int(lower))
                type = .int
            } else if let element = CompiledValueType.checkedStorage(local.type) {
                initial = .tupleLiteral([])
                type = .array(element)
            } else {
                // A nominal payload still needs its Swift declaration for the old layout.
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
            let owner = call.frame.flatMap { names[$0.procedure] }
            declarationLocations.actions[call.action, default: []].append(action.function.positionAfterSkippingLeadingTrivia.utf8Offset)
            let label = AlgorithmLabelModel(name: call.sourceLabel)
            let bindings = CheckedCall(process: process, plan: plan, source: action.function, index: index, names: names)
            let completed = try bindings.move(call.completed)
            let other = try call.otherwise.map(bindings.move) ?? completed
            let paths = try TurnPaths(pending: [.goto(label)], completed: completed,
                onFalse: other, onNil: call.absent.map(bindings.move))
            let inputs = action.function.signature.parameterClause.parameters
            var scope = sourceScope
            let arguments = try bindings.arguments(call.bindings).suffix(inputs.count)
            guard arguments.count == inputs.count else { throw bindings.unsupported }
            for (input, argument) in zip(inputs, arguments) {
                let name = (input.secondName ?? input.firstName).text
                let type = try CompiledValueType.checkedStorage(argument.type) ?? sourceTypeResolver.resolve(input.type)
                scope = scope.extending(binding: name, to: argument.value, shape: type)
            }
            let save: ((StateExpr?) -> [AlgorithmStatementModel])?
            if let field = call.result, plan.forwarded[field] != nil {
                save = { value in value == nil ? other : completed }
            } else if let field = call.result {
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
    let plan: SwiftTLACheckedModel.Model.Process.Plan
    let source: FunctionDeclSyntax
    let index: Int
    let names: [String: String]

    func target(_ field: FieldID) throws -> AlgorithmLValueModel {
        guard let name = plan.forwarded[field] ?? plan.locals.first(where: { $0.field == field })?.storageName else {
            throw unsupported
        }
        let root = AlgorithmLValueModel.root(name)
        return process.family == nil ? root : .function(base: root, key: .currentProcess)
    }

    var unsupported: SourceParseDiagnostic {
        .init(message: "This process call cannot be represented in the native machine.", source: source)
    }

    func arguments(_ bindings: [Stmt]) throws -> [(value: StateExpr, type: ModelType)] {
        var bound: [LocalID: StateExpr] = [:]
        return try bindings.map { binding in
            guard case .local(let id, let value, _) = binding else { throw unsupported }
            let argument = try expression(value, in: bound)
            bound[id] = argument
            return (argument, value.type)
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
        let end = plan.turns.count
        let caller = plan.turns[index].frame
        if let caller, target == (caller.resume ?? end) { return .return }
        if target == end { return .stop }
        if let callee = plan.turns[target].frame, callee.procedure != caller?.procedure {
            guard let name = names[callee.procedure] else { throw unsupported }
            return .call(target: name, arguments: try callee.arguments.map { try expression($0) })
        }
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
