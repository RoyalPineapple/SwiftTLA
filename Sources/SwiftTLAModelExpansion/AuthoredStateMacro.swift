import SwiftTLA
import SwiftTLACompiler
import SwiftTLACompilerSupport
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros

public protocol AuthoredStateExpansion: MemberMacro, ExtensionMacro {}
extension AuthoredStateExpansion {
    public static func expansion(of node: AttributeSyntax, providingMembersOf declaration: some DeclGroupSyntax,
                                 conformingTo _: [TypeSyntax], in context: some MacroExpansionContext) throws -> [DeclSyntax] {
        guard let state = declaration.as(StructDeclSyntax.self) else { return [] }
        let fields = try AuthoredStateField.read(state)
        let ranged = fields.filter { $0.initial == nil || $0.preferredInitial != nil }
        let arguments = node.arguments?.as(LabeledExprListSyntax.self)
        let effect = arguments?.first(where: { $0.label == nil })?.expression
            .as(MemberAccessExprSyntax.self)?.base?.trimmedDescription ?? "Never"
        let shadowedInt = arguments?.first(where: { $0.label?.text == "shadowedInt" })?.expression
            .as(BooleanLiteralExprSyntax.self)?.literal.text == "true"
        func usesIntRange(_ field: AuthoredStateField) -> Bool { !shadowedInt && field.type == "Int" }
        let publicState = state.modifiers.contains { $0.name.tokenKind == .keyword(.public) }
        var defaultMembers: [DeclSyntax] = []
        var defaultNames: Set<String> = []
        func defaultValue(_ value: ExprSyntax, for field: AuthoredStateField, preferred: Bool = false) -> String {
            guard publicState else { return value.trimmedDescription }
            // Public default arguments run in the client. Keep the authored expression in the defining module.
            // A separately authored preferred start can differ from the stored field's memberwise default.
            let separatePreferred = preferred && field.initial.map { $0 != value } == true
            let prefix = separatePreferred ? "_swiftTLAStatePreferredDefault_" : "_swiftTLAStateDefault_"
            let name = prefix + field.name
            if defaultNames.insert(name).inserted {
                defaultMembers.append("@usableFromInline internal static func \(raw: name)() -> \(raw: field.emittedType) { \(value) }")
            }
            return "\(state.name.text).\(name)()"
        }
        func preferredValue(_ expression: String, for field: AuthoredStateField) -> String {
            // Moving a memberwise argument into the generic .value call loses the field's context for literals.
            ".value((\(expression)) as \(field.emittedType))"
        }
        let parameters = fields.map { field in
            "\(field.identifier.text): \(field.emittedType)" + (field.initial.map { " = " + defaultValue($0, for: field) } ?? "")
        }.joined(separator: ", ")
        let assignments = fields.map { "self.\($0.identifier.text) = \($0.identifier.text)" }.joined(separator: "\n")
        let handles = fields.map { "public let \($0.identifier.text): SwiftTLA.SharedVariable<\($0.emittedType)>" }.joined(separator: "\n")
        func bindings(scoped: Bool, fixed: Bool = false) -> String { fields.map { field in
            let value = fixed ? field.fixedInitial : (field.preferredInitial == nil ? field.initial : nil)
            let argument: String
            if let value {
                argument = "fixedValue: " + value.trimmedDescription
            } else if scoped {
                argument = "initial: " + field.identifier.text
            } else if let preferred = field.preferredInitial {
                let supplied = "initially." + field.identifier.text
                let domain = usesIntRange(field)
                    ? supplied + ".map { .oneOf(SwiftTLA.IntRange($0.lowerBound, through: $0.upperBound)) }"
                    : supplied
                argument = "initial: " + domain + " ?? " + preferredValue(preferred.trimmedDescription, for: field)
            } else {
                let supplied = "initially." + field.identifier.text
                argument = "initial: " + (usesIntRange(field)
                    ? ".oneOf(SwiftTLA.IntRange(" + supplied + ".lowerBound, through: " + supplied + ".upperBound))"
                    : supplied)
            }
            let formalName = field.tlaName.map { String(reflecting: $0) } ?? "nil"
            let label = field.displayLabel.map { String(reflecting: $0) } ?? "nil"
            return "\(field.name): scope._registerField(\(String(reflecting: field.name)), tlaName: \(formalName), label: \(label), \(argument))"
        }.joined(separator: ", ") }
        let keys = fields.map { "\\\(state.name.text).\($0.identifier.text): .init(swiftName: \(String(reflecting: $0.name)), formalName: \(String(reflecting: $0.tlaName ?? $0.name)))" }.joined(separator: ", ")
        let names = fields.map { "\\\(state.name.text).\($0.identifier.text): \(String(reflecting: $0.displayLabel ?? $0.name))" }.joined(separator: ", ")
        var members: [DeclSyntax] = [
            "public init(\(raw: parameters)) { \(raw: assignments) }",
            "public struct Fields: Sendable { \(raw: handles) }",
            "public typealias Effects = \(raw: effect)",
            "public static func _fields(in scope: SwiftTLA.SpecificationScope, initially: InitialDomains) -> Fields { Fields(\(raw: bindings(scoped: false))) }",
            "public static var fieldIdentities: [PartialKeyPath<Self>: SwiftTLA.GeneratedModelFieldIdentity] { [\(raw: keys.isEmpty ? ":" : keys)] }",
            "public static var displayNames: [PartialKeyPath<Self>: SwiftTLA.TLAValue.StringLiteralType] { [\(raw: names.isEmpty ? ":" : names)] }",
        ]
        members += IdentityMembers.record(fields: fields.map(\.name),
            formalFields: IdentityMembers.fields(in: node))
        if fields.first?.preferredInitial != nil {
            members.append("public static func _fields(in scope: SwiftTLA.SpecificationScope, initially: Void) -> Fields { Fields(\(raw: bindings(scoped: false, fixed: true))) }")
        }
        if ranged.isEmpty { members.append("public typealias InitialDomains = Void") }
        else {
            func domainType(_ field: AuthoredStateField) -> String {
                usesIntRange(field) ? "ClosedRange<SwiftTLA.TLAValue.IntegerLiteralType>" : "SwiftTLA.FieldInitialValue<\(field.emittedType)>"
            }
            let properties = ranged.map { "public let \($0.identifier.text): \(domainType($0))" + ($0.preferredInitial == nil ? "" : "?") }.joined(separator: "\n")
            let parameters = ranged.map { "\($0.identifier.text): \(domainType($0))" + ($0.preferredInitial == nil ? "" : "? = nil") }.joined(separator: ", ")
            let assignments = ranged.map { "self.\($0.identifier.text) = \($0.identifier.text)" }.joined(separator: "\n")
            let initialFields = ranged.map { field in
                "\(field.identifier.text): SwiftTLA.FieldInitialValue<\(field.emittedType)>" +
                    (field.preferredInitial.map {
                        " = " + preferredValue(defaultValue($0, for: field, preferred: true), for: field)
                    } ?? "")
            }.joined(separator: ", ")
            members.append("public static func initially(in scope: SwiftTLA.SpecificationScope, \(raw: initialFields)) -> Fields { Fields(\(raw: bindings(scoped: true))) }")
            members.append("public struct InitialDomains: Sendable { \(raw: properties)\n public init(\(raw: parameters)) { \(raw: assignments) } }")
        }
        return members + defaultMembers
    }

