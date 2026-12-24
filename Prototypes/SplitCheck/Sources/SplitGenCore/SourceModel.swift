import SwiftParser
import SwiftSyntax

/// One Swift file of a system, as read from disk.
public struct SourceFile: Sendable {
    public let name: String
    public let text: String

    public init(name: String, text: String) {
        self.name = name
        self.text = text
    }
}

/// A file parsed once, with the converter that turns positions into `file:line`.
struct ParsedFile {
    let name: String
    let tree: SourceFileSyntax
    let converter: SourceLocationConverter

    init(_ source: SourceFile) {
        name = source.name
        tree = Parser.parse(source: source.text)
        converter = SourceLocationConverter(fileName: source.name, tree: tree)
    }

    func line(_ node: some SyntaxProtocol) -> Int {
        converter.location(for: node.positionAfterSkippingLeadingTrivia).line
    }

    func site(_ node: some SyntaxProtocol) -> String {
        "\(name):\(line(node))"
    }

    var imports: [String] {
        tree.statements.compactMap { $0.item.as(ImportDeclSyntax.self)?.trimmedDescription }
    }
}

/// A member model held by another model: `@Owned var x = X()` or `@Linked(capacity: c) var x = X()`.
struct Member {
    enum Kind { case owned, linked }
    let name: String
    let kind: Kind
    let typeName: String?
    let initializer: ExprSyntax?
    let capacity: Int
    let decl: VariableDeclSyntax
}

/// What a method is to the model.
enum MethodRole: Equatable {
    case action
    case step
    case process
    case handler(member: String)
    case helper
}

/// One `@TLAModel` struct, with its declarations sorted by kind.
final class Model {
    let name: String
    let decl: StructDeclSyntax
    let file: ParsedFile
    /// Stored state: `private(set) var` without a member attribute, in source order.
    var fields: [String] = []
    var fieldDecls: [String: VariableDeclSyntax] = [:]
    /// Configuration: plain `let` fields. Always kept.
    var configLets: Set<String> = []
    var members: [String: Member] = [:]
    var memberOrder: [String] = []
    var methods: [String: FunctionDeclSyntax] = [:]
    var methodRoles: [String: MethodRole] = [:]
    /// Computed properties that are not claims: helpers.
    var computed: [String: VariableDeclSyntax] = [:]
    var claims: [VariableDeclSyntax] = []
    var outputsEnum: String?
    var handlers: [String: FunctionDeclSyntax] = [:]
    /// Names declared `private` (not `private(set)`): unreadable from outside the model.
    var privateNames: Set<String> = []

    init(decl: StructDeclSyntax, file: ParsedFile) {
        self.name = decl.name.text
        self.decl = decl
        self.file = file
        read()
    }

    var isField: (String) -> Bool { { [fieldDecls, configLets, members] name in
        fieldDecls[name] != nil || configLets.contains(name) || members[name]?.kind == .owned
    } }

    /// Every type name this model mentions.
    var mentionedTypeNames: Set<String> {
        Set(decl.memberBlock.tokens(viewMode: .sourceAccurate).filter {
            if case .identifier = $0.tokenKind { return true }
            return false
        }.map(\.text))
    }

    private func read() {
        for item in decl.memberBlock.members {
            if let enumDecl = item.decl.as(EnumDeclSyntax.self), enumDecl.attributes.has("Outputs") {
                outputsEnum = enumDecl.name.text
            } else if let variable = item.decl.as(VariableDeclSyntax.self) {
                readVariable(variable)
            } else if let function = item.decl.as(FunctionDeclSyntax.self) {
                readFunction(function)
            }
        }
    }

