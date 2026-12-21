import SwiftSyntax
import SwiftTLA
import SwiftTLACheckedModel
import SwiftTLACompilerSupport
import SwiftTLAGateCore

extension StructModelSyntax {
    struct ProcessMethod {
        let function: FunctionDeclSyntax
        let name: String
        let parameter: Parameter?
        let names: Set<String>
        /// A process advances while enabled. A strong mark also covers repeated opportunities.
        var stronglyFair = false

        func turn(_ method: FunctionDeclSyntax, primitives: ModelPrimitiveBindings) throws -> ActionMethod {
            let result: Gate.StepResult
            do { result = try Gate.StepResult.read(method, in: primitives.model) } catch {
                throw SourceParseDiagnostic(message: error.message, source: error.source)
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
            // The first step in source order can be unreachable, for example in an empty range.
            let order = checked?.positions.cases.map(\.name) ?? []
            let positions = (turns + procedureTurns).sorted { first, second in
                (order.firstIndex(of: first.swiftName) ?? order.count) < (order.firstIndex(of: second.swiftName) ?? order.count)
            }
            // `finished` is the last case: the process function has returned.
            let end = checked?.positions.cases.last?.text ?? Gate.finishedLabel(among: positions.map(\.formalName))
            let terminal = mapsPosition && end != "finished" ? "case finished = " + String(reflecting: end) : "case finished"
            let cases = (positions.map { step in
                let label = checked?.positions.cases.first(where: { $0.name == step.swiftName })?.text ?? step.formalName
                return "case " + step.function.name.trimmedDescription + (mapsPosition ? " = " + String(reflecting: label) : "")
            } + [terminal]).joined(separator: "\n")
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
                    start = plan.entry.map { order[$0] } ?? "finished"
                } else {
                    start = positions.first.map { $0.function.name.trimmedDescription } ?? "finished"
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

    static func processMethod(in model: StructDeclSyntax) throws -> ProcessMethod? {
        var result: ProcessMethod?
        for member in model.memberBlock.members {
            guard let method = member.decl.as(FunctionDeclSyntax.self),
                  attribute(named: "Process", in: method.attributes) != nil else { continue }
            let parameters = try parameters(of: method)
            guard result == nil, parameters.count <= 1 else {
                throw SourceParseDiagnostic(message: "Declare one @Process on a static async method with no result.",
                    source: method.signature)
            }
            let header: (body: CodeBlockSyntax, strong: Bool)
            do { header = try Gate.processHeader(method) } catch {
                throw SourceParseDiagnostic(message: error.message, source: error.source)
            }
            let name = try formalName(in: method.attributes, swiftName: method.name.sourceIdentifierName)
            let parameter = try parameters.first.map { id in
                guard let domain = id.domain else {
                    throw SourceParseDiagnostic(message: "Declare the process population with @In on its ID.", source: id.syntax)
                }
                return Parameter(label: "process", name: id.name, type: id.type, domain: domain, syntax: id.syntax)
            }
            let names = Gate.AwaitedCalls(in: header.body).names
            guard !names.isEmpty else {
                throw SourceParseDiagnostic(message: "A process needs at least one awaited step.", source: header.body)
            }
            result = ProcessMethod(function: method, name: name, parameter: parameter, names: names, stronglyFair: header.strong)
        }
        return result
    }

}

extension StructModelSyntax.ActionMethod {
    var payloadType: TypeSyntax? { turnResult.payload }
    var resultKind: Gate.ProcessTurnKind { turnResult.kind }
}
