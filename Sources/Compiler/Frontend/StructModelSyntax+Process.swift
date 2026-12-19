import SwiftParser
import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport

extension StructModelSyntax {
    struct ProcessMethod {
        let function: FunctionDeclSyntax
        let name: String
        let parameter: Parameter?
        let names: Set<String>
        /// `@Fair` on the family's `@Process` function.
        var fairness: Fairness?

        /// One obligation per member over its turns, without the turns marked `@Unfair`.
        struct Fairness {
            let strong: Bool
        }

        func turn(_ method: FunctionDeclSyntax, primitives: ModelPrimitiveBindings) throws -> ActionMethod {
            let parameters = try StructModelSyntax.parameters(of: method)
            guard method.signature.effectSpecifiers?.throwsClause == nil, method.genericParameterClause == nil,
                  method.signature.effectSpecifiers?.asyncSpecifier == nil,
                  method.genericWhereClause == nil, method.body != nil, parameters.allSatisfy({ $0.domain == nil }),
                  !method.modifiers.contains(where: { ["static", "class"].contains($0.name.text) }) else {
                throw SourceParseDiagnostic(message: "An awaited step must be a synchronous instance method. "
                    + "Give its inputs at the call site.", source: method.signature)
            }
            // `Position.finished` is where the process stands after its function returns.
            guard method.name.sourceIdentifierName != "finished" else {
                throw SourceParseDiagnostic(message: "Give this step another name: `position == .finished` means the process "
                    + "function has returned. `@TLAName(\"finished\")` keeps a formal label.", source: method.name)
            }
            if let parameter, parameter.type.trimmedDescription != parameters.first?.type.trimmedDescription {
                throw SourceParseDiagnostic(message: "The first step parameter must be the process identifier.", source: method.signature)
            }
            return ActionMethod(function: method, formalName: try ParserSession.structHelperName(method),
                swiftName: method.name.sourceIdentifierName, parameters: parameter.map { [$0] } ?? [],
                fairness: nil, fairnessProjection: nil, isProcessTurn: true,
                turnResult: try ProcessTurnResult.read(method.signature.returnClause?.type, primitives: primitives))
        }

