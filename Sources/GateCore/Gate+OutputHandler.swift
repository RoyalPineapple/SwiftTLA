import SwiftSyntax
import struct SwiftTLACheckedModel.Name

extension Gate {
    package static func handlerMark(_ method: FunctionDeclSyntax) -> AttributeSyntax? {
        method.attributes.attribute(Vocabulary.outputs)
    }

    package static func isHeld(_ variable: VariableDeclSyntax) -> Bool {
        variable.attributes.has(Vocabulary.owned) || variable.attributes.has(Vocabulary.linked)
    }

    /// The handler can precede its member. Resolve it once all member declarations are available.
    struct HandlerTarget: Sendable {
        let role: MemberRole
        let identifier: TokenSyntax
        let copies: TypeSyntax?
        let constructed: Bool
        let receiver: String?
    }

    package struct OutputHandler: Sendable {
        package let handle: String
        let role: String
        let method: String
        let arms: [OutputGraphReader.Arm]
        package let dropped: [String]
        private let copies: Bool

        struct Bound {
            let declaration: FunctionDeclSyntax
            let dropped: [String]
            let output: FunctionParameterSyntax
            let speaker: FunctionParameterSyntax?
            let body: CodeBlockSyntax
        }

        // Bind to the folded declaration so that the handler body has its operators resolved.
        func bind(_ method: FunctionDeclSyntax) -> Bound? {
            let parameters = method.signature.parameterClause.parameters
            guard let first = parameters.first, let body = method.body else { return nil }
            return Bound(declaration: method, dropped: dropped, output: first, speaker: copies ? parameters.last : nil, body: body)
        }

        init(_ function: FunctionDeclSyntax, mark: AttributeSyntax, model: String,
             targets: [String: HandlerTarget], initializer: ModelInitializer?) throws(HeaderError) {
            let form = "@Outputs(of: \\.member) mutating func name(_ output: Member.Output)"
            guard let arguments = mark.argumentList, arguments.count == 1, let argument = arguments.first,
                  argument.label?.text == "of" else {
                throw HeaderError(message: "Write a handler as \(form). A linked member's capacity is on "
                    + "its mark: @Linked(capacity: 2).", source: mark)
            }
            guard let key = modelPropertyName(in: argument.expression, model: model) else {
                throw HeaderError(message: Self.memberForm, source: argument)
            }
            let name = Name.unescaped(key.text)
            let door = name.hasPrefix("$")
            handle = door ? String(name.dropFirst()) : name
            guard let target = targets[handle] else { throw HeaderError(message: Self.memberForm, source: argument) }
            guard target.role.isLinked == door else {
                throw HeaderError(message: target.role.isLinked
                    ? "'\(handle)' is @Linked: name it by its door, @Outputs(of: \\Self.$\(handle))."
                    : "'\(handle)' is @Owned: name it by its property, @Outputs(of: \\Self.\(handle)).", source: argument)
            }
            guard target.constructed || target.receiver != nil || initializer?.constructs(handle) == true else {
                throw HeaderError(message: "Handle the outputs of a member constructed by this model.", source: argument)
            }
            role = (door ? "$" : "") + target.identifier.text
            let parameters = function.signature.parameterClause.parameters
            if let copies = target.copies {
                guard parameters.count == 2, let from = parameters.last, from.firstName.text == "from",
                      memberIDArgument(in: from.type)?.trimmedDescription == copies.trimmedDescription else {
                    throw HeaderError(message: door
                        ? "A handler for linked copies takes an output and `from id: MemberID<\(copies.trimmedDescription)>`."
                        : "An `@Outputs(of:)` method of copies takes the output and the copy's id: "
                            + "`(_ output: Out, from id: MemberID<\(copies.trimmedDescription)>)`.",
                        source: function.signature)
                }
            }
            copies = target.copies != nil
            guard parameters.count == (copies ? 2 : 1),
                  function.signature.effectSpecifiers?.asyncSpecifier == nil, function.signature.returnClause == nil,
                  function.modifiers.contains(where: { $0.name.text == "mutating" }), function.body != nil else {
                throw HeaderError(message: target.copies == nil
                    ? "Write a handler as \(form): one parameter, the member's output, no result, not async."
                    : "A handler for copies is mutating and synchronous and returns no result.", source: function.signature)
            }
            method = function.name.text
            arms = OutputGraphReader.arms(of: function)
            // A partial pattern for the same name can consume some payloads.
            // Suppress a delivery only if the named case is wholly ignored.
            let handled = Set(arms.flatMap { ($0.cases ?? []).subtracting($0.dropped) })
            dropped = arms.flatMap(\.dropped).filter { !handled.contains($0) }.map(Name.unescaped)
            if let other = [Vocabulary.action, Vocabulary.process, Vocabulary.step].first(where: { function.attributes.has($0) }) {
                throw HeaderError(message: "A handler is not also @\(other): it runs when its member's output arrives.", source: function.attributes)
            }
            // An owned member's output arrives inside its step, after the member's writes. A linked member's waits in its
            // outbox, and a refusal leaves it there.
            if !door, let body = function.body, let refusal = Self.refusal(in: Syntax(body)) { throw refusal }
        }

        static let cannotRefuse = "An `@Outputs(of:)` method cannot say no to an owned member: the member has already "
            + "changed the model when it speaks, and Swift does not undo that. Test the condition in the step that calls the "
            + "member, before its first change."

        /// A way the method itself says no, read from its source so that the attached macro refuses it too: a `#when` or
        /// a `#oneOf` that can be empty. A refusal it reaches through a call into a member is the module gate's to find
        /// (`MemberReader.carry`): the macro sees one declaration.
        private static func refusal(in node: Syntax) -> HeaderError? {
            if node.is(ClosureExprSyntax.self) { return nil }
            if let macro = node.as(MacroExpansionExprSyntax.self) {
                switch macro.macroName.text {
                case Vocabulary.when: return HeaderError(message: cannotRefuse, source: macro)
                case Vocabulary.oneOf where !neverEmpty(macro.arguments.first?.expression):
                    return HeaderError(message: cannotRefuse, source: macro)
                default: break
                }
            }
            for child in node.children(viewMode: .sourceAccurate) {
                if let found = refusal(in: child) { return found }
            }
            return nil
        }

        /// A literal list or a range of integer literals, which always has a value to pick.
        private static func neverEmpty(_ values: ExprSyntax?) -> Bool {
            if let list = values?.as(ArrayExprSyntax.self) { return !list.elements.isEmpty }
            let parts: [ExprSyntax]
            if let infix = values?.as(InfixOperatorExprSyntax.self) {
                parts = [infix.leftOperand, infix.operator, infix.rightOperand]
            } else if let sequence = values?.as(SequenceExprSyntax.self) {
                parts = Array(sequence.elements)
            } else { return false }
            guard parts.count == 3, let lower = parts[0].as(IntegerLiteralExprSyntax.self).flatMap({ Int($0.literal.text) }),
                  let upper = parts[2].as(IntegerLiteralExprSyntax.self).flatMap({ Int($0.literal.text) }) else { return false }
            switch parts[1].trimmedDescription {
            case "...": return lower <= upper
            case "..<": return lower < upper
            default: return false
            }
        }

        private static let memberForm = "Name a member marked @Owned or @Linked with a key path to it: "
            + "@Outputs(of: \\Self.bell) for an owned member, @Outputs(of: \\Self.$chime) for a linked one."
    }
}

extension Gate.ModelHeader {
    package func copyType(of name: String) -> TypeSyntax? { members.targets[Name.unescaped(name)]?.copies }

    package var outputHandlers: [Int: Gate.OutputHandler] { members.handlers }
}
