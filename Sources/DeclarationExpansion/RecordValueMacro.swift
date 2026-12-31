import SwiftTLACompilerSupport
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros
import SwiftTLA

/// Only checked representations of stored payloads need equality and formal
/// conversion. A nested type captures its owner's model parameters without
/// declaring generic parameters of its own.
package struct ReceiverValueRequirements {
    package let projections: [String]
    let additionalProtocols: String

    // Swift forbids a protocol extension alias in the inherited type of 'some'.
    // Spell only the receiver projections already used for the conformance bounds.
    private final class AssociatedTypes: SyntaxRewriter {
        let parameters: [String]
        let payloads: Set<String>
        var values: Set<String> = []

        init(_ parameters: [String], payloads: Set<String>) {
            self.payloads = payloads
            self.parameters = parameters
            super.init(viewMode: .sourceAccurate)
        }

        override func visit(_ node: IdentifierTypeSyntax) -> TypeSyntax {
            if payloads.contains(node.name.trimmedDescription) { values.insert(node.name.trimmedDescription) }
            return super.visit(node)
        }

        override func visit(_ node: MemberTypeSyntax) -> TypeSyntax {
            guard node.genericArgumentClause == nil,
                  let root = node.baseType.as(IdentifierTypeSyntax.self), root.genericArgumentClause == nil,
                  parameters.contains(root.name.trimmedDescription),
                  ["Input", "Reply", "Output"].contains(node.name.text) else { return super.visit(node) }
            let role = node.name.text == "Output" ? "Output" : "Step" + node.name.text
            values.insert(root.name.trimmedDescription + "." + role)
            var member = node
            member.name = .identifier(role, leadingTrivia: node.name.leadingTrivia, trailingTrivia: node.name.trailingTrivia)
            return TypeSyntax(member)
        }
    }

    private let spellings: [String: String]

    func expressionType(_ type: String) -> String { spellings[type] ?? type }
    let clause: String

    init(_ declaration: some DeclGroupSyntax, context: some MacroExpansionContext) {
        self.init(declaration, owner: context.lexicalContext.first?.as(StructDeclSyntax.self))
    }

    package init(_ declaration: some DeclGroupSyntax, owner: StructDeclSyntax?) {
        let parameters = owner?.genericParameterClause?.parameters.compactMap { parameter -> String? in
            guard parameter.inheritedType?.trimmedDescription.split(separator: ".").last == "Model" else { return nil }
            return parameter.name.trimmedDescription
        } ?? []
        // Stored payloads need value witnesses only when checked. Running the
        // authored operation still works for a plain Sendable payload.
        let payloads = Set(owner?.genericParameterClause?.parameters.map { $0.name.trimmedDescription } ?? [])
            .subtracting(parameters)
        guard !parameters.isEmpty || !payloads.isEmpty else {
            spellings = [:]
            projections = []
            additionalProtocols = ""
            clause = ""
            return
        }
        let associated = AssociatedTypes(parameters, payloads: payloads)
        var types: [String: String] = [:]
        func read(_ type: TypeSyntax) {
            types[type.trimmedDescription] = associated.rewrite(type).trimmedDescription
        }
        for item in declaration.memberBlock.members {
            if let property = item.decl.as(VariableDeclSyntax.self) {
                for binding in property.bindings where binding.accessorBlock == nil {
                    if let type = binding.typeAnnotation?.type { read(type) }
                }
            } else if let cases = item.decl.as(EnumCaseDeclSyntax.self) {
                for element in cases.elements {
                    for parameter in element.parameterClause?.parameters ?? [] { read(parameter.type) }
                }
            }
        }
        spellings = types
        let values = associated.values
        projections = values.sorted()
        // Swift requires every inherited protocol on a conditional conformance.
        let inherited = SourceDeclarationTypes.inheritedTypeNames(in: declaration.inheritanceClause)
        var protocols: [String] = []
        if !values.isEmpty {
            if declaration.is(StructDeclSyntax.self) { protocols += ["SwiftTLA.FormalRecordValue", "SwiftTLA.TLAValueType"] }
            protocols += ["SwiftTLA.TLAValueConvertible", "SwiftTLA.TypedExpression", "SwiftTLA.StateExprConvertible"]
            if !inherited.contains("Hashable") {
                protocols += ["Swift.Hashable", "Swift.Equatable"]
            }
        }
        additionalProtocols = protocols.map { ", " + $0 }.joined()
        clause = values.isEmpty ? "" : " where " + projections.map {
            "\($0): Swift.Hashable & SwiftTLA.TLAValueType"
        }.joined(separator: ", ")
    }
}

