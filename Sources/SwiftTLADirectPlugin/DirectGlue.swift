import SwiftSyntax

/// What `@DirectlyChecked` writes for one struct, read from the struct's own members.
struct DirectGlue {
    struct Parameter {
        /// The parameter as the authored function declares it, without attributes or a default value.
        let declaration: String
        /// The label a call writes, or `nil` for `_`.
        let label: String?
        let name: String
        let type: String
        /// The values an action tries for the parameter, as an expression inside a method of the model.
        let values: String

        init(_ syntax: FunctionParameterSyntax) {
            let stated = DirectGlue.attribute("In", syntax.attributes)?.arguments?.as(LabeledExprListSyntax.self)?.first?.expression
            if let stated {
                let written = stated.trimmedDescription
                values = stated.is(KeyPathExprSyntax.self) ? "Array(self[keyPath: \(written)])" : "Array(\(written))"
            } else if syntax.type.trimmedDescription == "Bool" {
                values = "[false, true]"
            } else {
                values = "Array(\(syntax.type.trimmedDescription).allCases)"
            }
            let first = syntax.firstName.text
            name = (syntax.secondName ?? syntax.firstName).text
            label = first == "_" ? nil : first
            type = syntax.type.trimmedDescription
            declaration = "\(first)\(syntax.secondName.map { " \($0.text)" } ?? ""): \(type)"
        }

        func argument(_ value: String) -> String { label.map { "\($0): \(value)" } ?? value }
    }

    struct Method {
        let name: String
        let parameters: [Parameter]
        let result: String?
        let throwing: Bool

        init(_ function: FunctionDeclSyntax) {
            name = function.name.text
            parameters = function.signature.parameterClause.parameters.map(Parameter.init)
            let written = function.signature.returnClause?.type.trimmedDescription
            result = written == "Void" || written == "()" ? nil : written
            throwing = function.signature.effectSpecifiers?.throwsClause != nil
        }

        /// The value a `Progress` result completes with, `""` for `Progress<Void>`, or `nil` for another result.
        var progressValue: String? {
            guard let result, result.hasPrefix("Progress<"), result.hasSuffix(">") else { return nil }
            let value = String(result.dropFirst("Progress<".count).dropLast())
            return value == "Void" || value == "()" ? "" : value
        }

        /// What an await of this turn gives the process function.
        var awaited: String? { progressValue.map { $0.isEmpty ? nil : $0 } ?? result }

        var declaredParameters: String { parameters.map { $0.declaration + ", " }.joined() }

        /// The arguments as one value for the library.
        var packed: String {
            switch parameters.count {
            case 0: ".none"
            case 1: "ProcessValue(\(parameters[0].name))"
            default: "ProcessValue([\(parameters.map { "ProcessValue(\($0.name))" }.joined(separator: ", "))])"
            }
        }

        /// A call of the authored method with the arguments unpacked from `arguments`.
        var callFromPacked: String {
            let values: [String] = switch parameters.count {
            case 0: []
            case 1: ["arguments.unwrapped()"]
            default: parameters.indices.map { "arguments.unwrapped(as: [ProcessValue].self)[\($0)].unwrapped()" }
            }
            let call = "\(name)(\(zip(parameters, values).map { $0.argument($1) }.joined(separator: ", ")))"
            return throwing ? "try \(call)" : call
        }
    }

    let process: (method: Method, population: String?)?
    let members: String

    static func has(_ marker: String, _ attributes: AttributeListSyntax) -> Bool {
        attribute(marker, attributes) != nil
    }

    static func attribute(_ marker: String, _ attributes: AttributeListSyntax) -> AttributeSyntax? {
        attributes.lazy.compactMap { $0.as(AttributeSyntax.self) }.first { $0.attributeName.trimmedDescription == marker }
    }

    private static func isStatic(_ function: FunctionDeclSyntax) -> Bool {
        function.modifiers.contains { $0.name.tokenKind == .keyword(.static) }
    }

