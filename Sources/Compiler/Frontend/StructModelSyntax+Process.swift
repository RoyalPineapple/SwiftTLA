import SwiftSyntax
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
        var names: Set<String> { awaited[function.name.sourceIdentifierName] ?? [] }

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
            return ActionMethod(function: method, formalName: try ParserSession.structHelperName(method),
                swiftName: method.name.sourceIdentifierName, parameters: parameter.map { [$0] } ?? [],
                fairness: nil, fairnessProjection: nil, isProcessTurn: true,
                turnResult: result)
        }

        // Swift type-checks the process as ordinary async calls. Only the generated machine schedules turns.
        func declarations(
            _ turns: [ActionMethod], procedureTurns: [ActionMethod], procedures: [FunctionDeclSyntax], throwing: Set<String>,
            mapsPosition: Bool, checked: SwiftTLACheckedModel.Model.Process?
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
            for turn in turns + procedureTurns {
                if !procedures.isEmpty { source += overload(turn.function, result: turn.payloadType, instance: true) }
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

    static func processMethod(in model: StructDeclSyntax, checked: Gate.DeclarationResult?) throws -> ProcessMethod? {
        let signature: Gate.ProcessHeader?
        if let header = checked?.header {
            signature = header.process
        } else {
            do { signature = try Gate.processHeader(in: model) } catch {
                throw SourceParseDiagnostic(message: error.message, source: error.source)
            }
        }
        guard let method = signature?.function else { return nil }
        let parameter = try parameters(of: method).first.map { id in
            Parameter(label: "process", name: id.name, type: id.type, domain: id.domain, syntax: id.syntax)
        }
        return ProcessMethod(function: method, parameter: parameter,
            awaited: checked?.awaited ?? Gate.awaitedMethods(in: model), stepResults: checked?.stepResults ?? [:])
    }
}

extension StructModelSyntax.ActionMethod {
    var payloadType: TypeSyntax? { turnResult.payload }
}
