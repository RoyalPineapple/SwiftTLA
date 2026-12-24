import SwiftTLA
import SwiftTLACompiler
import SwiftTLACompilerSupport
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros
import enum SwiftTLAGateCore.Gate

public protocol AuthoredStateExpansion: MemberMacro, ExtensionMacro {}
extension AuthoredStateExpansion {
    public static func expansion(of node: AttributeSyntax, providingMembersOf declaration: some DeclGroupSyntax,
                                 conformingTo _: [TypeSyntax], in context: some MacroExpansionContext) throws -> [DeclSyntax] {
        guard let state = declaration.as(StructDeclSyntax.self) else { return [] }
        // Query members are already present when the nested macro runs. Only
        // stored properties participate in State's initializer and structural identity.
        let storage = state.memberBlock.members.filter { member in
            if let method = member.decl.as(FunctionDeclSyntax.self) {
                return !["satisfies", "satisfiesAll"].contains(method.name.text)
            }
            guard let binding = member.decl.as(VariableDeclSyntax.self)?.bindings.first else { return true }
            return binding.accessorBlock == nil || binding.pattern.trimmedDescription != "satisfiesAll"
        }
        let fields = try AuthoredStateField.read(members: Array(storage), ownerName: state.name.text, source: Syntax(state))
        let arguments = node.arguments?.as(LabeledExprListSyntax.self)
        let effect: String
        if let argument = arguments?.first(where: { $0.label?.text == "effectsType" }),
           !argument.expression.is(NilLiteralExprSyntax.self) {
            guard let name = argument.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue else {
                throw SourceParseDiagnostic(message: "Expected the generated effects type name.", source: argument)
            }
            effect = try nativeSourceIdentifier(name)
        } else {
            effect = "Never"
        }
        let publicState = state.modifiers.contains { $0.name.tokenKind == .keyword(.public) }
        var defaultMembers: [DeclSyntax] = []
        var defaultNames: Set<String> = []
        func defaultValue(_ value: ExprSyntax, for field: AuthoredStateField) -> String {
            guard publicState else { return value.trimmedDescription }
            // Public default arguments run in the client. Keep the authored expression in the defining module.
            let prefix = "_swiftTLAStateDefault_"
            let name = prefix + field.name
            if defaultNames.insert(name).inserted {
                defaultMembers.append("@usableFromInline internal static func \(raw: name)() -> \(raw: field.emittedType) { \(value) }")
            }
            return "\(state.name.text).\(name)()"
        }
        let parameters = fields.map { field in
            "\(field.identifier.text): \(field.emittedType)" + (field.initial.map { " = " + defaultValue($0, for: field) } ?? "")
        }.joined(separator: ", ")
        let assignments = fields.map { "self.\($0.identifier.text) = \($0.identifier.text)" }.joined(separator: "\n")
        // The compiler resolves formal names (a field `Init` is `Init__2` beside the generated `Init`) and passes them here.
        var formalNames: [String: String] = [:]
        if let argument = arguments?.first(where: { $0.label?.text == "formalNames" }) {
            guard let mapping = argument.expression.as(DictionaryExprSyntax.self) else {
                throw SourceParseDiagnostic(message: "Expected the compiled State field names.", source: argument)
            }
            if case .elements(let entries) = mapping.content {
                for entry in entries {
                    guard let field = entry.key.as(StringLiteralExprSyntax.self)?.representedLiteralValue,
                          let formal = entry.value.as(StringLiteralExprSyntax.self)?.representedLiteralValue else {
                        throw SourceParseDiagnostic(message: "Expected the compiled State field names.", source: argument)
                    }
                    formalNames[field] = formal
                }
            }
        }
        let keys = fields.map { field in
            let formal = formalNames[field.name] ?? field.tlaName ?? field.name
            return "\\\(state.name.text).\(field.identifier.text): .init(swiftName: \(String(reflecting: field.name)), "
                + "formalName: \(String(reflecting: formal)))"
        }.joined(separator: ", ")
        let names = fields.map { "\\\(state.name.text).\($0.identifier.text): \(String(reflecting: $0.displayLabel ?? $0.name))" }.joined(separator: ", ")
        var members: [DeclSyntax] = [
            "public init(\(raw: parameters)) { \(raw: assignments) }",
            "public typealias Effects = \(raw: effect)",
            "public static var fieldIdentities: [PartialKeyPath<Self>: SwiftTLA.GeneratedModelFieldIdentity] { [\(raw: keys.isEmpty ? ":" : keys)] }",
            "public static var displayNames: [PartialKeyPath<Self>: SwiftTLA.TLAValue.StringLiteralType] { [\(raw: names.isEmpty ? ":" : names)] }",
        ]
        members += IdentityMembers.record(fields: fields.map(\.name),
            formalFields: IdentityMembers.fields(in: node))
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
        if context.lexicalContext.first?.is(ExtensionDeclSyntax.self) == true, let message = Gate.markOutsideModel(node) {
            throw SourceParseDiagnostic(message: message, source: node.trimmedDescription)
        }
        // `@Action` and `@Invariant` mark a struct model's methods and properties; the compiler reads them from syntax.
        switch SourceDeclarationTypes.attributeName(node) {
        case "Refinement":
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
        case "Step":
            // The model's authoring rules say which methods are steps and who may call them.
            guard declaration.is(FunctionDeclSyntax.self), isModelStruct(context.lexicalContext.first) else {
                throw SourceParseDiagnostic(message: "Put @Step on a private method of a @TLAModel struct that its @Process awaits.",
                    source: node.trimmedDescription)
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
        case "Invariant", "Reachable", "Eventually", "AlwaysEventually", "EventuallyAlways", "LeadsTo", "Assumption", "Constraint":
            guard declaration.is(VariableDeclSyntax.self), isModelStruct(context.lexicalContext.first) else {
                let name = node.attributeName.trimmedDescription
                throw SourceParseDiagnostic(message: "Put @\(name) on a Bool property of a @TLAModel struct.", source: node.trimmedDescription)
            }
            return []
        case "Owned":
            let name = node.attributeName.trimmedDescription
            guard let variable = declaration.as(VariableDeclSyntax.self), variable.bindings.count == 1,
                  variable.bindings.first?.accessorBlock == nil, isModelStruct(context.lexicalContext.first) else {
                throw SourceParseDiagnostic(message: "Put @\(name) on a stored property of a @TLAModel struct that holds "
                    + "another model.", source: node)
            }
            return []
        case "Outputs":
            // `@Outputs` alone declares a model's outputs on an enum; `@Outputs(of:)` marks a method that takes a
            // member's outputs.
            if node.arguments == nil {
                if let enumeration = declaration.as(EnumDeclSyntax.self), !isModelStruct(context.lexicalContext.first) {
                    throw SourceParseDiagnostic(message: "Declare the @Outputs enum '\(enumeration.name.text)' inside its "
                        + "@TLAModel struct: a model's outputs belong to the model.", source: node)
                }
                return try OutputsEnum.expansion(of: node, providingPeersOf: declaration, in: context)
            }
            guard declaration.is(FunctionDeclSyntax.self), isModelStruct(context.lexicalContext.first) else {
                throw SourceParseDiagnostic(message: "Put @Outputs(of: \\Self.member) on a method of a @TLAModel struct.",
                    source: node)
            }
            return []
        case "ActionConstraint":
            guard declaration.is(FunctionDeclSyntax.self), isModelStruct(context.lexicalContext.first) else {
                throw SourceParseDiagnostic(message: "Put @ActionConstraint on a method of a @TLAModel struct.", source: node)
            }
            return []
        // The model reader decides which method may carry the mark; here it only has to sit in or on a model.
        case "Fair":
            let service = declaration.as(VariableDeclSyntax.self)?.attributes.contains {
                $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription == "Service"
            } == true
            guard isModelStruct(Syntax(declaration))
                    || (declaration.is(FunctionDeclSyntax.self) || service) && isModelStruct(context.lexicalContext.first) else {
                throw SourceParseDiagnostic(message: "Put @Fair on an @Action method, the @Process function, a @Service "
                    + "property or the @TLAModel struct.", source: node)
            }
            return []
        case "Unfair":
            guard declaration.is(FunctionDeclSyntax.self), isModelStruct(context.lexicalContext.first) else {
                throw SourceParseDiagnostic(message: "Put @Unfair on a @Step method of a process.", source: node)
            }
            return []
        case "Temporal", "Fairness":
            guard declaration.is(VariableDeclSyntax.self) || declaration.is(FunctionDeclSyntax.self),
                  isModelStruct(context.lexicalContext.first) else {
                let name = node.attributeName.trimmedDescription
                throw SourceParseDiagnostic(message: "Put @\(name) on a property or method of a @TLAModel struct.",
                    source: node.trimmedDescription)
            }
            return []
        default: break
        }
        // `@TLAName("Name")` on a `@TLAModel` struct names its TLA+ module. The model reader checks the name.
        if SourceDeclarationTypes.attributeName(node) == "TLAName", isModelStruct(Syntax(declaration)) { return [] }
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
           Self.throwsPlainlyOrNot(function),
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

    /// A model method may be written `throws` or `throws(Refusal)`, which the model is read without. Another thrown
    /// type or `rethrows` is refused.
    private static func throwsPlainlyOrNot(_ function: FunctionDeclSyntax) -> Bool {
        guard let thrown = function.signature.effectSpecifiers?.throwsClause else { return true }
        return thrown.throwsSpecifier.tokenKind == .keyword(.throws) && SourceDeclarationTypes.throwsRefusal(thrown)
    }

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
