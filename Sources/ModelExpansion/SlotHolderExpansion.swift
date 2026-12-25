import SwiftTLA
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftTLACompilerSupport

/// A model whose members are of its type parameters, `struct Driver<Model: LinkedModel>`, written straight on the
/// author's struct as the one model protocol (`_LinkedModel`, `_LinkedComposable`): no machine and no second state
/// type. Each step is the author's method, run in place; a member's turns are its own `_turns`/`_take`. The checker
/// composes it as it composes linked holders.
///
/// It takes what the runtime's driver needs and refuses the rest at the authored line: `@Owned` members of a type
/// parameter, stored fields, `@Action` inputs, and one `@Process` that loops over its `@Step`s,
/// `while true { try await deliver() }`. The members say nothing to it yet.
struct SlotHolder {
    struct Field {
        let name: String
        let type: String
    }

    struct Action {
        let name: String
        /// Each parameter's argument label (nil for `_`) and type, as written.
        let parameters: [(label: String?, type: String)]
    }

    let slots: [String]
    let members: [Field]
    let fields: [Field]
    let actions: [Action]
    let steps: [String]

    /// The parameters of `model` that stand for a member's model: `<Model: LinkedModel>`.
    static func slots(of model: StructDeclSyntax) -> [String] {
        model.genericParameterClause?.parameters.compactMap { parameter in
            parameter.inheritedType?.trimmedDescription.split(separator: ".").last == "LinkedModel"
                ? parameter.name.text : nil
        } ?? []
    }

    init?(_ model: StructDeclSyntax) throws {
        slots = Self.slots(of: model)
        guard !slots.isEmpty else { return nil }
        func attribute(_ name: String, on attributes: AttributeListSyntax) -> Bool {
            attributes.contains { $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription == name }
        }
        func refuse(_ node: some SyntaxProtocol, _ message: String) -> SourceParseDiagnostic {
            SourceParseDiagnostic(message: message + " A model with a member of a type parameter takes `@Owned` "
                + "members of its type parameters, stored fields, `@Action` methods and one `@Process` that loops over its "
                + "`@Step` methods.", source: Syntax(node))
        }
        var members: [Field] = [], fields: [Field] = [], actions: [Action] = [], steps: [String] = []
        var stepMethods: Set<String> = []
        for item in model.memberBlock.members {
            if let variable = item.decl.as(VariableDeclSyntax.self) {
                if variable.modifiers.contains(where: { $0.name.text == "static" }) { continue }
                guard variable.bindings.count == 1, let binding = variable.bindings.first,
                      let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text else {
                    throw refuse(variable, "Declare one stored property at a time.")
                }
                if binding.accessorBlock != nil { continue }
                guard let type = binding.typeAnnotation?.type.trimmedDescription else {
                    throw refuse(binding, "Give `\(name)` its type.")
                }
                if attribute("Owned", on: variable.attributes) {
                    guard slots.contains(type), binding.initializer == nil else {
                        throw refuse(binding, "`\(name)` is a member of a type parameter, `@Owned private(set) var \(name): \(slots[0])`.")
                    }
                    members.append(Field(name: name, type: type))
                } else {
                    guard variable.attributes.isEmpty else { throw refuse(variable, "`\(name)` takes no attribute here.") }
                    fields.append(Field(name: name, type: type))
                }
            } else if let function = item.decl.as(FunctionDeclSyntax.self) {
                let name = function.name.text
                if attribute("Action", on: function.attributes) {
                    actions.append(Action(name: name, parameters: function.signature.parameterClause.parameters.map {
                        ($0.firstName.tokenKind == .wildcard ? nil : $0.firstName.text, $0.type.trimmedDescription)
                    }))
                } else if attribute("Step", on: function.attributes) {
                    guard function.signature.parameterClause.parameters.isEmpty,
                          function.signature.returnClause == nil else {
                        throw refuse(function.name, "A step takes nothing and returns nothing.")
                    }
                    stepMethods.insert(name)
                } else if attribute("Process", on: function.attributes) {
                    guard steps.isEmpty, function.modifiers.contains(where: { $0.name.text == "static" }),
                          let body = function.body, body.statements.count == 1,
                          let loop = body.statements.first?.item.as(WhileStmtSyntax.self),
                          loop.conditions.trimmedDescription == "true" else {
                        throw refuse(function, "Write one static `@Process` whose body is `while true { ... }`.")
                    }
                    for statement in loop.body.statements {
                        guard let tried = statement.item.as(TryExprSyntax.self),
                              let awaited = tried.expression.as(AwaitExprSyntax.self),
                              let call = awaited.expression.as(FunctionCallExprSyntax.self), call.arguments.isEmpty,
                              let step = call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text else {
                            throw refuse(statement, "Each line of the loop is `try await step()`.")
                        }
                        steps.append(step)
                    }
                    guard !steps.isEmpty else { throw refuse(loop, "The loop takes at least one step.") }
                }
            }
        }
        guard !members.isEmpty else { throw refuse(model.name, "Hold a member of `\(slots[0])`.") }
        if let missing = steps.first(where: { !stepMethods.contains($0) }) {
            throw refuse(model.name, "`\(missing)` is not a `@Step` method of the model.")
        }
        self.members = members
        self.fields = fields
        self.actions = actions
        self.steps = steps
    }

