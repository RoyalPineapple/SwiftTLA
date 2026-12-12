import Foundation
import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import SwiftSyntaxMacros
import Testing
@testable import SwiftTLAModelExpansion

/// The macros are listed three times: declared in `Sources/SwiftTLAMacros/Macros.swift`, provided by the compiler
/// plugin in `Sources/SwiftTLAPlugin/Plugin.swift`, and repeated in `MacroExpansionHost.macros` for the hosts outside
/// the compiler. The plugin must declare its own types (the compiler finds a macro by plugin module and type name), so
/// the lists cannot be one. They must agree: each declared macro is in the plugin's list and in the host's table, with
/// the same type, roles and conformances, and no list has an entry the others lack.
@Suite("The declared macros, the plugin's list and the generator host's table agree")
struct MacroTableAgreementTests {
    static func source(_ path: String) throws -> String {
        try String(contentsOf: packageRoot().appendingPathComponent(path), encoding: .utf8)
    }

    /// One `macro` declaration: its name, the plugin type it names, its roles and its conformances.
    struct Declared: Hashable {
        let name: String
        let type: String
        let roles: Set<String>
        let conformances: [String]
    }

    /// The `macro` declarations of a file, one entry per name (the overloads of a name must agree).
    static func declarations(in source: String) -> (declared: [String: Declared], disagreements: [String]) {
        var declared: [String: Declared] = [:]
        var disagreements: [String] = []
        for statement in Parser.parse(source: source).statements {
            guard let macro = statement.item.as(MacroDeclSyntax.self) else { continue }
            var roles: Set<String> = []
            var conformances: [String] = []
            for case .attribute(let attribute) in macro.attributes {
                guard let arguments = attribute.arguments?.as(LabeledExprListSyntax.self),
                      let role = arguments.first?.expression.as(DeclReferenceExprSyntax.self)?.baseName.text
                else { continue }
                roles.insert(role)
                // `conformances:` takes the expressions up to the next labeled argument.
                var inConformances = false
                for argument in arguments.dropFirst() {
                    if let label = argument.label { inConformances = label.text == "conformances" }
                    if inConformances { conformances.append(argument.expression.trimmedDescription) }
                }
            }
            let external = macro.definition?.value.as(MacroExpansionExprSyntax.self)
            let type = external?.arguments.first { $0.label?.text == "type" }?.expression
                .as(StringLiteralExprSyntax.self)?.representedLiteralValue ?? "<no #externalMacro type>"
            let entry = Declared(name: macro.name.text, type: type, roles: roles, conformances: conformances)
            if let earlier = declared[entry.name], earlier != entry {
                disagreements.append("the overloads of `\(entry.name)` differ: \(earlier) and \(entry)")
            }
            declared[entry.name] = entry
        }
        return (declared, disagreements)
    }

    /// The type names in the plugin's `providingMacros`, read from its source: the plugin is an executable and cannot be
    /// imported.
    static func providedTypes(in source: String) -> [String] {
        Parser.parse(source: source).tokens(viewMode: .sourceAccurate).lazy
            .first { $0.text == "providingMacros" }
            .flatMap { $0.parent?.as(IdentifierPatternSyntax.self)?.parent?.as(PatternBindingSyntax.self) }?
            .initializer?.value.as(ArrayExprSyntax.self)?.elements
            .compactMap { $0.expression.as(MemberAccessExprSyntax.self)?.base?.trimmedDescription } ?? []
    }

    /// One entry of the host's table: the macro type it names and its conformances.
    struct Hosted {
        let type: any Macro.Type
        let conformances: [String]
    }

    static func hosted(_ table: [String: MacroSpec]) throws -> [String: Hosted] {
        try table.mapValues { spec in
            // `MacroSpec` keeps both fields internal to swift-syntax.
            let fields = Dictionary(uniqueKeysWithValues: Mirror(reflecting: spec).children.compactMap { child in
                child.label.map { ($0, child.value) }
            })
            let type = try #require(fields["type"] as? any Macro.Type)
            let conformances = try #require(fields["conformances"] as? [TypeSyntax])
            return Hosted(type: type, conformances: conformances.map(\.trimmedDescription))
        }
    }

