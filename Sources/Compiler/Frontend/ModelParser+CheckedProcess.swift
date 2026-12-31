import SwiftSyntax
import SwiftTLA
import SwiftTLACheckedModel
import SwiftTLACompilerSupport

extension ParserSession {
    /// Keep a step result even if the field it came from changes before its next use.
    /// The machine stores the optional as an empty or one-element sequence in its snapshot.
    func checkedTurns(
        _ model: StructModelSyntax, process: StructModelSyntax.ProcessMethod,
        population: (domain: StateExpr, element: CompiledValueType)?,
        into components: inout TLASpec
    ) throws -> [(owner: String?, step: AlgorithmStepModel)] {
        let plan = process.plan
        let turns = Dictionary(uniqueKeysWithValues: model.actions.filter(\.isProcessTurn).map { ($0.function.name.text, $0) })
        func turn(_ index: Int) throws -> StructModelSyntax.ActionMethod {
            let checked = plan.turns[index]
            guard let found = turns[checked.method.swift] else {
                throw SourceParseDiagnostic(message: "Missing the checked step '\(checked.method.swift)'.", source: model.model)
            }
            return found
        }
        let locals = plan.locals
        for local in locals {
            var initial: StateExpr
            var type: CompiledValueType
            let linkedProducer = plan.turns.first { $0.call?.result == local.field }
            let alias = linkedProducer.flatMap { producer in
                process.linkedCalls[producer.name].map {
                    (producer.conditional ? $0.presentTypeSyntax : $0.returnTypeSyntax).trimmedDescription
                }
            }
            if let lower = local.start {
                initial = .value(.int(lower))
                type = .int
            } else if let element = CompiledValueType.checkedStorage(local.type) {
                initial = .tupleLiteral([])
                type = .array(element)
            } else if let alias {
                // The Swift type is owned by the service, and an external
                // nominal declaration need not be visible to this macro.
                initial = .tupleLiteral([])
                type = .array(.parameter(alias))
            } else {
                // A nominal payload still needs its Swift declaration for the old layout.
                guard let producer = plan.turns.firstIndex(where: {
                    $0.result == local.field || $0.caught == local.field || $0.captures.contains { $0.field == local.field }
                }), let payload = try turn(producer).payloadType else {
                    throw SourceParseDiagnostic(message: "Missing the step that returns '\(local.name)'.", source: model.model)
                }
                var leaf = payload
                // A request in a `do` gives (replied, reply, error): the reply is the second value, the error the last.
                let parts = payload.as(TupleTypeSyntax.self)?.elements.map(\.type)
                    ?? payload.as(IdentifierTypeSyntax.self)?.genericArgumentClause?.arguments.compactMap { argument -> TypeSyntax? in
                        if case .type(let type) = argument.argument { return type }
                        return nil
                    }
                if plan.turns[producer].caught != nil, let parts,
                   let part = plan.turns[producer].caught == local.field ? parts.last : parts.dropFirst().first {
                    leaf = part
                }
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
        guard let identity = model.turnIdentity else {
            throw SourceParseDiagnostic(message: "Missing the checked process identity.", source: model.model)
        }
        return try plan.turns.enumerated().map { index, call in
            let action = try turn(index)
            let owner = call.frame?.procedure
            declarationLocations.actions[call.action, default: []].append(action.function.positionAfterSkippingLeadingTrivia.utf8Offset)
            let label = AlgorithmLabelModel(name: call.sourceLabel)
            let reference = AuthoredTurn(position: .process(process.ordinal, turn: index), method: call.name, identity: identity)
            // Several processes each keep where they stand, as the gate's position fields do.
            return (owner, .init(label: label, turn: reference, entry: plan.entry == index, omitsPosition: plan.canOmitPosition))
        }
    }

    /// Each assertion a turn reaches is a safety property of the state the turn starts in. The machine
    /// answers it with the author's own step, so the property carries no expression.
    func registerTurnAssertions(_ model: StructModelSyntax, into components: inout TLASpec) {
        guard let identity = model.turnIdentity else { return }
        // The assertions are numbered across the processes in reading order.
        let assertions = model.processes.flatMap { process in process.plan.turnAssertions.map { (process.plan, $0) } }
        for (ordinal, (plan, assertion)) in assertions.enumerated() {
            let name = CompilerAssertionName.algorithm(ordinal: ordinal)
            components.invariants.append(.init(name: name,
                body: .getter(swift: plan.turns[assertion.turn].name, formal: name, identity: identity)))
        }
    }
}
