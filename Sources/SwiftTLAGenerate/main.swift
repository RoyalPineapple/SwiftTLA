import Foundation
import SwiftBasicFormat
import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import SwiftSyntaxMacros
import SwiftTLA
import SwiftTLAModelExpansion

// swifttla-generate MODEL.swift [OUTPUT.swift]
//
// Expands every SwiftTLA macro in one model source file and writes plain Swift.
// The output needs no macro plugin, so it can be committed into a target the
// plugin itself depends on.

/// `file.expand` parses each expansion's text again with SwiftParser's default nesting limit,
/// which swift-syntax sets to 20 levels in a debug build and 256 in a release build. The compiler
/// that runs the plugin has no such reparse. Past the limit the parser keeps the rest of the text as
/// one run of unexpected tokens, and the expansion's attribute pass then rewrites that run one token
/// at a time, copying the run for each token: minutes and gigabytes for one model. Stop before that.
struct NestingLimitExceeded: Error, CustomStringConvertible {
    let declaration: String

    var description: String {
        "the generated \(declaration) nests deeper than SwiftParser's default nesting limit, which swift-syntax "
            + "sets to 20 levels in a debug build and 256 in a release build. Build swifttla-generate with "
            + "`-c release`, or report the generated nesting."
    }
}

func withinNestingLimit<Node: SyntaxProtocol>(_ expansions: [Node]) throws -> [Node] {
    for expansion in expansions where Parser.parse(source: expansion.description).hasMaximumNestingLevelOverflow {
        let name = expansion.as(DeclSyntax.self)?.asProtocol((any NamedDeclSyntax).self)?.name.text
        throw NestingLimitExceeded(declaration: name.map { "declaration `\($0)`" } ?? "\(expansion.kind)")
    }
    return expansions
}

/// The model macro the compiler plugin declares, with the nesting check above on its code.
struct ModelMacro: MemberMacro, MemberAttributeMacro, ExtensionMacro {
    private struct Expansion: ModelExpansion {
        static let formalModules: [String: TLASpec] = [:]
    }

    static func expansion(
        of node: AttributeSyntax,
        providingMembersOf declaration: some DeclGroupSyntax,
        conformingTo protocols: [TypeSyntax],
        in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        try withinNestingLimit(Expansion.expansion(
            of: node, providingMembersOf: declaration, conformingTo: protocols, in: context))
    }

    static func expansion(
        of node: AttributeSyntax,
        attachedTo declaration: some DeclGroupSyntax,
        providingAttributesFor member: some DeclSyntaxProtocol,
        in context: some MacroExpansionContext
    ) throws -> [AttributeSyntax] {
        try Expansion.expansion(of: node, attachedTo: declaration, providingAttributesFor: member, in: context)
    }

    static func expansion(
        of node: AttributeSyntax,
        attachedTo declaration: some DeclGroupSyntax,
        providingExtensionsOf type: some TypeSyntaxProtocol,
        conformingTo protocols: [TypeSyntax],
        in context: some MacroExpansionContext
    ) throws -> [ExtensionDeclSyntax] {
        try withinNestingLimit(Expansion.expansion(
            of: node, attachedTo: declaration, providingExtensionsOf: type, conformingTo: protocols, in: context))
    }
}

/// The other one-line macro types the compiler plugin declares.
struct AuthoredConfigurationMacro: AuthoredConfigurationExpansion {}
struct ConfigurationDomainMacro: ConfigurationDomainExpansion {}
struct AuthoredStateMacro: AuthoredStateExpansion {}
struct FormalNameMacro: FormalNameExpansion {}
struct EffectsMacro: EffectsExpansion {}
struct FiniteEnumMacro: FiniteEnumExpansion {}
struct ValueEnumMacro: ValueEnumExpansion {}
struct RecordValueMacro: RecordValueExpansion {}
struct SpecExpressionMacro: SpecExpressionExpansion {}

/// The roles and conformances declared in `Sources/SwiftTLAMacros/Macros.swift`.
let macros: [String: MacroSpec] = [
    "TLAModel": MacroSpec(type: ModelMacro.self,
                          conformances: ["ModelDefinition", "StateMachine", "ConfiguredGeneratedModel"]),
    "_TLAActionPayloads": MacroSpec(type: ModelMacro.self),
    "_TLAFiniteEnum": MacroSpec(type: FiniteEnumMacro.self, conformances: ["FiniteTLAValueDomain"]),
    "_TLAValueEnum": MacroSpec(type: ValueEnumMacro.self),
    "_TLARecordValue": MacroSpec(type: RecordValueMacro.self, conformances: ["_GeneratedRecordValue"]),
    "_TLAState": MacroSpec(type: AuthoredStateMacro.self, conformances: ["_AuthoredModelState"]),
    "_TLAConfiguration": MacroSpec(type: AuthoredConfigurationMacro.self, conformances: ["_AuthoredConfiguration"]),
    "TLAName": MacroSpec(type: FormalNameMacro.self),
    "TLADomain": MacroSpec(type: ConfigurationDomainMacro.self),
    "TLAEffects": MacroSpec(type: EffectsMacro.self),
    "spec": MacroSpec(type: SpecExpressionMacro.self)
]

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("swifttla-generate: \(message)\n".utf8))
    exit(1)
}

let arguments = CommandLine.arguments.dropFirst()
guard let input = arguments.first, arguments.count <= 2 else {
    fail("usage: swifttla-generate MODEL.swift [OUTPUT.swift]")
}
let inputURL = URL(fileURLWithPath: input)
guard let source = try? String(contentsOf: inputURL, encoding: .utf8) else { fail("cannot read \(input)") }

let file = Parser.parse(source: source)
guard !file.hasError else { fail("\(input) does not parse") }
let context = BasicMacroExpansionContext(
    sourceFiles: [file: .init(moduleName: "SwiftTLA", fullFilePath: inputURL.lastPathComponent)])
// Each macro sees the declarations that enclose it, as it does in the compiler.
let expanded = file.expand(
    macroSpecs: macros,
    contextGenerator: { node in
        BasicMacroExpansionContext(sharingWith: context, lexicalContext: node.allMacroLexicalContexts())
    },
    indentationWidth: .spaces(4))
let errors = context.diagnostics.filter { $0.diagMessage.severity == .error }
guard errors.isEmpty else {
    fail(errors.map { "\(inputURL.lastPathComponent): \($0.message)" }.joined(separator: "\n"))
}

// Any other expansion past the limit fails here rather than writing unparsed code.
guard !expanded.hasMaximumNestingLevelOverflow else {
    fail("\(inputURL.lastPathComponent): \(NestingLimitExceeded(declaration: "code"))")
}

let header = "// Generated by swifttla-generate from \(inputURL.lastPathComponent). Do not edit.\n"
let output = header + expanded.description
if let destination = arguments.dropFirst().first {
    do {
        try output.write(toFile: destination, atomically: true, encoding: .utf8)
    } catch {
        fail("cannot write \(destination): \(error)")
    }
} else {
    print(output, terminator: "")
}
