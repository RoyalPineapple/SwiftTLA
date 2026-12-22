import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftTLA
import SwiftTLACheckedModel
import SwiftTLACompilerSupport
import SwiftTLAGateCore

extension StructModelSyntax {
    struct ProcessMethod {
        let function: FunctionDeclSyntax
        let parameter: Parameter?
        /// This process's place among the model's processes, in reading order.
        let ordinal: Int
        /// Where the author's struct stores this process's position, and its enum.
        let position: Gate.NativeStorage.Position
        let procedures: Set<String>
        /// The steps and procedures this process awaits. A procedure no process awaits stays with the first.
        let owned: Set<String>
        let turnsByName: [String: SwiftTLACheckedModel.Model.Process.Plan.Turn]
        let stepResults: [String: Gate.StepResult]
        let implicitSteps: [String: FunctionDeclSyntax]
        let assertionMethods: [FunctionDeclSyntax]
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

        var linkedReturns: [String: String] {
            linkedCalls.mapValues { $0.returnTypeSyntax.trimmedDescription }
        }

        var linkedOperations: [String: String] {
            linkedCalls.mapValues { call in
                "\(call.serviceType.trimmedDescription).Machine._LinkedOperation_\(call.invocation.name)"
            }
        }

        /// Preserve the source prefix and append the resolved call's request in
        /// its lexical scope, so a candidate evaluates its inputs once, after
        /// the prefix's own writes. The ordinary authored-step runner collects it.
        func executableImplicitMethods() throws -> [FunctionDeclSyntax] {
            try plan.turns.enumerated().compactMap { index, turn in
                guard turn.isImplicit else { return nil }
                guard var method = implicitSteps[turn.method.swift], var body = method.body else {
                    throw SourceParseDiagnostic(message: "Missing the checked region '\(turn.name)'.", source: function)
                }
                guard let call = turn.call else { return method }
                guard let linked = linkedCalls[turn.method.swift] else {
                    throw SourceParseDiagnostic(message: "Missing the checked request for '\(turn.name)'.", source: function)
                }
                let invocation = linked.invocation
                let factory: ExprSyntax = "\(linked.serviceType.trimmed).Machine._LinkedRequest_\(raw: invocation.name)"
                let action = ExprSyntax(invocation.call.with(\.calledExpression, factory))
                let family: ExprSyntax = parameter.map { ExprSyntax("\(raw: $0.name).tlaValue") } ?? "nil"
                let request: ExprSyntax = """
                    try SwiftTLA.TransitionEffectObservation._call(\(linked.serviceType.trimmed).Machine.self, \(action.trimmed),
                        service: \(literal: call.role), process: \(literal: checked.formalName), site: \(literal: index), family: \(family))
                    """
                let record: ExprSyntax = "_ = SwiftTLA._recordAuthoredEffect(\(request), requester: 0, arriving: nil)"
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
        func declarations(
            _ turns: [ActionMethod], procedures: [FunctionDeclSyntax], throwing: Set<String>,
            mapsPosition: Bool, several: Bool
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
            for procedure in procedures where owns(procedure.name.text) {
                source += overload(procedure, result: procedure.signature.returnClause?.type)
            }
            let instanceProcess = !function.modifiers.contains { $0.name.text == "static" }
            for turn in turns where turn.processTurn?.isImplicit == false && turnsByName[turn.function.name.text] != nil {
                if instanceProcess || procedures.contains(where: { owns($0.name.text) }) {
                    source += overload(turn.function, result: turn.payloadType, instance: true)
                }
                source += overload(turn.function, result: turn.payloadType)
            }
            // The checked order includes the terminal case and disambiguates
            // labels shared by steps inside different procedures.
            let positions = checked.positions.cases
            let start = plan.entry.map { positions[$0].name } ?? "finished"
            let cases = positions.map { step in
                "case " + step.name + (mapsPosition ? " = " + String(reflecting: step.text) : "")
            }.joined(separator: "\n")
            let raw = mapsPosition ? "SwiftTLA.TLAValue.StringLiteralType, " : ""
            source += """
            enum \(position.type): \(raw)Hashable, Sendable, CaseIterable {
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
                        try SwiftTLA._when(_swiftTLAPosition.values.allSatisfy { $0 == .finished })
                    }
                    """
                } else {
                    source += """
                    var _swiftTLAPosition: Position = .\(start)
                    /// Where the process stands: the step it awaits next, or `.finished`.
                    var position: Position { _swiftTLAPosition }
                    /// The step the machine takes once the process has finished: it changes nothing.
                    mutating func _swiftTLATerminating() throws {
                        try SwiftTLA._when(_swiftTLAPosition == .finished)
                    }
                    """
                }
                return source
            }
            source += "var \(position.storage): \(position.storedType) = \(parameter == nil ? "." + start : "[:]")\n"
            return source
        }
    }

    static func processMethods(
        _ header: Gate.ModelHeader, in model: StructDeclSyntax, checked declaration: Gate.DeclarationResult
    ) throws -> [ProcessMethod] {
        let several = header.processes.count > 1
        let awaitedAnywhere = header.processes.reduce(into: Set<String>()) { $0.formUnion($1.awaited) }
        return try header.processes.enumerated().map { ordinal, signature in
            let method = signature.function
            guard let process = declaration.processes.first(where: { $0.name.swift == method.name.text }),
                  let plan = process.plan else {
                if let diagnostic = declaration.unresolved.first ?? declaration.diagnostics.first {
                    throw SourceParseDiagnostic(message: diagnostic.message, source: diagnostic.node)
                }
                throw SourceParseDiagnostic(message: "The gate could not resolve this process.", source: method)
            }
            if several, plan.storesFrames || plan.waitingStorageName != nil {
                throw SourceParseDiagnostic(message: "With several @Process methods, a process cannot yet await a linked "
                    + "member or call a procedure that keeps its own frame. Give the model one @Process for this.",
                    source: method.name)
            }
            let procedures = declaration.procedureNames
            // A procedure that no process awaits stays with the first process, as the gate reads it.
            let owned = signature.awaited.union(ordinal == 0 ? procedures.subtracting(awaitedAnywhere) : [])
            return ProcessMethod(function: method, parameter: header.parameters(of: method, in: model).first,
                ordinal: ordinal, position: .init(method, several: several),
                procedures: procedures, owned: owned,
                turnsByName: Dictionary(uniqueKeysWithValues: plan.turns.map { ($0.method.swift, $0) }),
                stepResults: declaration.stepResults,
                implicitSteps: declaration.implicitSteps, assertionMethods: declaration.assertionMethods,
                linkedCalls: declaration.linkedCalls,
                checked: process, plan: plan)
        }
    }
}

extension StructModelSyntax.ActionMethod {
    var payloadType: TypeSyntax? { turnResult.payload }
}
