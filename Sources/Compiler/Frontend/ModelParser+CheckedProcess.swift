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
        helpers: StructActionHelpers, captures: StructHelperCaptures?, into components: inout TLASpec
    ) throws -> [(owner: String?, step: AlgorithmStepModel)] {
        let turns = Dictionary(uniqueKeysWithValues: model.actions.filter(\.isProcessTurn).map { ($0.function.name.text, $0) })
        func turn(_ index: Int) throws -> StructModelSyntax.ActionMethod {
            let checked = plan.turns[index]
            guard let found = turns[checked.method.swift] else {
                throw SourceParseDiagnostic(message: "Missing the checked step '\(checked.method.swift)'.", source: model.model)
            }
            return found
        }
        let locals = plan.locals
        var associatedResults: Set<Int> = []
        for local in locals {
            var initial: StateExpr
            var type: CompiledValueType
            let linkedProducer = plan.turns.first { $0.call?.result == local.field }
            let alias = linkedProducer.flatMap { producer in
                model.process?.linkedCalls[producer.name].map {
                    (producer.conditional ? $0.presentTypeSyntax : $0.returnTypeSyntax).trimmedDescription
                }
            }
            if let lower = local.start {
                initial = .value(.int(lower))
                type = .int
            } else if let element = CompiledValueType.checkedStorage(local.type) {
                initial = .tupleLiteral([])
                type = .array(element)
                if let alias, element == .parameter(alias) { associatedResults.insert(local.field.index) }
            } else if let alias {
                // The Swift type is owned by the service, and an external
                // nominal declaration need not be visible to this macro.
                associatedResults.insert(local.field.index)
                initial = .tupleLiteral([])
                type = .array(.parameter(alias))
            } else {
                // A nominal payload still needs its Swift declaration for the old layout.
                guard let producer = plan.turns.firstIndex(where: {
                    $0.result == local.field || $0.captures.contains { $0.field == local.field }
                }), let payload = try turn(producer).payloadType else {
                    throw SourceParseDiagnostic(message: "Missing the step that returns '\(local.name)'.", source: model.model)
                }
                var leaf = payload
                for index in plan.turns[producer].captures.first(where: { $0.field == local.field })?.path ?? [] {
                    let arguments = leaf.as(IdentifierTypeSyntax.self)?.genericArgumentClause?.arguments
                        ?? leaf.as(MemberTypeSyntax.self)?.genericArgumentClause?.arguments
                    guard let arguments, (0..<arguments.count).contains(index), case .type(let component) = Array(arguments)[index].argument else {
                        throw SourceParseDiagnostic(message: "Missing the checked capture type of '\(local.name)'.", source: model.model)
                    }
                    leaf = component
                }
                let wrapped = local.storedAsArray ? leaf : (leaf.as(OptionalTypeSyntax.self)?.wrappedType ?? leaf)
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
        if let waitingName = plan.waitingStorageName {
            var initial = StateExpr.value(.bool(false))
            var type = CompiledValueType.bool
            if let population {
                initial = .functionLiteral(population.domain, "__process_member", initial)
                type = .dictionary(population.element, type)
            }
            components.variables.append(.init(name: waitingName,
                initialization: .expression(initial), generatedSwiftType: type.swiftType, resolvedValueType: type, origin: .compiler))
        }
        return try plan.turns.enumerated().map { index, call in
            let action = try turn(index)
            let owner = call.frame?.procedure
            declarationLocations.actions[call.action, default: []].append(action.function.positionAfterSkippingLeadingTrivia.utf8Offset)
            let label = AlgorithmLabelModel(name: call.sourceLabel)
            if let identity = model.turnIdentity {
                let reference = AuthoredTurn(index: index, method: call.name, identity: identity)
                return (owner, .init(label: label, turn: reference, entry: plan.entry == index, omitsPosition: plan.canOmitPosition))
            }
            let bindings = CheckedCall(process: process, plan: plan, source: action.function, index: index)
            let completed: [AlgorithmStatementModel]
            if let invocation = call.call {
                completed = [.set(target: try bindings.target(invocation.waiting), value: .value(.bool(true))), .goto(label)]
            } else {
                completed = try bindings.move(call.completed)
            }
            let other = call.call == nil ? try call.otherwise.map(bindings.move) ?? completed : completed
            let paths = try TurnPaths(pending: [.goto(label)], completed: completed,
                onFalse: other, onNil: call.call == nil ? call.absent.map(bindings.move) : nil, conditional: call.conditional)
            let readsAssociatedResult = call.bindings.contains { statement in
                guard case .local(_, let value, _) = statement, value.readFields.count == 1,
                      let field = value.readFields.first else { return false }
                return associatedResults.contains(field)
            }
            var scope = sourceScope
            if !readsAssociatedResult {
                guard let arguments = try call.arguments(reading: bindings.expression) else { throw bindings.unsupported }
                for (input, value) in arguments {
                    let type: CompiledValueType
                    if let resolved = CompiledValueType.checkedStorage(input.type) {
                        type = resolved
                    } else {
                        // A nominal parameter still needs its Swift spelling in the old layout.
                        guard let parameter = action.function.signature.parameterClause.parameters.first(where: {
                            ($0.secondName ?? $0.firstName).text == input.name
                        }) else { throw bindings.unsupported }
                        type = try sourceTypeResolver.resolve(parameter.type)
                    }
                    scope = scope.extending(binding: input.name, to: value, shape: type)
                }
            }
            let save: ((StateExpr?) -> [AlgorithmStatementModel])?
            if !call.captures.isEmpty {
                let stores = try call.captures.map { capture in (try bindings.target(capture.field), capture.path) }
                save = { result in
                    guard let result else { return completed }
                    return stores.map { target, path in
                        let value = path.reduce(result) { .tupleAccess($0, $1 + 1) }
                        return .set(target: target, value: .tupleLiteral([value]))
                    } + completed
                }
            } else if call.call != nil {
                save = nil
            } else if let field = call.result, plan.forwarded[field] != nil {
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
            // The declaration macro cannot inspect another model's return
            // type. Its region is ordinary typed Swift using the service's
            // result alias. The old algorithm layout needs only its direct
            // checked control transfer; Gate checks the full body at module scope.
            var body = readsAssociatedResult ? completed
                : try processBody(action, scope: scope, helpers: helpers, paths: paths, save: save)
            if let invocation = call.call {
                let waiting = try bindings.target(invocation.waiting).expression
                body.insert(.when(.equal(waiting, .value(.bool(false)))), at: 0)
            }
            if let conflict = captures?.reorderedAssertionRead(in: body) {
                throw SourceParseDiagnostic(message: "Helper '\(conflict.helper)' reads '\(conflict.field)' after a write.",
                    source: action.function)
            }
            // The authored test is already in the body. The loop marker
            // sets the physical return address for a call back to this turn.
            return (owner, .init(label: label, statements: body, loopCondition: call.callReturnsHere ? .value(.bool(true)) : nil,
                origin: .checkedSwiftTurn))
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

    func target(_ field: FieldID) throws -> AlgorithmLValueModel {
        let name = field == plan.waiting ? plan.waitingStorageName
            : plan.forwarded[field] ?? plan.locals.first(where: { $0.field == field })?.storageName
        guard let name else {
            throw unsupported
        }
        let root = AlgorithmLValueModel.root(name)
        return process.family == nil ? root : .function(base: root, key: .currentProcess)
    }

    var unsupported: SourceParseDiagnostic {
        .init(message: "This process call cannot be represented in the native machine.", source: source)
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
            return .call(target: callee.procedure, arguments: try callee.arguments.map { try expression($0) })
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
            case .arraySubscript: return .tupleDynamicAccess(parts[0], .add(parts[1], .value(.int(1))))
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
