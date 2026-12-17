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
        var displayLabel: String?
        /// `fairness:` on the family's `@Process`.
        var fairness: Fairness?

        /// One obligation per member over its turns, without the turns written in `excluding:`.
        struct Fairness {
            let strong: Bool
            /// As written, `Position.outside`. The parser resolves each against the process's turns.
            let excluded: [MemberAccessExprSyntax]
        }

        func turn(_ method: FunctionDeclSyntax, primitives: ModelPrimitiveBindings) throws -> ActionMethod {
            let parameters = try StructModelSyntax.parameters(of: method)
            guard method.signature.effectSpecifiers?.throwsClause == nil, method.genericParameterClause == nil,
                  method.signature.effectSpecifiers?.asyncSpecifier == nil || method.signature.returnClause == nil,
                  method.genericWhereClause == nil, method.body != nil, parameters.allSatisfy({ $0.domain == nil }),
                  !method.modifiers.contains(where: { ["static", "class"].contains($0.name.text) }) else {
                throw SourceParseDiagnostic(message: "An awaited step must be a nonthrowing instance method. "
                    + "Give its inputs at the call site.", source: method.signature)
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
            _ turns: [ActionMethod], procedureTurns: [ActionMethod], asyncMethods: [FunctionDeclSyntax], throwing: Set<String>
        ) -> String {
            var source = "\n"
            // A model with procedures still steps through the generated step. Its procedure bodies are instance methods
            // that await turns, and its static process function calls async instance methods. Both need a declaration
            // that type-checks: an async instance overload per turn, and a static one per async method.
            if !asyncMethods.isEmpty {
                for turn in turns + procedureTurns where turn.function.signature.effectSpecifiers?.asyncSpecifier == nil {
                    let function = turn.function
                    let result = turn.payloadType.map { " -> " + $0.trimmedDescription } ?? ""
                    let effects = throwing.contains(function.name.text) ? " async throws" : " async"
                    let head = function.name.trimmedDescription + function.signature.parameterClause.trimmedDescription
                    source += """
                    private mutating func \(head)\(effects)\(result) {
                        Swift.preconditionFailure("Execute the process through its generated Machine.")
                    }

                    """
                }
                for function in asyncMethods {
                    let head = function.name.trimmedDescription + function.signature.parameterClause.trimmedDescription
                    let result = function.signature.returnClause?.trimmedDescription ?? ""
                    source += """
                    private static func \(head) async throws \(result) {
                        Swift.preconditionFailure("Execute the process through its generated Machine.")
                    }

                    """
                }
            }
            // The process function is static, so each `await` of a turn calls this static twin. It asks the machine for the
            // turn's result. The machine runs the author's instance method on the state.
            // A value that a turn returns for the next turn waits in the state, and the next turn's step reads it there. The
            // process function only passes it on, so it gets a `SwiftTLA._Handed` token in its place, and every parameter
            // after the process identifier takes whatever the function passes. The reader checks the real types.
            let immediate = function.body.map { ProcessFlow.immediateBooleanResultSteps(in: $0.statements) } ?? []
            for (index, turn) in turns.enumerated() where turn.function.signature.effectSpecifiers?.asyncSpecifier == nil {
                let function = turn.function
                let returned: String? = switch turn.resultKind {
                case .value, .progressValue: "SwiftTLA._Handed"
                case .optional where !immediate.contains(turn.swiftName): "SwiftTLA._Handed?"
                default: turn.payloadType?.trimmedDescription
                }
                let result = returned.map { " -> " + $0 } ?? ""
                let inputs = Array(function.signature.parameterClause.parameters)
                let handedInputs = inputs.indices.dropFirst(parameter == nil ? 0 : 1)
                let parameters = inputs.enumerated().map { position, input in
                    let type = handedInputs.contains(position) ? "Handed\(position)" : input.type.trimmedDescription
                    return input.firstName.text + (input.secondName.map { " " + $0.text } ?? "") + ": " + type
                }
                let clause = handedInputs.isEmpty ? "" : "<" + handedInputs.map { "Handed\($0)" }.joined(separator: ", ") + ">"
                let head = function.name.trimmedDescription + clause + "(" + parameters.joined(separator: ", ") + ")"
                let handed = returned.map { "(" + $0 + ")" } ?? "Swift.Void"
                source += """
                private static func \(head) async throws\(result) {
                    try await SwiftTLA._awaitedTurn(\(index), returning: \(handed).self)
                }

                """
            }
            for turn in procedureTurns where turn.function.signature.effectSpecifiers?.asyncSpecifier == nil {
                let function = turn.function
                let result = turn.payloadType.map { " -> " + $0.trimmedDescription } ?? ""
                let head = function.name.trimmedDescription + function.signature.parameterClause.trimmedDescription
                source += """
                private static func \(head) async throws\(result) {
                    Swift.preconditionFailure("Execute the process through its generated Machine.")
                }

                """
            }
            // The positions in the order a reader meets their awaits in the process function, top to bottom.
            let order = function.body.map { ProcessFlow.stepOrder(in: $0.statements) } ?? []
            let positions = turns.sorted { first, second in
                (order.firstIndex(of: first.swiftName) ?? order.count) < (order.firstIndex(of: second.swiftName) ?? order.count)
            }
            let cases = positions.map { "case " + $0.function.name.trimmedDescription }.joined(separator: "\n")
            source += """
            enum Position: Swift.Hashable, Swift.Sendable, Swift.CaseIterable {
                \(cases)
            }

            """
            if let parameter {
                source += """
                private var positionDomain: Swift.Set<\(parameter.type.trimmedDescription)> {
                    Swift.preconditionFailure("Read process positions through the generated machine.")
                }
                func position(of id: \(parameter.type.trimmedDescription)) -> Position {
                    Swift.preconditionFailure("Read process positions through the generated machine.")
                }
                private func isFinished(of id: \(parameter.type.trimmedDescription)) -> Swift.Bool {
                    Swift.preconditionFailure("Read process completion through the generated machine.")
                }
                """
            } else {
                source += """
                private var isFinished: Swift.Bool {
                    Swift.preconditionFailure("Read termination through the generated machine.")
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
                  let marker = attribute(named: "Process", in: method.attributes) else { continue }
            let parameters = try parameters(of: method)
            guard result == nil, let body = method.body, method.signature.effectSpecifiers?.asyncSpecifier != nil,
                  method.signature.effectSpecifiers?.throwsClause == nil, method.signature.returnClause == nil,
                  method.modifiers.contains(where: { $0.name.text == "static" }), method.genericParameterClause == nil,
                  method.genericWhereClause == nil, parameters.count <= 1 else {
                throw SourceParseDiagnostic(message: "Declare one @Process on a static async method with no result.",
                    source: method.signature)
            }
            var name = method.name.sourceIdentifierName
            var displayLabel: String?
            var fairness: ProcessMethod.Fairness?
            var seen: Set<String> = []
            for argument in marker.arguments?.as(LabeledExprListSyntax.self) ?? [] {
                let key = argument.label?.text ?? ""
                guard ["", "label", "fairness"].contains(key), seen.insert(key).inserted else {
                    throw SourceParseDiagnostic(message: "Give @Process one formal name, one display label and one fairness.",
                        source: argument)
                }
                if key == "fairness" {
                    fairness = try processFairness(argument.expression)
                    continue
                }
                if argument.expression.is(NilLiteralExprSyntax.self) { continue }
                guard let literal = argument.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue, !literal.isEmpty else {
                    throw SourceParseDiagnostic(message: "Use a nonempty string literal for the process name or label.", source: argument)
                }
                if key == "label" { displayLabel = literal } else { name = literal }
            }
            let parameter = try parameters.first.map { id in
                guard let domain = id.domain else {
                    throw SourceParseDiagnostic(message: "Declare the process population with @In on its ID.", source: id.syntax)
                }
                return Parameter(label: "process", name: id.name, type: id.type, domain: domain, syntax: id.syntax)
            }
            // A single process has no members to be fair to one by one; only a family lowers this to a `fair process`.
            if fairness != nil, parameter == nil {
                throw SourceParseDiagnostic(message: "Only a process family takes fairness: give its ID an @In population. "
                    + "For one process, write `@Fairness` with `.weak(.next)`.", source: marker)
            }
            let names = ProcessFlow.stepNames(in: body.statements)
            guard !names.isEmpty else {
                throw SourceParseDiagnostic(message: "A process needs at least one awaited step.", source: body)
            }
            result = ProcessMethod(function: method, name: name, parameter: parameter, names: names, displayLabel: displayLabel,
                fairness: fairness)
        }
        return result
    }

    /// `.weak` or `.strong`, either with `excluding: [Position.turn, ...]`. The written form is kept for the parser, which
    /// knows the process's turns.
    private static func processFairness(_ expression: ExprSyntax) throws -> ProcessMethod.Fairness {
        let usage = "Process fairness is `.weak` or `.strong`, or `.weak(excluding: [Position.turn])` to leave out turns."
        if let kind = expression.as(MemberAccessExprSyntax.self), kind.base == nil, kind.declName.argumentNames == nil,
           ["weak", "strong"].contains(kind.declName.baseName.text) {
            return .init(strong: kind.declName.baseName.text == "strong", excluded: [])
        }
        guard let call = expression.as(FunctionCallExprSyntax.self),
              let kind = call.calledExpression.as(MemberAccessExprSyntax.self), kind.base == nil,
              kind.declName.argumentNames == nil, ["weak", "strong"].contains(kind.declName.baseName.text),
              call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
              call.arguments.count == 1, let argument = call.arguments.first, argument.label?.text == "excluding",
              let list = argument.expression.as(ArrayExprSyntax.self), !list.elements.isEmpty else {
            throw SourceParseDiagnostic(message: usage, source: expression)
        }
        var excluded: [MemberAccessExprSyntax] = []
        for element in list.elements {
            guard let turn = element.expression.as(MemberAccessExprSyntax.self), turn.declName.argumentNames == nil,
                  turn.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "Position" else {
                throw SourceParseDiagnostic(message: "Name an excluded turn by its position, as in `Position.outside`.",
                    source: element)
            }
            excluded.append(turn)
        }
        return .init(strong: kind.declName.baseName.text == "strong", excluded: excluded)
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
