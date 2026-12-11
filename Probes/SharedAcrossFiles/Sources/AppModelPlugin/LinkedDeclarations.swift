import ProbeKit
import SharedFormal
import SwiftParser
import SwiftSyntax

/// The declarations this plugin LINKS. Swift's dependency rules guarantee `SharedFormal` is built
/// (for the host) before this plugin, and the plugin before any target that uses `@AppModel`.
/// This list is the ONE way a library or shared type enters a model's expansion.
enum LinkedDeclarations {
    static var libraries: [any TLALibraryDeclaration.Type] { [Tally.self] }
    static var sharedTypes: [any TLASharedType.Type] { [CacheState.self, Node.self] }

    struct Function {
        let library: String
        let name: String
        let parameters: [(label: String, type: String)]
        let result: String
        let body: ExprSyntax
    }

    struct Record { let name: String; let fields: [(name: String, type: String)] }
    struct Enumeration { let name: String; let cases: [(name: String, raw: String)] }

    /// Parsed once per plugin process: a pure function of the linked declarations' text.
    static let functions: [String: Function] = {
        var table: [String: Function] = [:]
        for library in libraries {
            guard let declaration = Parser.parse(source: library._tlaSource).statements.first?.item.as(EnumDeclSyntax.self)
            else { continue }
            for function in declaration.memberBlock.members.compactMap({ $0.decl.as(FunctionDeclSyntax.self) }) {
                guard let result = function.signature.returnClause?.type.trimmedDescription,
                      let body = function.body?.statements.first?.item.as(ExprSyntax.self) else { continue }
                let parameters = function.signature.parameterClause.parameters.map {
                    (label: ($0.secondName ?? $0.firstName).text, type: $0.type.trimmedDescription)
                }
                let key = declaration.name.text + "." + function.name.text
                table[key] = Function(library: declaration.name.text, name: function.name.text,
                    parameters: parameters, result: result, body: body)
            }
        }
        return table
    }()

    static let records: [String: Record] = {
        var table: [String: Record] = [:]
        for type in sharedTypes {
            guard let declaration = Parser.parse(source: type._tlaSource).statements.first?.item.as(StructDeclSyntax.self)
            else { continue }
            let fields = declaration.memberBlock.members.compactMap { $0.decl.as(VariableDeclSyntax.self) }.flatMap {
                $0.bindings.compactMap { binding -> (name: String, type: String)? in
                    guard let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text,
                          let type = binding.typeAnnotation?.type.trimmedDescription else { return nil }
                    return (name, type)
                }
            }
            table[declaration.name.text] = Record(name: declaration.name.text, fields: fields)
        }
        return table
    }()

    static let enumerations: [String: Enumeration] = {
        var table: [String: Enumeration] = [:]
        for type in sharedTypes {
            guard let declaration = Parser.parse(source: type._tlaSource).statements.first?.item.as(EnumDeclSyntax.self)
            else { continue }
            let cases = declaration.memberBlock.members.compactMap { $0.decl.as(EnumCaseDeclSyntax.self) }.flatMap {
                $0.elements.map { element in
                    (name: element.name.text,
                     raw: element.rawValue?.value.as(StringLiteralExprSyntax.self)?.representedLiteralValue ?? element.name.text)
                }
            }
            table[declaration.name.text] = Enumeration(name: declaration.name.text, cases: cases)
        }
        return table
    }()
}
