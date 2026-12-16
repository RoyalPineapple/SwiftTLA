import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros
import SwiftTLACompiler
import SwiftTLACompilerSupport

struct FixtureStateMacro: MemberMacro, ExtensionMacro {
    static func expansion(of node: AttributeSyntax, providingMembersOf declaration: some DeclGroupSyntax,
                          conformingTo _: [TypeSyntax], in _: some MacroExpansionContext) throws -> [DeclSyntax] {
        guard let state = declaration.as(StructDeclSyntax.self) else { return [] }
        let fields = try AuthoredStateField.read(state)
        let ranged = fields.filter { $0.initial == nil || $0.preferredInitial != nil }
        let arguments = node.arguments?.as(LabeledExprListSyntax.self)
        let shadowedInt = arguments?.first(where: { $0.label?.text == "shadowedInt" })?.expression
            .as(BooleanLiteralExprSyntax.self)?.literal.text == "true"
        func usesIntRange(_ field: AuthoredStateField) -> Bool { !shadowedInt && field.type == "Int" }
        func preferredValue(_ expression: String, for field: AuthoredStateField) -> String {
            // Moving a memberwise argument into the generic .value call loses the field's context for literals.
            ".value((\(expression)) as \(field.emittedType))"
        }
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
        var members: [DeclSyntax] = [
            "package struct Fields: Sendable { \(raw: handles) }",
            "package static func _fields(in scope: SwiftTLA.SpecificationScope, initially: InitialDomains) -> Fields { Fields(\(raw: bindings(scoped: false))) }"
        ]
        if fields.first?.preferredInitial != nil {
            members.append("package static func _fields(in scope: SwiftTLA.SpecificationScope, initially: Void) -> Fields { Fields(\(raw: bindings(scoped: false, fixed: true))) }")
        }
        if ranged.isEmpty { members.append("package typealias InitialDomains = Void") }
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
                        " = " + preferredValue($0.trimmedDescription, for: field)
                    } ?? "")
            }.joined(separator: ", ")
            members.append("package static func initially(in scope: SwiftTLA.SpecificationScope, \(raw: initialFields)) -> Fields { Fields(\(raw: bindings(scoped: true))) }")
            members.append("package struct InitialDomains: Sendable { \(raw: properties)\n public init(\(raw: parameters)) { \(raw: assignments) } }")
        }
        return members
    }

    static func expansion(of node: AttributeSyntax, attachedTo declaration: some DeclGroupSyntax,
                          providingExtensionsOf type: some TypeSyntaxProtocol, conformingTo _: [TypeSyntax],
                          in _: some MacroExpansionContext) throws -> [ExtensionDeclSyntax] {
        [try ExtensionDeclSyntax("extension \(type): CompilerFixtures._FixtureModelState {}")]
    }
}
