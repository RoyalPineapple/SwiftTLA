import SwiftParser
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftTLA
import SwiftTLACheckedModel
import SwiftTLACompilerSupport
import SwiftTLAGateCore

extension StructModelSyntax {
    /// Only the declaring module needs these signatures to type-check its
    /// async calls. A downstream binding supplies the executable process plan.
    package static func templateSignatures(in model: StructDeclSyntax, header: Gate.ModelHeader) throws -> [DeclSyntax] {
        guard !header.processes.isEmpty else { return [] }
        let throwing = ThrowingActionSyntax(model)?.throwingMethods ?? []
        let procedures = Gate.procedures(in: model).values.sorted { $0.position < $1.position }
        let steps = try header.steps(in: model).map { method in
            (method, try Gate.StepResult.signature(of: method, in: model).payload)
        }
        var signatures: [DeclSyntax] = []
        for process in header.processes {
            // The declaration has no bound plan. Reserve a slot under the
            // process name even when it is the only one. Only the binding
            // knows which sites are reachable and whether the slot is needed.
            if !header.modelParameters.isEmpty, model.modifiers.contains(where: { $0.name.text == "public" }) {
                let position = Gate.NativeStorage.Position(process.function, several: true)
                signatures.append("@_spi(SwiftTLABinding) public var \(raw: position.storage): Swift.Int = 0")
            }
            let source = asyncSignatures(for: process.function, procedures: procedures.filter { process.awaited.contains($0.name.text) },
                steps: steps.filter { process.awaited.contains($0.0.name.text) }, throwing: throwing)
            signatures += Parser.parse(source: source).statements.compactMap { $0.item.as(DeclSyntax.self) }
        }
        return signatures
    }

    private static func asyncSignatures(
        for function: FunctionDeclSyntax, procedures: [FunctionDeclSyntax],
        steps: [(FunctionDeclSyntax, TypeSyntax?)], throwing: Set<String>
    ) -> String {
        var source = "\n"
        // Swift checks the original instance procedures and static process
        // against these signatures. No generated overload executes a body.
        func overload(_ method: FunctionDeclSyntax, result: TypeSyntax?, instance: Bool = false) -> String {
            let head = method.name.trimmedDescription + method.signature.parameterClause.trimmedDescription
            let effect = instance && !throwing.contains(method.name.text) ? "" : " throws"
            let output = result.map { " -> " + $0.trimmedDescription } ?? ""
            return """
            private \(instance ? "" : "static ")func \(head) async\(effect)\(output) {
                SwiftTLA._unavailableProcessCall()
            }

            """
        }
        for procedure in procedures {
            source += overload(procedure, result: procedure.signature.returnClause?.type)
        }
        let instanceProcess = !function.modifiers.contains { $0.name.text == "static" }
        for (method, payload) in steps {
            if instanceProcess || !procedures.isEmpty { source += overload(method, result: payload, instance: true) }
            source += overload(method, result: payload)
        }
        return source
    }

    struct ProcessMethod {
        let function: FunctionDeclSyntax
        let parameter: Parameter?
        /// This process's place among the model's processes, in reading order.
        let ordinal: Int
        /// Where the author's struct stores this process's position, and its enum.
        let position: Gate.NativeStorage.Position
        /// The steps and procedures this process awaits. A procedure no process awaits stays with the first.
        let owned: Set<String>
        let turnsByName: [String: SwiftTLACheckedModel.Model.Process.Plan.Turn]
        let stepResults: [String: Gate.StepResult]
        let implicitSteps: [String: FunctionDeclSyntax]
        /// The service calls' steps as the machine runs them.
        let serviceSteps: [String: FunctionDeclSyntax]
        let linkedCalls: [String: Gate.LinkedAwaitSyntax]
        let checked: SwiftTLACheckedModel.Model.Process
        let plan: SwiftTLACheckedModel.Model.Process.Plan

        func owns(_ method: String) -> Bool { owned.contains(method) }

        func implicitMethods() throws -> [FunctionDeclSyntax] {
            try plan.turns.filter(\.isImplicit).map { turn in
                guard let method = implicitSteps[turn.method.swift], method.body != nil else {
                    throw SourceParseDiagnostic(message: "Missing the checked region '\(turn.name)'.", source: function)
                }
                return method
            }
        }