    /// Whether `type` implements `role`, the role an `@attached` or `@freestanding` attribute names.
    static func implements(_ type: any Macro.Type, _ role: String) -> Bool {
        switch role {
        case "member": type is any MemberMacro.Type
        case "memberAttribute": type is any MemberAttributeMacro.Type
        case "extension": type is any ExtensionMacro.Type
        case "peer": type is any PeerMacro.Type
        case "accessor": type is any AccessorMacro.Type
        case "expression": type is any ExpressionMacro.Type
        case "declaration": type is any DeclarationMacro.Type
        default: false
        }
    }

    /// Every way the three lists disagree.
    static func mismatches(declarations: String, plugin: String, host table: [String: MacroSpec]) throws -> [String] {
        let (declared, disagreements) = Self.declarations(in: declarations)
        let provided = Self.providedTypes(in: plugin)
        let hosted = try Self.hosted(table)
        var mismatches = disagreements
        if provided.isEmpty { mismatches.append("no `providingMacros` list in the plugin's source") }
        if Set(provided).count != provided.count { mismatches.append("the plugin provides a type twice: \(provided)") }
        let declaredTypes = Set(declared.values.map(\.type))
        for type in declaredTypes.subtracting(provided).sorted() {
            mismatches.append("`\(type)` is declared but not in the plugin's providingMacros")
        }
        for type in Set(provided).subtracting(declaredTypes).sorted() {
            mismatches.append("the plugin provides `\(type)`, which no macro declares")
        }
        for name in Set(hosted.keys).subtracting(declared.keys).sorted() {
            mismatches.append("the host's table has `\(name)`, which is not declared")
        }
        for macro in declared.values.sorted(by: { $0.name < $1.name }) {
            guard let entry = hosted[macro.name] else {
                mismatches.append("`\(macro.name)` is declared but not in the host's table")
                continue
            }
            let type = String(describing: entry.type)
            if type != macro.type {
                mismatches.append("`\(macro.name)` names `\(macro.type)`; the host's table gives `\(type)`")
            }
            for role in macro.roles.sorted() where !Self.implements(entry.type, role) {
                mismatches.append("`\(macro.name)` is declared with the \(role) role, which the host's `\(type)` lacks")
            }
            if entry.conformances != macro.conformances {
                mismatches.append("`\(macro.name)` declares conformances \(macro.conformances); "
                    + "the host's table gives \(entry.conformances)")
            }
        }
        return mismatches
    }

    @Test("every declared macro is in the plugin's list and the host's table, with the same type, roles and conformances")
    func listsAgree() throws {
        let mismatches = try Self.mismatches(declarations: Self.source("Sources/SwiftTLAMacros/Macros.swift"),
                                             plugin: Self.source("Sources/SwiftTLAPlugin/Plugin.swift"),
                                             host: MacroExpansionHost.macros)
        #expect(mismatches.isEmpty, "\(mismatches.joined(separator: "\n"))")
    }

    @Test("a declaration that adds a conformance the host's table lacks is reported")
    func missingConformanceIsReported() throws {
        let declarations = try Self.source("Sources/SwiftTLAMacros/Macros.swift")
        let original = "@attached(extension, conformances: FiniteTLAValueDomain)\n"
        #expect(declarations.contains(original))
        let changed = declarations.replacingOccurrences(
            of: original, with: "@attached(extension, conformances: FiniteTLAValueDomain, Sendable)\n")
        let mismatches = try Self.mismatches(declarations: changed,
                                             plugin: Self.source("Sources/SwiftTLAPlugin/Plugin.swift"),
                                             host: MacroExpansionHost.macros)
        #expect(mismatches == ["`_TLAFiniteEnum` declares conformances [\"FiniteTLAValueDomain\", \"Sendable\"]; "
            + "the host's table gives [\"FiniteTLAValueDomain\"]"])
    }

    @Test("a macro type the plugin does not provide is reported")
    func unprovidedTypeIsReported() throws {
        let plugin = try Self.source("Sources/SwiftTLAPlugin/Plugin.swift")
        let changed = plugin.replacingOccurrences(of: "        EffectsMacro.self,\n", with: "")
        #expect(changed != plugin)
        let mismatches = try Self.mismatches(declarations: Self.source("Sources/SwiftTLAMacros/Macros.swift"),
                                             plugin: changed, host: MacroExpansionHost.macros)
        #expect(mismatches == ["`EffectsMacro` is declared but not in the plugin's providingMacros"])
    }
}