public protocol RecordValueExpansion: ExtensionMacro, MemberMacro {}
extension RecordValueExpansion {
    public static func expansion(
        of node: AttributeSyntax,
        providingMembersOf declaration: some DeclGroupSyntax,
        conformingTo _: [TypeSyntax],
        in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        guard let record = declaration.as(StructDeclSyntax.self) else { return [] }
        let bounds = ReceiverValueRequirements(record, context: context)
        let access = accessPrefix(for: record, in: context)
        let declarations = try recordFields(record)
        let parameters = declarations.enumerated().map { index, field in
            "`\(field.name)` _field\(index): some SwiftTLA.TypedExpression<\(bounds.expressionType(field.type))>"
        }.joined(separator: ", ")
        let fields = declarations.enumerated().map { index, field in
            ".init(name: \(String(reflecting: field.name)), value: _field\(index).stateExpr)"
        }.joined(separator: ", ")
        return [DeclSyntax("""
        \(raw: access)static func expression(\(raw: parameters)) -> SwiftTLA.Expr<Self>\(raw: bounds.clause) {
            SwiftTLA.Expr(.recordLiteral(.init(orderedFields: [\(raw: fields)])))
        }
        """)]
    }

    /// The machine stores records in Swift `Set` and `Dictionary`, so their Swift equality must be their TLA+
    /// equality: field by field. Declaring the witnesses here, as Swift would synthesize them, makes a hand-written
    /// `==` or `hash(into:)` anywhere in the module an invalid redeclaration, and wins over any default a protocol
    /// brings (`RawRepresentable` compares raw values), whether the type declares `Hashable` itself or not.
    static func memberwiseIdentity(fields: [String], access: String) -> String {
        let equal = fields.isEmpty ? "true" : fields.map { "lhs.`\($0)` == rhs.`\($0)`" }.joined(separator: " && ")
        let combine = fields.map { "hasher.combine(`\($0)`)" }.joined(separator: "\n")
        return """
        \(access)static func == (lhs: Self, rhs: Self) -> SwiftTLA._NativeMachineOperations.Equality { \(equal) }
        \(access)func hash(into hasher: inout SwiftTLA._NativeMachineOperations.StateHasher) {
            \(combine)
        }
        """
    }

    static func recordFields(_ record: StructDeclSyntax) throws -> [(name: String, type: String)] {
        try record.memberBlock.members.compactMap { $0.decl.as(VariableDeclSyntax.self) }
            .filter { !$0.modifiers.contains { $0.name.text == "static" || $0.name.text == "class" } }
            .flatMap { variable in
                try variable.bindings.map { binding in
                    guard let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.sourceIdentifierName,
                          let annotation = binding.typeAnnotation?.type, binding.accessorBlock == nil else {
                        throw CompiledValueType.diagnostic("record", "formal conversion requires resolved stored fields")
                    }
                    return (name, annotation.trimmedDescription)
                }
            }
    }

    static func accessPrefix(for record: StructDeclSyntax, in context: some MacroExpansionContext) -> String {
        func level(_ modifiers: DeclModifierListSyntax) -> Int {
            for modifier in modifiers {
                switch modifier.name.text {
                case "private": return 0
                case "fileprivate": return 1
                case "package": return 3
                case "public", "open": return 4
                default: break
                }
            }
            return 2
        }
        var visibility = level(record.modifiers)
        for node in context.lexicalContext {
            if let owner = node.as(StructDeclSyntax.self) { visibility = min(visibility, level(owner.modifiers)) }
            if let owner = node.as(EnumDeclSyntax.self) { visibility = min(visibility, level(owner.modifiers)) }
        }
        switch visibility {
        case 4: return "public "
        case 3: return "package "
        case 0, 1: return "fileprivate "
        default: return ""
        }
    }

    public static func expansion(
        of node: AttributeSyntax,
        attachedTo declaration: some DeclGroupSyntax,
        providingExtensionsOf type: some TypeSyntaxProtocol,
        conformingTo protocols: [TypeSyntax],
        in context: some MacroExpansionContext
    ) throws -> [ExtensionDeclSyntax] {
        guard let record = declaration.as(StructDeclSyntax.self) else { return [] }
        let bounds = ReceiverValueRequirements(record, context: context)
        let access = accessPrefix(for: record, in: context)
        let fields = try recordFields(record).map(\.name)
        return [try ExtensionDeclSyntax("""
        extension \(type): SwiftTLA._GeneratedRecordValue\(raw: bounds.additionalProtocols)\(raw: bounds.clause) {
            \(raw: nativeRecordValueMembers(fields: fields, access: access))
            \(raw: memberwiseIdentity(fields: fields, access: access))
        }
        """)]
    }
}