    public static func expansion(of node: AttributeSyntax, attachedTo declaration: some DeclGroupSyntax,
                                 providingExtensionsOf type: some TypeSyntaxProtocol, conformingTo _: [TypeSyntax],
                                 in context: some MacroExpansionContext) throws -> [ExtensionDeclSyntax] {
        [try ExtensionDeclSyntax("extension \(type): SwiftTLA._AuthoredModelState {}")]
    }
}

/// The enclosing model reads the authored field or action name.
public protocol FormalNameExpansion: PeerMacro {}
extension FormalNameExpansion {
    public static func expansion(of node: AttributeSyntax, providingPeersOf declaration: some DeclSyntaxProtocol,
                                 in context: some MacroExpansionContext) throws -> [DeclSyntax] {
        // `@Action` and `@Invariant` mark a struct model's methods and properties; the compiler reads them from syntax.
        switch SourceDeclarationTypes.attributeName(node) {
        case "Control":
            guard let variable = declaration.as(VariableDeclSyntax.self),
                  variable.bindingSpecifier.text == "var", variable.bindings.count == 1,
                  variable.bindings.first?.accessorBlock == nil,
                  !variable.modifiers.contains(where: { $0.name.text == "static" }),
                  isModelStruct(context.lexicalContext.first) else {
                throw SourceParseDiagnostic(message: "Put @Control on a stored var of a @TLAModel struct.", source: node)
            }
            return []
        case "Refinement", "TLAInstance":
            guard declaration.is(VariableDeclSyntax.self), isModelStruct(context.lexicalContext.first) else {
                let attribute = node.attributeName.trimmedDescription
                throw SourceParseDiagnostic(message: "Put @\(attribute) on a computed property of a @TLAModel struct.",
                    source: node.trimmedDescription)
            }
            return []
        case "Process":
            guard let method = declaration.as(FunctionDeclSyntax.self), isModelStruct(context.lexicalContext.first),
                  method.signature.effectSpecifiers?.asyncSpecifier != nil else {
                throw SourceParseDiagnostic(message: "Put @Process on an async method of a @TLAModel struct.", source: node)
            }
            return []
        case "Action":
            guard declaration.is(FunctionDeclSyntax.self), isModelStruct(context.lexicalContext.first) else {
                throw SourceParseDiagnostic(message: "Put @Action on a mutating method of a @TLAModel struct.", source: node.trimmedDescription)
            }
            return []
        case "Symmetry":
            guard declaration.is(VariableDeclSyntax.self), isModelStruct(context.lexicalContext.first) else {
                throw SourceParseDiagnostic(message: "Put @Symmetry on a set property of a @TLAModel struct.", source: node.trimmedDescription)
            }
            return []
        case "StateView":
            guard declaration.is(VariableDeclSyntax.self), isModelStruct(context.lexicalContext.first) else {
                throw SourceParseDiagnostic(message: "Put @StateView on a computed property of a @TLAModel struct.", source: node)
            }
            return []
        case "Initial":
            guard let variable = declaration.as(VariableDeclSyntax.self), isModelStruct(context.lexicalContext.first),
                  variable.attributes.contains(where: {
                      $0.as(AttributeSyntax.self).flatMap(SourceDeclarationTypes.attributeName) == "Invariant"
                  }) else {
                throw SourceParseDiagnostic(message: "Put @Initial on the same computed property as @Invariant in a @TLAModel struct.",
                    source: node)
            }
            return []
        case "Invariant", "Reachable", "Assumption", "Constraint":
            guard declaration.is(VariableDeclSyntax.self), isModelStruct(context.lexicalContext.first) else {
                let name = node.attributeName.trimmedDescription
                throw SourceParseDiagnostic(message: "Put @\(name) on a Bool property of a @TLAModel struct.", source: node.trimmedDescription)
            }
            return []
        case "ActionConstraint":
            guard declaration.is(FunctionDeclSyntax.self), isModelStruct(context.lexicalContext.first) else {
                throw SourceParseDiagnostic(message: "Put @ActionConstraint on a method of a @TLAModel struct.", source: node)
            }
            return []
        case "Temporal", "Fairness":
            guard declaration.is(VariableDeclSyntax.self) || declaration.is(FunctionDeclSyntax.self),
                  isModelStruct(context.lexicalContext.first) else {
                let name = node.attributeName.trimmedDescription
                throw SourceParseDiagnostic(message: "Put @\(name) on a property or single-parameter method of a @TLAModel struct.",
                    source: node.trimmedDescription)
            }
            return []
        default: break
        }
        // `@TLATag` names the tag field of an enum whose cases carry payloads; the compiler reads it from syntax.
        if SourceDeclarationTypes.attributeName(node) == "TLATag" {
            guard let variant = declaration.as(EnumDeclSyntax.self),
                  variant.memberBlock.members.contains(where: {
                      $0.decl.as(EnumCaseDeclSyntax.self)?.elements.contains { $0.parameterClause != nil } == true
                  }) else {
                throw SourceParseDiagnostic(message: "Put @TLATag on an enum whose cases carry payloads.", source: node.trimmedDescription)
            }
            return []
        }
        if declaration.is(EnumCaseDeclSyntax.self),
           let action = context.lexicalContext.first?.as(EnumDeclSyntax.self),
           action.name.text == "Action" || hasAuthoredModelOwner(context) || action.attributes.contains(where: {
               $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription.hasSuffix("_TLAActionPayloads") == true
           }) {
            guard node.arguments?.as(LabeledExprListSyntax.self)?.first?.label == nil else {
                throw SourceParseDiagnostic(message: "A display label belongs on a State or Configuration field.", source: node)
            }
            return []
        }
        // A case of an enum with no raw type names its TLC model value.
        if let element = declaration.as(EnumCaseDeclSyntax.self), let owner = context.lexicalContext.first?.as(EnumDeclSyntax.self),
           SourceDeclarationTypes.isModelValueEnum(SourceDeclarationTypes.inheritedTypeNames(in: owner.inheritanceClause)) {
            guard element.elements.count == 1, element.elements.first?.parameterClause == nil else {
                throw SourceParseDiagnostic(message: "Put @TLAName on a case declaration that names one case.", source: node.trimmedDescription)
            }
            return []
        }
        // A struct model's own properties are its State and Configuration fields.
        if declaration.is(VariableDeclSyntax.self), isModelStruct(context.lexicalContext.first) { return [] }
        if let function = declaration.as(FunctionDeclSyntax.self), isModelStruct(context.lexicalContext.first),
           function.signature.effectSpecifiers == nil,
           node.arguments?.as(LabeledExprListSyntax.self)?.first?.label == nil {
            return []
        }
        // The State and Configuration `@TLAModel` generates for a struct model: their lexical context stops at the
        // generated struct, which carries its role's attribute.
        if declaration.is(VariableDeclSyntax.self), let generated = context.lexicalContext.first?.as(StructDeclSyntax.self),
           generated.attributes.contains(where: {
               ["_TLAState", "_TLAConfiguration"].contains(
                   $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription.split(separator: "(").first.map(String.init) ?? "")
           }) {
            return []
        }
        guard declaration.is(VariableDeclSyntax.self),
              let containingType = context.lexicalContext.first?.as(StructDeclSyntax.self),
              context.lexicalContext.dropFirst().contains(where: { $0.is(StructDeclSyntax.self) || $0.is(EnumDeclSyntax.self) }) else {
            throw SourceParseDiagnostic(message: "Use @TLAName on a nested model State field.", source: node.trimmedDescription)
        }
        guard containingType.attributes.contains(where: {
            $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription.hasSuffix("_TLAState") == true
        }) || ["State", "Configuration"].contains(containingType.name.text) else {
            throw SourceParseDiagnostic(message: "Use @TLAName on an authored State field.", source: node.trimmedDescription)
        }
        return []
    }

    static func isModelStruct(_ syntax: Syntax?) -> Bool { isTLAModelStruct(syntax) }

    private static func hasAuthoredModelOwner(_ context: some MacroExpansionContext) -> Bool {
        // Lexical contexts omit the model's members. The full model parser checks `actions:`.
        guard let owner = context.lexicalContext.dropFirst().first,
              let attributes = owner.as(EnumDeclSyntax.self)?.attributes ?? owner.as(StructDeclSyntax.self)?.attributes else {
            return false
        }
        return attributes.contains {
            guard let type = $0.as(AttributeSyntax.self)?.attributeName else { return false }
            return type.as(IdentifierTypeSyntax.self)?.name.text == "TLAModel"
                || type.as(MemberTypeSyntax.self)?.name.text == "TLAModel"
        }
    }
}

/// Struct models use the same owner check in macro expansion and source compilation.
func isTLAModelStruct(_ syntax: Syntax?) -> Bool {
    guard let model = syntax?.as(StructDeclSyntax.self) else { return false }
    return ModelSourceCompiler.modelAttribute(in: model) != nil
}