        /// Preserve the source prefix and append the resolved call's request in
        /// its lexical scope, so a candidate evaluates its inputs once, after
        /// the prefix's own writes. The ordinary authored-step runner collects it.
        /// Each step whose arguments the machine cannot pass as they are comes with its entry, which the gate wrote.
        func executableImplicitMethods() throws -> [FunctionDeclSyntax] {
            let entries = try plan.turns.compactMap(\.entry).map { entry in
                guard let method = implicitSteps[entry.name] else {
                    throw SourceParseDiagnostic(message: "Missing the checked call '\(entry.name)'.", source: function)
                }
                return method
            }
            return try entries + plan.turns.enumerated().compactMap { index, turn in
                guard turn.isImplicit else { return nil }
                if let service = serviceSteps[turn.method.swift] { return service }
                guard var method = implicitSteps[turn.method.swift], var body = method.body else {
                    throw SourceParseDiagnostic(message: "Missing the checked region '\(turn.name)'.", source: function)
                }
                guard let call = turn.call else { return method }
                guard let linked = linkedCalls[turn.method.swift] else {
                    throw SourceParseDiagnostic(message: "Missing the checked request for '\(turn.name)'.", source: function)
                }
                let invocation = linked.invocation
                let factory: ExprSyntax = "\(linked.serviceType.trimmed)._LinkedRequest_\(raw: invocation.name)"
                let action = ExprSyntax(invocation.call.with(\.calledExpression, factory))
                let family: ExprSyntax = parameter.map { ExprSyntax("\(raw: $0.name).tlaValue") } ?? "nil"
                let request: ExprSyntax = """
                    try SwiftTLA.TransitionEffectObservation._call(\(linked.serviceType.trimmed)._checkerSubject, \(action.trimmed),
                        service: Self._swiftTLALink_\(raw: call.role),
                        process: \(literal: checked.formalName), site: \(literal: index), family: \(family))
                    """
                let record: ExprSyntax = "SwiftTLA._recordAuthoredEffect(\(request), in: &_swiftTLARequests)"
                var statements = Array(body.statements)
                let requestItem = CodeBlockItemSyntax(item: .expr(record)).with(\.leadingTrivia, .newline)
                if !turn.captures.isEmpty, statements.last?.item.is(ReturnStmtSyntax.self) == true {
                    statements.insert(requestItem, at: statements.count - 1)
                } else {
                    statements.append(requestItem)
                }
                body.statements = CodeBlockItemListSyntax(statements)
                method.body = body
                return method
            }
        }

        func turn(_ method: FunctionDeclSyntax, primitives: ModelPrimitiveBindings) throws -> ActionMethod {
            guard let result = stepResults[method.name.text], let turn = turnsByName[method.name.text] else {
                throw SourceParseDiagnostic(message: "Missing the checked step '\(method.name.text)'.", source: method.name)
            }
            if let written = method.signature.returnClause?.type, result.kind.mayPend {
                try primitives.validate(.init(primitive: .progress, qualified: result.qualified), at: written)
            }
            return ActionMethod(function: method, formalName: turn.sourceLabel,
                swiftName: method.name.sourceIdentifierName, parameters: parameter.map { [$0] } ?? [],
                input: nil, processTurn: turn,
                turnResult: result)
        }

