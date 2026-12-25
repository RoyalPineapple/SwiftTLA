import SwiftTLA
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftTLACompilerSupport
import enum SwiftTLAGateCore.Gate
import struct SwiftTLACompiler.StructModelSyntax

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
    /// Each `@Process`'s loop, its steps in order.
    let processes: [[String]]
    /// The members whose turns the model runs itself (`Gate.drivenMembers`); the library runs the others'.
    let driven: Set<String>
    /// The `@Service` properties' gateways and what they answer in a check (`StructModelSyntax.serviceDeclarations`).
    let services: String
    /// Every step of every loop, numbered across the processes: `_Turn.own`'s value.
    var steps: [String] { processes.flatMap { $0 } }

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
                + "members of its type parameters, stored fields, `@Action` methods and static `@Process` loops over its "
                + "`@Step` methods.", source: Syntax(node))
        }
        var members: [Field] = [], fields: [Field] = [], actions: [Action] = [], processes: [[String]] = []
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
                if attribute("Service", on: variable.attributes) { continue }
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
                    guard function.modifiers.contains(where: { $0.name.text == "static" }),
                          let body = function.body, body.statements.count == 1,
                          let loop = body.statements.first?.item.as(WhileStmtSyntax.self),
                          loop.conditions.trimmedDescription == "true" else {
                        throw refuse(function, "Write each `@Process` as a static loop, `while true { ... }`.")
                    }
                    var steps: [String] = []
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
                    processes.append(steps)
                }
            }
        }
        guard !members.isEmpty else { throw refuse(model.name, "Hold a member of `\(slots[0])`.") }
        if let missing = processes.joined().first(where: { !stepMethods.contains($0) }) {
            throw refuse(model.name, "`\(missing)` is not a `@Step` method of the model.")
        }
        self.members = members
        self.fields = fields
        self.actions = actions
        self.processes = processes
        driven = Gate.drivenMembers(of: model).intersection(members.map(\.name))
        // A slot holder's `Services` are its own: a member of a type parameter asks for nothing yet.
        services = StructModelSyntax.serviceDeclarations(of: model, access: "", holdsMembers: false)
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
        // A loop of more than one step keeps where it is; `_swiftTLAAt<p>` for process `p`.
        let starts = processes.indices.map { processes[..<$0].reduce(0) { $0 + $1.count } }
        func at(_ process: Int) -> String? { processes[process].count > 1 ? "_swiftTLAAt\(process)" : nil }
        let free = members.filter { !driven.contains($0.name) }
        let initializer = """
            init(\(members.map { "\($0.name): \($0.type)" }.joined(separator: ", "))) {
                \(members.map { "self.\($0.name) = \($0.name)" }.joined(separator: "\n"))
            }
            """
        let inputs = actions.map { action in
            action.parameters.isEmpty ? "case \(action.name)"
                : "case \(action.name)(\(action.parameters.map(\.type).joined(separator: ", ")))"
        }
        let turns = ["case own(Swift.Int)"] + free.map { "case \($0.name)(\($0.type)._Turn)" }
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
        let visits = processes.indices.map { "try _visit(.own(\(starts[$0])\(at($0).map { " + " + $0 } ?? "")))" } + free.map {
            "try _\($0.name)._turns { (_turn: \($0.type)._Turn) throws(_E) in try _visit(.\($0.name)(_turn)) }"
        }
        let ownSteps = processes.indices.flatMap { process in
            processes[process].enumerated().map { index, step in
                let turn = starts[process] + index
                guard let at = at(process) else {
                    return "case \(turn): return SwiftTLA._stepInPlace { try SwiftTLA._pickInPlace { try self.\(step)() }; return true } ?? false"
                }
                return """
                    case \(turn):
                        guard \(at) == \(index) else { return false }
                        guard SwiftTLA._stepInPlace({ try SwiftTLA._pickInPlace { try self.\(step)() }; return true }) == true else { return false }
                        \(at) = \((index + 1) % processes[process].count)
                        return true
                    """
            }
        } + ["default: return false"]
        let memberTakes = free.map {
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
            let call = "try SwiftTLA._pickInPlace { try self.\(action.name)(\(pass)) }"
            return "case .\(action.name)\(bind): return SwiftTLA._stepInPlace { \(call); return true } ?? false"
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
            + free.map { "case .\($0.name)(let _turn): \($0.type)._linkedName(_turn)" }
        let stateKeys = processes.indices.compactMap(at).map { "Swift.AnyHashable(\($0))" }
            + fields.map { key($0.name, type: $0.type) } + members.map { "_\($0.name)._linkedKey" }
        let stateFormals = processes.indices.compactMap(at).map { "SwiftTLA.TLAValue.int(\($0))" }
            + fields.map { formal($0.name, type: $0.type) } + members.map { "_\($0.name)._linkedFormal" }
        // A member the library runs holds back the model's inputs while its turn can run (`~ENABLED` in the export). A
        // member the model drives with `run` has no turns of its own, and the model's own turns hold nothing back.
        let holdsActions = free.isEmpty ? "" : """
            @_documentation(visibility: internal)
            static func _holdsActions(_ _turn: _Turn) -> Swift.Bool { if case .own = _turn { false } else { true } }
            """
        let source = """
            \(initializer)
            \(services)
            \(processes.indices.compactMap(at).map { "/// The step its loop takes next.\nprivate var \($0) = 0" }.joined(separator: "\n"))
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
            \(holdsActions)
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
                case .own(let _turn):
                    switch _turn {
                    \(ownSteps.joined(separator: "\n"))
                    }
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
