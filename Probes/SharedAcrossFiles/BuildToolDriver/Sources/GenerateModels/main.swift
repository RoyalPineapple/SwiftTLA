import Foundation
import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import SwiftSyntaxMacros
import SwiftTLA
import SwiftTLAModelExpansion

// GenerateModels --out DIR [--types FILE.tlatypes]... MODEL.swifttla...
//
// The ONE driver of a build-tool-plugin design: it expands every model file of a target with the same
// expansion code the compiler plugin runs (the public `*Expansion` protocols of SwiftTLAModelExpansion),
// and writes plain Swift. With `--types`, the shared declarations are given to EVERY model's expansion,
// as if each model declared them, and their expanded form is then hoisted to module level once.

struct ModelMacro: ModelExpansion { static let formalModules: [String: TLASpec] = [:] }
struct AuthoredConfigurationMacro: AuthoredConfigurationExpansion {}
struct ConfigurationDomainMacro: ConfigurationDomainExpansion {}
struct AuthoredStateMacro: AuthoredStateExpansion {}
struct FormalNameMacro: FormalNameExpansion {}
struct EffectsMacro: EffectsExpansion {}
struct FiniteEnumMacro: FiniteEnumExpansion {}
struct ValueEnumMacro: ValueEnumExpansion {}
struct RecordValueMacro: RecordValueExpansion {}
struct SpecExpressionMacro: SpecExpressionExpansion {}

// The same table as `MacroExpansionHost.macros` (package access, so repeated here).
let macros: [String: MacroSpec] = [
    "TLAModel": MacroSpec(type: ModelMacro.self, conformances: ["ModelDefinition", "StateMachine", "ConfiguredGeneratedModel"]),
    "_TLAActionPayloads": MacroSpec(type: ModelMacro.self),
    "_TLAFiniteEnum": MacroSpec(type: FiniteEnumMacro.self, conformances: ["FiniteTLAValueDomain"]),
    "_TLAValueEnum": MacroSpec(type: ValueEnumMacro.self),
    "_TLARecordValue": MacroSpec(type: RecordValueMacro.self, conformances: ["_GeneratedRecordValue"]),
    "_TLAState": MacroSpec(type: AuthoredStateMacro.self, conformances: ["_AuthoredModelState"]),
    "_TLAConfiguration": MacroSpec(type: AuthoredConfigurationMacro.self, conformances: ["_AuthoredConfiguration"]),
    "TLAName": MacroSpec(type: FormalNameMacro.self),
    "TLADomain": MacroSpec(type: ConfigurationDomainMacro.self),
    "TLAEffects": MacroSpec(type: EffectsMacro.self),
    "spec": MacroSpec(type: SpecExpressionMacro.self),
]

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("GenerateModels: error: \(message)\n".utf8))
    exit(1)
}

var arguments = Array(CommandLine.arguments.dropFirst())
var output: String?
var typeFiles: [String] = []
var modelFiles: [String] = []
while !arguments.isEmpty {
    let argument = arguments.removeFirst()
    switch argument {
    case "--out": output = arguments.isEmpty ? nil : arguments.removeFirst()
    case "--types": if !arguments.isEmpty { typeFiles.append(arguments.removeFirst()) }
    default: modelFiles.append(argument)
    }
}
guard let output else { fail("usage: GenerateModels --out DIR [--types FILE]... MODEL...") }

func read(_ path: String) -> String {
    guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { fail("cannot read \(path)") }
    return text
}

func typeName(_ decl: DeclSyntax) -> String? {
    decl.as(EnumDeclSyntax.self)?.name.text ?? decl.as(StructDeclSyntax.self)?.name.text
}

// The shared declarations, in the order written.
let sharedFiles = typeFiles.sorted().map { Parser.parse(source: read($0)) }
let sharedDecls = sharedFiles.flatMap { $0.statements.compactMap { $0.item.as(DeclSyntax.self) }.filter { typeName($0) != nil } }
let sharedNames = Set(sharedDecls.compactMap(typeName))
let sharedImports = sharedFiles.flatMap { $0.statements.compactMap { $0.item.as(ImportDeclSyntax.self)?.trimmedDescription } }

func isModel(_ decl: EnumDeclSyntax) -> Bool {
    decl.attributes.contains { $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription == "TLAModel" }
}

/// Gives the model the shared declarations as its first members, as if it declared them itself.
func insertingShared(into file: SourceFileSyntax) -> SourceFileSyntax {
    guard !sharedDecls.isEmpty else { return file }
    let items = file.statements.map { item -> CodeBlockItemSyntax in
        guard let model = item.item.as(EnumDeclSyntax.self), isModel(model) else { return item }
        let added = sharedDecls.map { MemberBlockItemSyntax(decl: $0.with(\.leadingTrivia, .newlines(2))) }
        return item.with(\.item, .decl(DeclSyntax(model.with(\.memberBlock.members,
            MemberBlockItemListSyntax(added + Array(model.memberBlock.members))))))
    }
    return file.with(\.statements, CodeBlockItemListSyntax(items))
}