        // Swift type-checks the process as ordinary async calls. Only the generated machine schedules turns.
        // `exposesPosition`: this model is a family target another model's refinement can give positions to
        // (`refinementPositionType`). The refining side's `Model.Refinement.mapsPosition` says whether one does.
        func declarations(
            _ turns: [ActionMethod], procedures: [FunctionDeclSyntax], throwing: Set<String>,
            exposesPosition: Bool, several: Bool, access: String
        ) -> String {
            let steps = turns.filter { $0.processTurn?.isImplicit == false && turnsByName[$0.function.name.text] != nil }
            var source = StructModelSyntax.asyncSignatures(for: function, procedures: procedures.filter { owns($0.name.text) },
                steps: steps.map { ($0.function, $0.payloadType) }, throwing: throwing)
            // The checked order includes the terminal case and disambiguates
            // labels shared by steps inside different procedures.
            let positions = checked.positions.cases
            let start = plan.entry.map { positions[$0].name } ?? "finished"
            // Each case's raw value is its formal label: the machine stores this enum and writes the label.
            let cases = positions.map { step in "case " + step.name + " = " + String(reflecting: step.text) }.joined(separator: "\n")
            // Only a refinement initializer exposes Position in its signature.
            source += """
            \(exposesPosition ? access : "")enum \(position.type): SwiftTLA.TLAValue.StringLiteralType, Hashable, Sendable, CaseIterable {
                \(cases)
            }

            """
            // The machine stores where the process stands in `_swiftTLAPosition` before it runs a step, so `position` reads
            // the state the step starts from. `position` has only a getter: a step cannot move a process.
            guard several else {
                if let parameter {
                    let member = parameter.type.trimmedDescription
                    source += """
                    var _swiftTLAPosition: [\(member): Position] = [:]
                    /// Where each member of the process family stands: the step it awaits next, or `.finished`.
                    var position: [\(member): Position] { _swiftTLAPosition }
                    private var positionDomain: Set<\(member)> { Set(_swiftTLAPosition.keys) }
                    /// The step the machine takes once every member has finished: it changes nothing.
                    mutating func _swiftTLATerminating() throws {
                        try SwiftTLA._when(_swiftTLAPosition.values.allSatisfy { $0 == .finished }, "A process has not finished")
                    }
                    """
                } else {
                    source += """
                    var _swiftTLAPosition: Position = .\(start)
                    /// Where the process stands: the step it awaits next, or `.finished`.
                    var position: Position { _swiftTLAPosition }
                    /// The step the machine takes once the process has finished: it changes nothing.
                    mutating func _swiftTLATerminating() throws {
                        try SwiftTLA._when(_swiftTLAPosition == .finished, "The process has not finished")
                    }
                    """
                }
                return source
            }
            source += "var \(position.storage): \(position.storedType) = \(parameter == nil ? "." + start : "[:]")\n"
            return source
        }
    }

    /// The turns the machine runs between a process's awaits, as the gate read them from the author's process: the
    /// author's statements and, after a `@Linked` await, the request it records. They write the author's private state, so
    /// the model's own file declares them even when the gate plugin writes the rest of the machine. Nil when the gate's
    /// reading of the declaration alone has no plan for a process; the plugin then writes them with the whole module's.
    package static func continuationMethods(
        in model: StructDeclSyntax, checked: Gate.DeclarationResult, memberSteps: Set<String> = []
    ) -> [FunctionDeclSyntax]? {
        guard let header = checked.header, !header.processes.isEmpty else { return [] }
        return try? processMethods(header, in: model, checked: checked, memberSteps: memberSteps)
            .flatMap { try $0.executableImplicitMethods() }
    }

    static func processMethods(
        _ header: Gate.ModelHeader, in model: StructDeclSyntax, checked declaration: Gate.DeclarationResult,
        memberSteps: Set<String>
    ) throws -> [ProcessMethod] {
        let several = header.processes.count > 1
        return try header.processes.enumerated().map { ordinal, signature in
            let method = signature.function
            guard var process = declaration.processes.first(where: { $0.name.swift == method.name.text }),
                  var plan = process.plan else {
                if let diagnostic = declaration.unresolved.first ?? declaration.diagnostics.first {
                    throw SourceParseDiagnostic(message: diagnostic.message, source: diagnostic.node)
                }
                throw SourceParseDiagnostic(message: "The gate could not resolve this process.", source: method)
            }
            // An unresolved sibling contributes no local enabledness projection.
            // These steps run directly on the holder.
            if declaration.model == nil, !memberSteps.isEmpty {
                for index in plan.turns.indices where memberSteps.contains(plan.turns[index].name) {
                    plan.turns[index].asksEnabledness = false
                }
                process.plan = plan
            }
            // The gate refuses a step or procedure that no process awaits.
            let owned = signature.awaited
            return ProcessMethod(function: method, parameter: header.parameters(of: method, in: model).first,
                ordinal: ordinal, position: .init(method, several: several),
                owned: owned,
                turnsByName: Dictionary(uniqueKeysWithValues: plan.turns.map { ($0.method.swift, $0) }),
                stepResults: declaration.stepResults,
                implicitSteps: declaration.implicitSteps,
                serviceSteps: declaration.serviceSteps,
                linkedCalls: declaration.linkedCalls,
                checked: process, plan: plan)
        }
    }
}

extension StructModelSyntax.ActionMethod {
    var payloadType: TypeSyntax? { turnResult.payload }
}
