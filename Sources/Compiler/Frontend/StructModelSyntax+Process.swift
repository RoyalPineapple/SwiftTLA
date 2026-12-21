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
        let awaited: [String: Set<String>]
        let stepResults: [String: Gate.StepResult]
        let implicitSteps: [String: FunctionDeclSyntax]
        let linkedCalls: [String: Gate.LinkedAwaitSyntax]
        let checked: SwiftTLACheckedModel.Model.Process?
        let diagnostic: SourceParseDiagnostic?
        var names: Set<String> { awaited[function.name.sourceIdentifierName] ?? [] }

        var implicitMethods: [FunctionDeclSyntax] {
            checked?.turns.compactMap { implicitSteps[$0.method.swift] } ?? []
        }

        var linkedReturns: [String: String] {
            linkedCalls.mapValues { call in
                "\(call.serviceType.trimmedDescription).Machine._LinkedResult_\(call.invocation.name)"
            }
        }

        var linkedOperations: [String: String] {
            linkedCalls.mapValues { call in
                "\(call.serviceType.trimmedDescription).Machine._LinkedOperation_\(call.invocation.name)"
            }
        }

        /// Preserve the source prefix and append the resolved call's request in
        /// its lexical scope, so a candidate evaluates its inputs once, after
        /// the prefix's own writes. The ordinary authored-step runner collects it.
        var executableImplicitMethods: [FunctionDeclSyntax] {
            guard let process = checked else { return [] }
            return process.turns.enumerated().compactMap { index, turn in
                guard var method = implicitSteps[turn.method.swift] else { return nil }
                guard let linked = linkedCalls[turn.method.swift], let call = turn.call, var body = method.body else { return method }
                let invocation = linked.invocation
                let member = ExprSyntax(MemberAccessExprSyntax(declName: invocation.reference.trimmed))
                let action = invocation.call.arguments.isEmpty ? member
                    : ExprSyntax(invocation.call.with(\.calledExpression, member))
                let processName = process.name.tla ?? process.name.unescapedSwift
                let family: ExprSyntax = parameter.map { ExprSyntax("\(raw: $0.name).tlaValue") } ?? "nil"
                let request: ExprSyntax = """
                    try SwiftTLA.TransitionEffectObservation._call(\(linked.serviceType.trimmed).Machine.self, \(action.trimmed),
                        service: \(literal: call.role), process: \(literal: processName), site: \(literal: index), family: \(family))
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
            let result: Gate.StepResult
            if let checked = stepResults[method.name.text] {
                result = checked
            } else {
                // A header-only expansion can run before a sibling type is visible.
                do { result = try Gate.StepResult.read(method, in: primitives.model) } catch {
                    throw SourceParseDiagnostic(message: error.message, source: error.source)
                }
            }
            if let written = method.signature.returnClause?.type, result.kind.mayPend {
                try primitives.validate(.init(primitive: .progress, qualified: result.qualified), at: written)
            }
            let turn = checked?.turns.first { $0.method.swift == method.name.text }
            let name = try turn?.sourceLabel ?? StructModelSyntax.spellings(in: method.attributes, acceptsLabel: false).formal
                ?? method.name.sourceIdentifierName
            return ActionMethod(function: method, formalName: name,
                swiftName: method.name.sourceIdentifierName, parameters: parameter.map { [$0] } ?? [],
                fairness: nil, fairnessProjection: nil, isProcessTurn: true,
                turnResult: result)
        }

        // Swift type-checks the process as ordinary async calls. Only the generated machine schedules turns.
        func declarations(
            _ turns: [ActionMethod], procedureTurns: [ActionMethod], procedures: [FunctionDeclSyntax], throwing: Set<String>,
            mapsPosition: Bool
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
            for turn in turns + procedureTurns where implicitSteps[turn.swiftName] == nil {
                if instanceProcess || !procedures.isEmpty {
                    source += overload(turn.function, result: turn.payloadType, instance: true)
                }
                source += overload(turn.function, result: turn.payloadType)
            }
            // The checked order includes the terminal case and disambiguates
            // labels shared by steps inside different procedures.
            let positions: [ModelType.Enumeration.Case]
            if let checked {
                positions = checked.positions.cases
            } else {
                // A header can be requested before sibling types are known.
                let steps = turns + procedureTurns
                positions = steps.map { .init(name: $0.function.name.text, text: $0.formalName) }
                    + [.init(name: "finished", text: Gate.finishedLabel(among: steps.map(\.formalName)))]
            }
            let cases = positions.map { step in
                "case " + step.name + (mapsPosition ? " = " + String(reflecting: step.text) : "")
            }.joined(separator: "\n")
            let raw = mapsPosition ? "SwiftTLA.TLAValue.StringLiteralType, " : ""
            source += """
            enum Position: \(raw)Hashable, Sendable, CaseIterable {
                \(cases)
            }

            """
            // The machine stores where the process stands in `_swiftTLAPosition` before it runs a step, so `position` reads
            // the state the step starts from. `position` has only a getter: a step cannot move a process.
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
                let start: String
                if let plan = checked?.plan {
                    start = plan.entry.map { positions[$0].name } ?? "finished"
                } else {
                    start = positions.first?.name ?? "finished"
                }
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
    }

    static func processMethod(
        _ header: Gate.ModelHeader, in model: StructDeclSyntax, checked: Gate.DeclarationResult?
    ) -> ProcessMethod? {
        guard let method = header.process?.function else { return nil }
        let parameter = header.parameters(of: method, in: model).first
        return ProcessMethod(function: method, parameter: parameter,
            awaited: checked?.awaited ?? Gate.awaitedMethods(in: model), stepResults: checked?.stepResults ?? [:],
            implicitSteps: checked?.implicitSteps ?? [:],
            linkedCalls: checked?.linkedCalls ?? [:],
            checked: checked?.process, diagnostic: (checked?.unresolved.first ?? checked?.diagnostics.first).map {
                SourceParseDiagnostic(message: $0.message, source: $0.node)
            })
    }
}

extension StructModelSyntax.ActionMethod {
    var payloadType: TypeSyntax? { turnResult.payload }
}