    init(_ declaration: some DeclGroupSyntax, named model: String = "Self") throws {
        let functions = declaration.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
        let processes = functions.filter { Self.has("Process", $0.attributes) }
        let procedures = functions.filter { Self.has("Procedure", $0.attributes) }
        guard processes.count <= 1 else { throw GlueError("A directly checked model has one @Process for now.") }
        for function in processes + procedures {
            let effects = function.signature.effectSpecifiers
            guard Self.isStatic(function), effects?.asyncSpecifier != nil, effects?.throwsClause != nil else {
                throw GlueError("Write \(function.name.text) as a static async throws function. It only orders the turns.")
            }
        }
        let actions = functions.filter { Self.has("Action", $0.attributes) }.map(Method.init)
        let invariants = declaration.memberBlock.members.compactMap { $0.decl.as(VariableDeclSyntax.self) }
            .filter { Self.has("Invariant", $0.attributes) }
            .compactMap { $0.bindings.first?.pattern.as(IdentifierPatternSyntax.self)?.identifier.text }

        // A turn is a method of the model that a process function or a procedure awaits.
        let procedureNames = Set(procedures.map(\.name.text))
        let instanceMethods = Dictionary(
            functions.filter { !Self.isStatic($0) }.map { ($0.name.text, Method($0)) }, uniquingKeysWith: { first, _ in first }
        )
        var turns: [Method] = []
        for function in processes + procedures {
            guard let body = function.body else { continue }
            let finder = AwaitedCalls(viewMode: .sourceAccurate)
            finder.walk(body)
            for name in finder.names where !procedureNames.contains(name) {
                guard let method = instanceMethods[name] else {
                    throw GlueError("\(function.name.text) awaits \(name), which is not a method of this model or a @Procedure.")
                }
                if !turns.contains(where: { $0.name == name }) { turns.append(method) }
            }
        }

        var lines: [String] = []
        if let authored = processes.first {
            let method = Method(authored)
            guard method.parameters.count <= 1 else { throw GlueError("A process function takes the process and nothing else.") }
            let marker = Self.attribute("Process", authored.attributes)
            let population = marker?.arguments?.as(LabeledExprListSyntax.self)?.first?.expression.trimmedDescription
            guard (population == nil) == method.parameters.isEmpty else {
                throw GlueError("Write @Process(each:) on a process function with a parameter, and @Process on one without.")
            }
            process = (method, population)
            lines.append("static let turns: [String] = [\(turns.map { "\"\($0.name)\"" }.joined(separator: ", "))]")
            if let population, let parameter = method.parameters.first {
                lines.append("var processIDs: [\(parameter.type)] { Array(self[keyPath: \(population)]) }")
                lines.append("""
                static func run(_ process: \(parameter.type)) async throws { try await \(method.name)(\(parameter.argument("process"))) }
                """)
            } else {
                lines.append("var processIDs: [Int] { [0] }")
                lines.append("static func run(_ process: Int) async throws { try await \(method.name)() }")
            }
            lines.append(contentsOf: turns.enumerated().map(Self.awaitedMethod))
            lines.append(contentsOf: procedures.map { Self.callMethods(Method($0)) })
            lines.append(Self.turnDispatch(turns))
        } else {
            process = nil
        }
        let listed = actions.map { "DirectAction(\"\($0.name)\", parameterCount: \($0.parameters.count))" }
            + (process == nil ? [] : ["DirectAction(\"process\", parameterCount: 1)"])
        lines.append("static let actions: [DirectAction] = [\(listed.joined(separator: ", "))]")
        let checks = invariants.map { "DirectInvariant<\(model)>(\"\($0)\") { $0.\($0) }" }
        lines.append("static let invariants: [DirectInvariant<\(model)>] = [\(checks.joined(separator: ", "))]")
        // An action runs once for each value of each parameter. The label names the values.
        var cases = actions.enumerated().map { index, action -> String in
            let chosen = action.parameters.map { "let \($0.name) = try oneOf(\($0.values))" }
            let call = "\(action.name)(\(action.parameters.map { $0.argument($0.name) }.joined(separator: ", ")))"
            let label = action.parameters.isEmpty ? action.name
                : "\(action.name)(\(action.parameters.map { "\\(\($0.name))" }.joined(separator: ", ")))"
            return (["case \(index):"] + chosen + [action.throwing ? "try \(call)" : call, "return \"\(label)\""])
                .joined(separator: "\n")
        }
        cases.append(process == nil ? "default: preconditionFailure(\"The model has no action \\(index).\")" : "default: return try processStep()")
        lines.append("mutating func step(_ index: Int) throws -> String {\nswitch index {\n\(cases.joined(separator: "\n"))\n}\n}")
        members = lines.joined(separator: "\n")
    }

    /// The static method that an await of the turn calls. It gives the library the turn, its arguments and the
    /// place of the await, and takes the turn's result from it.
    private static func awaitedMethod(_ index: Int, _ turn: Method) -> String {
        let site = "ofTurn: \(index), arguments: \(turn.packed), line: line, column: column"
        if let awaited = turn.awaited {
            return """
            static func \(turn.name)(\(turn.declaredParameters)line: Int = #line, column: Int = #column) async throws -> \(awaited) {
            try await ProcessRun.result(\(site))
            }
            """
        }
        return """
        static func \(turn.name)(\(turn.declaredParameters)line: Int = #line, column: Int = #column) async throws {
        try await ProcessRun.completion(\(site))
        }
        """
    }

    /// The methods that a call of the procedure takes: one that notes the call and runs the authored body, and one
    /// for each way to give arguments as key paths into the state.
    private static func callMethods(_ procedure: Method) -> String {
        let parameters = procedure.parameters
        let types = parameters.map(\.type).joined(separator: ", ")
        let reference = parameters.isEmpty ? "Self.\(procedure.name)"
            : "Self.\(procedure.name)(\(parameters.map { "\($0.label ?? "_"):" }.joined()))"
        let names = parameters.map(\.name).joined(separator: ", ")
        var methods = ["""
        static func \(procedure.name)(\(procedure.declaredParameters)line: Int = #line, column: Int = #column) async throws {
        let body: (\(types)) async throws -> Void = \(reference)
        try await ProcessRun.call("\(procedure.name)", arguments: \(procedure.packed), line: line, column: column) {
        try await body(\(names))
        }
        }
        """]
        guard (1...3).contains(parameters.count) else { return methods[0] }
        for choice in 1..<(1 << parameters.count) {
            let read = parameters.indices.map { choice & (1 << $0) != 0 }
            let declared = zip(parameters, read).map { parameter, read in
                let label = parameter.label ?? "_"
                return read ? "\(label) \(parameter.name): any KeyPath<Self, \(parameter.type)> & Sendable, " : parameter.declaration + ", "
            }.joined()
            let passed = zip(parameters, read).map { parameter, read in
                parameter.argument(read ? "ProcessRun.read(\(parameter.name))" : parameter.name)
            }.joined(separator: ", ")
            methods.append("""
            static func \(procedure.name)(\(declared)line: Int = #line, column: Int = #column) async throws {
            try await \(procedure.name)(\(passed), line: line, column: column)
            }
            """)
        }
        return methods.joined(separator: "\n")
    }

    /// Runs the authored method of a turn on the model.
    private static func turnDispatch(_ turns: [Method]) -> String {
        let cases = turns.enumerated().map { index, turn -> String in
            let call = turn.callFromPacked
            if let value = turn.progressValue {
                let completed = value.isEmpty ? "case .completed: return .completed(.none)"
                    : "case .completed(let value): return .completed(ProcessValue(value))"
                return "case \(index):\nswitch \(call) {\ncase .pending: return .pending\n\(completed)\n}"
            }
            if turn.result != nil { return "case \(index): return .completed(ProcessValue(\(call)))" }
            return "case \(index): \(call); return .completed(.none)"
        }
        return """
        mutating func turn(_ index: Int, with arguments: ProcessValue) throws -> TurnOutcome {
        switch index {
        \(cases.joined(separator: "\n"))
        default: preconditionFailure("The model has no turn \\(index).")
        }
        }
        """
    }
}

/// The names of the functions that a body calls under `await`.
private final class AwaitedCalls: SyntaxVisitor {
    var names: [String] = []

    override func visit(_ node: AwaitExprSyntax) -> SyntaxVisitorContinueKind {
        var expression = node.expression
        if let attempt = expression.as(TryExprSyntax.self) { expression = attempt.expression }
        if let call = expression.as(FunctionCallExprSyntax.self), let callee = call.calledExpression.as(DeclReferenceExprSyntax.self) {
            names.append(callee.baseName.text)
        }
        return .visitChildren
    }
}