    private func readVariable(_ variable: VariableDeclSyntax) {
        guard let binding = variable.bindings.first,
              let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text else { return }
        if variable.modifiers.contains(where: { $0.name.text == "private" && $0.detail == nil }) {
            privateNames.insert(name)
        }
        if variable.attributes.contains(where: { claimAttributes.contains($0.attributeName ?? "") }) {
            claims.append(variable)
            return
        }
        let owned = variable.attributes.has("Owned")
        if owned || variable.attributes.has("Linked") {
            let initializer = binding.initializer?.value
            var typeName = binding.typeAnnotation?.type.as(IdentifierTypeSyntax.self)?.name.text
            if typeName == nil, let call = initializer?.as(FunctionCallExprSyntax.self) {
                typeName = call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text
            }
            var capacity = 1
            if let arguments = variable.attributes.attribute("Linked")?.arguments?.as(LabeledExprListSyntax.self),
               let argument = arguments.first(where: { $0.label?.text == "capacity" }),
               let value = Int(argument.expression.trimmedDescription) {
                capacity = value
            }
            members[name] = Member(name: name, kind: owned ? .owned : .linked, typeName: typeName,
                                   initializer: initializer, capacity: capacity, decl: variable)
            memberOrder.append(name)
            return
        }
        if binding.accessorBlock != nil {
            computed[name] = variable
            return
        }
        if variable.bindingSpecifier.text == "let" {
            configLets.insert(name)
        } else if !variable.modifiers.contains(where: { $0.name.text == "static" }) {
            fields.append(name)
            fieldDecls[name] = variable
        }
    }

    private func readFunction(_ function: FunctionDeclSyntax) {
        let name = function.name.text
        if function.modifiers.contains(where: { $0.name.text == "private" }) { privateNames.insert(name) }
        methods[name] = function
        if function.attributes.has("Action") {
            methodRoles[name] = .action
        } else if function.attributes.has("Step") {
            methodRoles[name] = .step
        } else if function.attributes.has("Process") {
            methodRoles[name] = .process
        } else if let outputs = function.attributes.attribute("Outputs"),
                  let member = outputs.arguments?.as(LabeledExprListSyntax.self)?.first?.expression
                    .as(KeyPathExprSyntax.self)?.components.last?.component.as(KeyPathPropertyComponentSyntax.self)?
                    .declName.baseName.text {
            let memberName = member.hasPrefix("$") ? String(member.dropFirst()) : member
            methodRoles[name] = .handler(member: memberName)
            handlers[memberName] = function
        } else {
            methodRoles[name] = .helper
        }
    }
}

let claimAttributes: Set<String> = [
    "Invariant", "Reachable", "Eventually", "AlwaysEventually", "EventuallyAlways", "LeadsTo", "Temporal",
    "Constraint", "ActionConstraint", "Assumption", "StateView", "Symmetry", "Refinement"
]

extension AttributeListSyntax.Element {
    var attributeName: String? {
        self.as(AttributeSyntax.self)?.attributeName.trimmedDescription
    }
}

extension AttributeListSyntax {
    func has(_ name: String) -> Bool { attribute(name) != nil }

    /// Without every attribute of that name; the first one left takes the leading trivia of the list.
    func removing(_ name: String) -> AttributeListSyntax {
        let trivia = first?.leadingTrivia ?? []
        var kept = Array(filter { $0.attributeName != name })
        if let head = kept.first, let index = kept.indices.first {
            kept[index] = head.with(\.leadingTrivia, trivia)
        }
        return AttributeListSyntax(kept)
    }

    /// With `@name ` in front.
    func adding(_ name: String) -> AttributeListSyntax {
        let trivia = first?.leadingTrivia ?? []
        let attribute = AttributeSyntax(attributeName: IdentifierTypeSyntax(name: .identifier(name)))
            .with(\.leadingTrivia, trivia).with(\.trailingTrivia, .space)
        var rest = Array(self)
        if let head = rest.first { rest[0] = head.with(\.leadingTrivia, []) }
        return AttributeListSyntax([.attribute(attribute)] + rest)
    }

    func attribute(_ name: String) -> AttributeSyntax? {
        for element in self {
            if let attribute = element.as(AttributeSyntax.self), attribute.attributeName.trimmedDescription == name {
                return attribute
            }
        }
        return nil
    }
}

extension FunctionDeclSyntax {
    var parameterNames: [String] {
        signature.parameterClause.parameters.map { ($0.secondName ?? $0.firstName).text }
    }

    var isMutating: Bool { modifiers.contains { $0.name.text == "mutating" } }
    var isThrowing: Bool { signature.effectSpecifiers?.throwsClause != nil }
}

/// Every `@TLAModel` struct in the files, in source order.
func readModels(_ files: [ParsedFile]) -> [Model] {
    var models: [Model] = []
    for file in files {
        for item in file.tree.statements {
            if let structDecl = item.item.as(StructDeclSyntax.self), structDecl.attributes.has("TLAModel") {
                models.append(Model(decl: structDecl, file: file))
            }
        }
    }
    return models
}