    /// The slot type of `type` when it is a slot's input, `Model._Input`: its key and formal value are the member's.
    private func slotInput(_ type: String) -> String? {
        slots.first { type == "\($0)._Input" }
    }

    private func key(_ value: String, type: String) -> String {
        if let slot = slotInput(type) { return "\(slot)._linkedKey(\(value))" }
        if type.hasPrefix("["), type.hasSuffix("]"), let slot = slotInput(String(type.dropFirst().dropLast())) {
            return "Swift.AnyHashable(\(value).map(\(slot)._linkedKey))"
        }
        return "Swift.AnyHashable(\(value))"
    }

    private func formal(_ value: String, type: String) -> String {
        if let slot = slotInput(type) { return "\(slot)._linkedFormal(\(value))" }
        if type.hasPrefix("["), type.hasSuffix("]"), let slot = slotInput(String(type.dropFirst().dropLast())) {
            return "SwiftTLA.TLAValue.tuple(\(value).map(\(slot)._linkedFormal))"
        }
        return "SwiftTLA.TLAValue.string(Swift.String(describing: \(value)))"
    }

    var declarations: [DeclSyntax] {
        let several = steps.count > 1
        let initializer = """
            init(\(members.map { "\($0.name): \($0.type)" }.joined(separator: ", "))) {
                \(members.map { "self.\($0.name) = \($0.name)" }.joined(separator: "\n"))
            }
            """
        let inputs = actions.map { action in
            action.parameters.isEmpty ? "case \(action.name)"
                : "case \(action.name)(\(action.parameters.map(\.type).joined(separator: ", ")))"
        }
        let turns = ["case own(Swift.Int)"] + members.map { "case \($0.name)(\($0.type)._Turn)" }
        let stepOverloads = Set(steps).sorted().map {
            "private static func \($0)() async throws { SwiftTLA._unavailableProcessCall() }"
        }
        let takeOutputs = members.map {
            """
            private mutating func _swiftTLATakeOutputs_\($0.name)() {
                precondition(_\($0.name)._said.isEmpty, "A member of a type parameter says nothing to its holder yet.")
            }
            """
        }
        let visits = ["try _visit(.own(\(several ? "_swiftTLAAt" : "0")))"] + members.map {
            "try _\($0.name)._turns { (_turn: \($0.type)._Turn) throws(_E) in try _visit(.\($0.name)(_turn)) }"
        }
        let ownSteps = steps.enumerated().map { "case \($0.offset): try self.\($0.element)()" } + ["default: return false"]
        let memberTakes = members.map {
            """
            case .\($0.name)(let _turn):
                guard _\($0.name)._take(_turn) else { return false }
                _swiftTLATakeOutputs_\($0.name)()
                return true
            """
        }
        func arguments(_ action: SlotHolder.Action) -> (bind: String, pass: String, values: [String]) {
            let values = action.parameters.indices.map { "_p\($0)" }
            guard !values.isEmpty else { return ("", "", []) }
            let bind = "(" + values.map { "let \($0)" }.joined(separator: ", ") + ")"
            let pass = zip(action.parameters, values).map { parameter, value in parameter.label.map { "\($0): \(value)" } ?? value }
            return (bind, pass.joined(separator: ", "), values)
        }
        let applies = actions.map { action in
            let (bind, pass, _) = arguments(action)
            return "case .\(action.name)\(bind): return SwiftTLA._stepInPlace { try self.\(action.name)(\(pass)); return true } ?? false"
        }
        let inputKeys = actions.map { action in
            let (bind, _, values) = arguments(action)
            let keys = ["Swift.AnyHashable(\"\(action.name)\")"] + zip(action.parameters, values).map { key($0.1, type: $0.0.type) }
            return "case .\(action.name)\(bind): Swift.AnyHashable([\(keys.joined(separator: ", "))])"
        }
        let inputFormals = actions.map { action in
            let (bind, _, values) = arguments(action)
            let formals = zip(action.parameters, values).map { formal($0.1, type: $0.0.type) }
            return "case .\(action.name)\(bind): SwiftTLA.TLAValue.tuple([SwiftTLA.TLAValue.string(\"\(action.name)\")"
                + formals.map { ", " + $0 }.joined() + "])"
        }
        let inputNames = actions.map { "case .\($0.name): \"\($0.name)\"" }
        let turnNames = ["case .own(let _at): [\(steps.map { "\"\($0)\"" }.joined(separator: ", "))][_at]"]
            + members.map { "case .\($0.name)(let _turn): \($0.type)._linkedName(_turn)" }
        let stateKeys = (several ? ["Swift.AnyHashable(_swiftTLAAt)"] : [])
            + fields.map { key($0.name, type: $0.type) } + members.map { "_\($0.name)._linkedKey" }
        let stateFormals = (several ? ["SwiftTLA.TLAValue.int(_swiftTLAAt)"] : [])
            + fields.map { formal($0.name, type: $0.type) } + members.map { "_\($0.name)._linkedFormal" }
        let source = """
            \(initializer)
            \(several ? "/// The step of the loop the process takes next.\nprivate var _swiftTLAAt = 0" : "")
            \(stepOverloads.joined(separator: "\n"))
            \(takeOutputs.joined(separator: "\n"))
            @_documentation(visibility: internal)
            enum _Input: Swift.Sendable {
                \(inputs.joined(separator: "\n"))
            }
            @_documentation(visibility: internal)
            enum _Turn: Swift.Equatable, Swift.Sendable {
                \(turns.joined(separator: "\n"))
            }
            @_documentation(visibility: internal)
            typealias _Said = Swift.Never
            @_documentation(visibility: internal)
            typealias _Action = _Input
            @_documentation(visibility: internal)
            typealias _Output = Swift.Never
            @_documentation(visibility: internal)
            var _said: [Swift.Never] {
                get { [] }
                // The model says nothing.
                set {}
            }
            @_documentation(visibility: internal)
            static var _strong: Swift.Bool { false }
            /// As for every model of owned members, the gate's reading takes an input only once no member's turn can
            /// run (`~ENABLED` in the export).
            @_documentation(visibility: internal)
            static var _inputsWaitForIdle: Swift.Bool { true }
            @_documentation(visibility: internal)
            static func _sends(_ _turn: _Turn) -> SwiftTLA.LinkSlots { .none }
            @_documentation(visibility: internal)
            static func _sends(_ _input: _Input) -> SwiftTLA.LinkSlots { .none }
            @_documentation(visibility: internal)
            static func _port(_ _said: Swift.Never) -> Swift.Int {}
            @_documentation(visibility: internal)
            func _turns<_E: Swift.Error>(_ _visit: (_Turn) throws(_E) -> Swift.Void) throws(_E) {
                \(visits.joined(separator: "\n"))
            }
            @_documentation(visibility: internal)
            mutating func _take(_ _turn: _Turn) -> Swift.Bool {
                switch _turn {
                case .own(let _at):
                    \(several ? "guard _at == _swiftTLAAt else { return false }" : "")
                    let _ran = SwiftTLA._stepInPlace {
                        switch _at {
                        \(ownSteps.joined(separator: "\n"))
                        }
                        return true
                    } ?? false
                    \(several ? "if _ran { _swiftTLAAt = (_at + 1) % \(steps.count) }" : "")
                    return _ran
                \(memberTakes.joined(separator: "\n"))
                }
            }
            @_documentation(visibility: internal)
            mutating func _apply(_ _input: _Input) -> Swift.Bool {
                switch _input {
                \(applies.joined(separator: "\n"))
                }
            }
            @_documentation(visibility: internal)
            var _linkedKey: Swift.AnyHashable { Swift.AnyHashable([\(stateKeys.joined(separator: ", "))]) }
            @_documentation(visibility: internal)
            var _linkedFormal: SwiftTLA.TLAValue { SwiftTLA.TLAValue.tuple([\(stateFormals.joined(separator: ", "))]) }
            @_documentation(visibility: internal)
            static func _linkedKey(_ _input: _Input) -> Swift.AnyHashable {
                switch _input {
                \(inputKeys.joined(separator: "\n"))
                }
            }
            @_documentation(visibility: internal)
            static func _linkedFormal(_ _input: _Input) -> SwiftTLA.TLAValue {
                switch _input {
                \(inputFormals.joined(separator: "\n"))
                }
            }
            @_documentation(visibility: internal)
            static func _linkedName(_ _input: _Input) -> Swift.String {
                switch _input {
                \(inputNames.joined(separator: "\n"))
                }
            }
            @_documentation(visibility: internal)
            static func _linkedName(_ _turn: _Turn) -> Swift.String {
                switch _turn {
                \(turnNames.joined(separator: "\n"))
                }
            }
            @_documentation(visibility: internal)
            func _compose(_ _wiring: inout SwiftTLA._LinkWiring<Self>) {}
            @_documentation(visibility: internal)
            static func _linkedInput(_ _action: _Input) -> _Input { _action }
            @_documentation(visibility: internal)
            static func _linkedOutput(_ _said: Swift.Never) -> Swift.Never? {}
            @_documentation(visibility: internal)
            static func _linkedOutputFormal(_ _output: Swift.Never) -> SwiftTLA.TLAValue {}
            """
        return SourceFileSyntax(stringLiteral: source).statements.compactMap { $0.item.as(DeclSyntax.self) }
    }
}