        // Swift type-checks the process as ordinary async calls. Only the generated machine schedules turns.
        func declarations(
            _ turns: [ActionMethod], procedureTurns: [ActionMethod], procedures: [FunctionDeclSyntax], throwing: Set<String>
        ) -> String {
            var source = "\n"
            // A procedure is an instance method that awaits steps. Swift type-checks it as written, so each step gets an async
            // instance overload. The machine never runs these: the process function calls the static twins below.
            if !procedures.isEmpty {
                for turn in turns + procedureTurns {
                    let function = turn.function
                    let result = turn.payloadType.map { " -> " + $0.trimmedDescription } ?? ""
                    let effects = throwing.contains(function.name.text) ? " async throws" : " async"
                    let head = function.name.trimmedDescription + function.signature.parameterClause.trimmedDescription
                    source += """
                    private func \(head)\(effects)\(result) {
                        Swift.preconditionFailure("Execute the process through its generated Machine.")
                    }

                    """
                }
                // The static process function awaits the static twin of each procedure. The twin has the procedure's own
                // body, so in it each `await` of a step calls that step's static twin, in the order the procedure awaits them.
                for function in procedures {
                    let head = function.name.trimmedDescription + function.signature.parameterClause.trimmedDescription
                    let result = function.signature.returnClause?.trimmedDescription ?? ""
                    let body = function.body.map { AwaitsWithTry().rewrite($0.statements).trimmedDescription } ?? ""
                    source += """
                    private static func \(head) async throws \(result) {
                        \(body)
                    }

                    """
                }
            }
            // The process function is static, so each `await` of a turn calls this static twin. It asks the machine for the
            // turn's result. The machine runs the author's instance method on the state.
            // A value that a turn returns for the next turn waits in the state, and the next turn's step reads it there. The
            // process function only passes it on, so it gets a `SwiftTLA._Handed` token in its place, and every parameter
            // after the process identifier takes whatever the function passes. The reader checks the real types.
            // A turn inside a procedure returns nothing for a later turn, and takes the procedure's own parameters, so its
            // twin keeps the method's parameters. Its number follows the numbers of the process function's own turns.
            let immediate = StructModelSyntax.immediateBooleanResultSteps(process: function, procedures: procedures)
            for (index, turn) in (turns + procedureTurns).enumerated() {
                let function = turn.function
                let inProcedure = index >= turns.count
                let returned: String? = switch turn.resultKind {
                case .value, .progressValue: "SwiftTLA._Handed"
                case .optional where !immediate.contains(turn.swiftName): "SwiftTLA._Handed?"
                default: turn.payloadType?.trimmedDescription
                }
                let result = returned.map { " -> " + $0 } ?? ""
                let inputs = Array(function.signature.parameterClause.parameters)
                let handedInputs = inProcedure ? [] : Array(inputs.indices.dropFirst(parameter == nil ? 0 : 1))
                let parameters = inputs.enumerated().map { position, input in
                    let type = handedInputs.contains(position) ? "Handed\(position)" : input.type.trimmedDescription
                    return input.firstName.text + (input.secondName.map { " " + $0.text } ?? "") + ": " + type
                }
                let clause = handedInputs.isEmpty ? "" : "<" + handedInputs.map { "Handed\($0)" }.joined(separator: ", ") + ">"
                let head = function.name.trimmedDescription + clause + "(" + parameters.joined(separator: ", ") + ")"
                let handed = returned.map { "(" + $0 + ")" } ?? "Void"
                source += """
                private static func \(head) async throws\(result) {
                    try await SwiftTLA._awaitedTurn(\(index), returning: \(handed).self)
                }

                """
            }
            // The positions in the order a reader meets their awaits in the process function, top to bottom, with the body
            // of each procedure read where the procedure is awaited.
            let order = function.body.map { Self.stepOrder(in: $0.statements, procedures: procedures, entered: []) } ?? []
            let positions = (turns + procedureTurns).sorted { first, second in
                (order.firstIndex(of: first.swiftName) ?? order.count) < (order.firstIndex(of: second.swiftName) ?? order.count)
            }
            // `finished` is the last case: the process function has returned.
            let cases = (positions.map { "case " + $0.function.name.trimmedDescription } + ["case finished"]).joined(separator: "\n")
            source += """
            enum Position: Hashable, Sendable, CaseIterable {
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
                let start = positions.first.map { $0.function.name.trimmedDescription } ?? "finished"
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

        /// The awaited names in reading order, with each awaited procedure replaced by the names its body awaits.
        private static func stepOrder(
            in statements: CodeBlockItemListSyntax, procedures: [FunctionDeclSyntax], entered: Set<String>
        ) -> [String] {
            ProcessFlow.stepOrder(in: statements).flatMap { name -> [String] in
                guard !entered.contains(name),
                      let body = procedures.first(where: { $0.name.sourceIdentifierName == name })?.body else { return [name] }
                return stepOrder(in: body.statements, procedures: procedures, entered: entered.union([name]))
            }
        }
    }

    /// Writes `try` before each `await` that has none. A procedure's body awaits steps that cannot throw, and the static
    /// twins it awaits in its copy can.
    private final class AwaitsWithTry: SyntaxRewriter {
        override func visit(_ node: AwaitExprSyntax) -> ExprSyntax {
            let visited = super.visit(node)
            if node.parent?.is(TryExprSyntax.self) == true { return visited }
            return ExprSyntax(TryExprSyntax(tryKeyword: .keyword(.try, leadingTrivia: node.leadingTrivia, trailingTrivia: .space),
                expression: visited.with(\.leadingTrivia, [])))
        }
    }

    static func processMethod(in model: StructDeclSyntax) throws -> ProcessMethod? {
        var result: ProcessMethod?
        for member in model.memberBlock.members {
            guard let method = member.decl.as(FunctionDeclSyntax.self),
                  let marker = attribute(named: "Process", in: method.attributes) else { continue }
            let parameters = try parameters(of: method)
            guard result == nil, let body = method.body, method.signature.effectSpecifiers?.asyncSpecifier != nil,
                  method.signature.effectSpecifiers?.throwsClause == nil, method.signature.returnClause == nil,
                  method.modifiers.contains(where: { $0.name.text == "static" }), method.genericParameterClause == nil,
                  method.genericWhereClause == nil, parameters.count <= 1 else {
                throw SourceParseDiagnostic(message: "Declare one @Process on a static async method with no result.",
                    source: method.signature)
            }
            let arguments = marker.arguments?.as(LabeledExprListSyntax.self)
            if let argument = arguments?.first(where: { $0.label?.text == "fairness" }) {
                let strong = argument.expression.as(MemberAccessExprSyntax.self)?.declName.baseName.text == "strong"
                throw parameters.isEmpty ? singleProcessFairness(strong: strong, model: model, source: argument)
                    : oldFairnessArgument(in: marker, kind: "Process", what: "the process")
            }
            // The process is named by its function, as an action is named by its method.
            if let argument = arguments?.first {
                throw SourceParseDiagnostic(message: "@Process takes no arguments. The process is named by its function; "
                    + "write `@TLAName(\"Name\") @Process` to give it another TLA+ name.", source: argument)
            }
            let name = try formalName(in: method.attributes, swiftName: method.name.sourceIdentifierName)
            let parameter = try parameters.first.map { id in
                guard let domain = id.domain else {
                    throw SourceParseDiagnostic(message: "Declare the process population with @In on its ID.", source: id.syntax)
                }
                return Parameter(label: "process", name: id.name, type: id.type, domain: domain, syntax: id.syntax)
            }
            let fairness = try processFairness(method, family: parameter != nil, model: model)
            let names = ProcessFlow.stepNames(in: body.statements)
            guard !names.isEmpty else {
                throw SourceParseDiagnostic(message: "A process needs at least one awaited step.", source: body)
            }
            result = ProcessMethod(function: method, name: name, parameter: parameter, names: names, fairness: fairness)
        }
        return result
    }

    /// `@Fair` or `@Fair(.strong)` on a family's `@Process` function: one obligation per member over its steps, like a
    /// PlusCal `fair process` or `fair+ process`. A step where a member may stop forever carries `@Unfair` itself.
    private static func processFairness(
        _ method: FunctionDeclSyntax, family: Bool, model: StructDeclSyntax
    ) throws(SourceParseDiagnostic) -> ProcessMethod.Fairness? {
        guard let mark = try fairMark(in: method.attributes) else { return nil }
        guard !mark.each, mark.projection == nil else {
            throw SourceParseDiagnostic(message: "On a @Process function, @Fair takes nothing or `.strong`: a family is "
                + "already fair to each member, and `on:` belongs to an action.", source: mark.attribute)
        }
        // A single process has no members to be fair to one by one; only a family lowers this to a `fair process`.
        guard family else { throw singleProcessFairness(strong: mark.strong, model: model, source: mark.attribute) }
        return .init(strong: mark.strong)
    }

    private static func singleProcessFairness(
        strong: Bool, model: StructDeclSyntax, source: some SyntaxProtocol
    ) -> SourceParseDiagnostic {
        SourceParseDiagnostic(message: "A single process cannot be fair by itself. Put @Fair on the model struct for "
            + "fairness of every step: `@Fair\(strong ? "(.strong)" : "") @TLAModel struct \(model.name.text)`.", source: source)
    }
}

struct ProcessTurnResult {
    let payload: TypeSyntax?
    let kind: ProcessFlow.ResultKind

    static var unit: Self { .init(payload: nil, kind: .unit) }

    static func read(_ written: TypeSyntax?, primitives: ModelPrimitiveBindings) throws(SourceParseDiagnostic) -> Self {
        guard let written else { return .unit }
        let type = try primitives.underlyingType(of: written)
        if let progress = ModelPrimitive.progress.type(in: type) {
            try primitives.validate(progress.reference, at: written)
            guard let arguments = progress.arguments, arguments.count == 1,
                  let payload = arguments.first?.argument.as(TypeSyntax.self) else {
                throw SourceParseDiagnostic(message: "Progress takes one payload type, as in `SwiftTLA.Progress<Void>`.", source: written)
            }
            let resolvedPayload = try primitives.underlyingType(of: payload)
            let kind: ProcessFlow.ResultKind = if isUnit(resolvedPayload) {
                .progressUnit
            } else if isBoolean(resolvedPayload) {
                .progressBoolean
            } else {
                .progressValue
            }
            return .init(payload: payload, kind: kind)
        }
        if let member = type.as(MemberTypeSyntax.self), member.name.sourceIdentifierName == "Progress",
           member.genericArgumentClause != nil {
            throw SourceParseDiagnostic(message: "Use `SwiftTLA.Progress` for pending or completed process turns.", source: written)
        }
        if isUnit(type) { return .init(payload: type, kind: .unit) }
        if type.is(OptionalTypeSyntax.self) { return .init(payload: type, kind: .optional) }
        return .init(payload: type, kind: isBoolean(type) ? .boolean : .value)
    }

    private static func isUnit(_ type: TypeSyntax) -> Bool {
        ["Void", "Swift.Void", "()"].contains(type.trimmedDescription)
    }

    private static func isBoolean(_ type: TypeSyntax) -> Bool {
        ["Bool", "Swift.Bool"].contains(type.trimmedDescription)
    }
}

extension StructModelSyntax.ActionMethod {
    var payloadType: TypeSyntax? { turnResult.payload }
    var resultKind: ProcessFlow.ResultKind { turnResult.kind }
}