/// Rewrites `Model.Node` to `Node` for a hoisted shared type. The emitter qualifies nested type names in a few
/// places (the `_SetIdentity` typealiases); a real driver would tell the compiler the type is top-level instead.
final class UnqualifyShared: SyntaxRewriter {
    let models: Set<String>
    init(models: Set<String>) { self.models = models }
    override func visit(_ node: MemberTypeSyntax) -> TypeSyntax {
        guard let base = node.baseType.as(IdentifierTypeSyntax.self), models.contains(base.name.identifier?.name ?? base.name.text),
              let name = node.name.identifier?.name, sharedNames.contains(name) else { return super.visit(node) }
        return TypeSyntax(IdentifierTypeSyntax(name: .identifier(name)).with(\.leadingTrivia, node.leadingTrivia)
            .with(\.trailingTrivia, node.trailingTrivia))
    }
}

/// Removes the expanded shared declarations from the model, and returns them with the model prefix dropped.
func hoistingShared(from file: SourceFileSyntax) -> (SourceFileSyntax, [String]) {
    guard !sharedNames.isEmpty else { return (file, []) }
    var hoisted: [String] = []
    var models: Set<String> = []
    var items: [CodeBlockItemSyntax] = []
    for item in file.statements {
        if let model = item.item.as(EnumDeclSyntax.self), model.memberBlock.members.contains(where: {
            typeName($0.decl).map(sharedNames.contains) ?? false
        }) {
            models.insert(model.name.text)
            let kept = model.memberBlock.members.filter { member in
                guard let name = typeName(member.decl), sharedNames.contains(name) else { return true }
                hoisted.append(member.decl.trimmedDescription)
                return false
            }
            items.append(item.with(\.item, .decl(DeclSyntax(model.with(\.memberBlock.members, kept)))))
            continue
        }
        if let ext = item.item.as(ExtensionDeclSyntax.self), let member = ext.extendedType.as(MemberTypeSyntax.self),
           sharedNames.contains(member.name.text),
           let base = member.baseType.as(IdentifierTypeSyntax.self)?.name.text, models.contains(base) {
            hoisted.append(ext.with(\.extendedType, TypeSyntax(IdentifierTypeSyntax(name: member.name))).trimmedDescription)
            continue
        }
        items.append(item)
    }
    let unqualified = UnqualifyShared(models: models).rewrite(file.with(\.statements, CodeBlockItemListSyntax(items)))
    return (unqualified.as(SourceFileSyntax.self)!, hoisted)
}

var firstHoisted: (model: String, text: [String])?
for path in modelFiles.sorted() {
    let url = URL(fileURLWithPath: path)
    let parsed = Parser.parse(source: read(path))
    guard !parsed.hasError else { fail("\(url.lastPathComponent) does not parse") }
    let file = insertingShared(into: parsed)
    let context = BasicMacroExpansionContext(
        sourceFiles: [file: .init(moduleName: "Models", fullFilePath: url.lastPathComponent)])
    let expanded = file.expand(macroSpecs: macros, contextGenerator: { node in
        BasicMacroExpansionContext(sharingWith: context, lexicalContext: node.allMacroLexicalContexts())
    }, indentationWidth: .spaces(4))
    let errors = context.diagnostics.filter { $0.diagMessage.severity == .error }
    guard errors.isEmpty else { fail(errors.map { "\(url.lastPathComponent): \($0.message)" }.joined(separator: "\n")) }
    guard let expandedFile = expanded.as(SourceFileSyntax.self) else { fail("expansion is not a file") }
    let (result, hoisted) = hoistingShared(from: expandedFile)
    if let first = firstHoisted {
        // A shared type is only shareable if every model expands it to the same code.
        guard first.text == hoisted else {
            fail("the shared types expand differently in \(first.model) and \(url.lastPathComponent)")
        }
    } else if !hoisted.isEmpty {
        firstHoisted = (url.lastPathComponent, hoisted)
    }
    let name = url.deletingPathExtension().lastPathComponent + ".swift"
    let text = "// Generated by GenerateModels from \(url.lastPathComponent). Do not edit.\n" + result.description
    do { try text.write(toFile: output + "/" + name, atomically: true, encoding: .utf8) } catch { fail("cannot write \(name)") }
}
if !typeFiles.isEmpty {
    let text = "// Generated by GenerateModels: the shared types, expanded once for every model. Do not edit.\n"
        + Set(sharedImports).sorted().joined(separator: "\n") + "\n\n" + (firstHoisted?.text ?? []).joined(separator: "\n\n") + "\n"
    do { try text.write(toFile: output + "/SharedTypes.swift", atomically: true, encoding: .utf8) } catch { fail("cannot write") }
}
