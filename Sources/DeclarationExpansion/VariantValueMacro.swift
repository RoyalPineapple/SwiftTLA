import SwiftTLACompilerSupport
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros
import SwiftTLA

/// `@_TLAVariantValue` on an enum whose cases carry payloads: the formal value of each case is a record tagged with
/// the case name (`CompiledVariantCase`), `[tag |-> "node", values |-> <<l, k, r>>]`, or `[tag |-> "node", left |-> l,
/// ...]` when every payload value has a label, or `[tag |-> "leaf"]` without a payload.
///
/// The members are written from the declaration alone. A payload's type is read from the case's own constructor,
/// through a generic function, because the extension is written outside the model and cannot name the model's other
/// nested types. Equality and hashing are written case by case, as Swift would synthesize them (`identity`).
public protocol VariantValueExpansion: ExtensionMacro, MemberMacro {}

extension VariantValueExpansion {
    /// Generates a symbolic constructor for each case with a payload. Given typed expressions `manager` and `ballot`,
    /// `Message.prepare(ins: manager, bal: ballot)` produces an `Expr<Message>` with that case's tag and payload fields.
    public static func expansion(
        of node: AttributeSyntax,
        providingMembersOf declaration: some DeclGroupSyntax,
        conformingTo _: [TypeSyntax],
        in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        guard let variant = declaration.as(EnumDeclSyntax.self) else { return [] }
        let bounds = ReceiverValueRequirements(variant, context: context)
        let access = variantAccessPrefix(variant, in: context)
        let tagField = String(reflecting: VariantValueMembers.tagFieldName(variant))
        return VariantValueMembers.taggedElements(variant).compactMap { element, tag -> DeclSyntax? in
            let parameters = Array(element.parameterClause?.parameters ?? [])
            guard !parameters.isEmpty else { return nil }
            let labels = VariantValueMembers.labels(parameters)
            let spelled = parameters.enumerated().map { index, parameter in
                let label = labels.isEmpty ? "_" : "`\(labels[index])`"
                return "\(label) _payload\(index): some SwiftTLA.TypedExpression<\(bounds.expressionType(parameter.type.trimmedDescription))>"
            }
            var fields = [".init(name: \(tagField), value: .value(.string(\(String(reflecting: tag)))))"]
            if labels.isEmpty {
                let values = parameters.indices.map { "_payload\($0).stateExpr" }.joined(separator: ", ")
                fields.append(".init(name: \(String(reflecting: CompiledVariantCase.valuesField)), value: .tupleLiteral([\(values)]))")
            } else {
                fields += labels.enumerated().map { index, label in
                    ".init(name: \(String(reflecting: label)), value: _payload\(index).stateExpr)"
                }
            }
            let arguments = spelled.joined(separator: ", ")
            return """
            @_disfavoredOverload
            \(raw: access)static func `\(raw: element.name.text)`(\(raw: arguments)) -> SwiftTLA.Expr<Self>\(raw: bounds.clause) {
                SwiftTLA.Expr(.recordLiteral(.init(orderedFields: [\(raw: fields.joined(separator: ", "))])))
            }
            """
        }
    }

    public static func expansion(
        of node: AttributeSyntax,
        attachedTo declaration: some DeclGroupSyntax,
        providingExtensionsOf type: some TypeSyntaxProtocol,
        conformingTo protocols: [TypeSyntax],
        in context: some MacroExpansionContext
    ) throws -> [ExtensionDeclSyntax] {
        guard let variant = declaration.as(EnumDeclSyntax.self) else { return [] }
        let bounds = ReceiverValueRequirements(variant, context: context)
        let access = variantAccessPrefix(variant, in: context)
        let tagged = VariantValueMembers.taggedElements(variant)
        let witnesses = try VariantValueMembers.witnesses(of: variant, access: access, tagged: tagged)
        return [try ExtensionDeclSyntax("""
        extension \(type.trimmed): SwiftTLA.TLAValueType\(raw: bounds.additionalProtocols)\(raw: bounds.clause) {
            \(raw: witnesses.map(\.trimmedDescription).joined(separator: "\n"))
            \(raw: VariantValueMembers.identity(tagged.map { .init($0.0, tag: $0.1) }, access: access))
        }
        """)]
    }

    static func variantAccessPrefix(_ variant: EnumDeclSyntax, in context: some MacroExpansionContext) -> String {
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
        var visibility = level(variant.modifiers)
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
}
