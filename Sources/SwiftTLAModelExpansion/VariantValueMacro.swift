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
/// nested types. Equality and hashing stay Swift's synthesized ones (the type declares `Hashable`), which are
/// structural: two values are equal exactly when their tagged records are.
public protocol VariantValueExpansion: ExtensionMacro {}

extension VariantValueExpansion {
    public static func expansion(
        of node: AttributeSyntax,
        attachedTo declaration: some DeclGroupSyntax,
        providingExtensionsOf type: some TypeSyntaxProtocol,
        conformingTo protocols: [TypeSyntax],
        in context: some MacroExpansionContext
    ) throws -> [ExtensionDeclSyntax] {
        guard let variant = declaration.as(EnumDeclSyntax.self) else { return [] }
        let access = variantAccessPrefix(variant, in: context)
        let elements = variant.memberBlock.members.compactMap { $0.decl.as(EnumCaseDeclSyntax.self) }.flatMap(\.elements)
        guard !elements.isEmpty else { throw ModelMacroError.emptyValueEnum }
        let ownName = variant.name.text
        var encodings: [String] = []
        var decodings: [String] = []
        for element in elements {
            let parameters = Array(element.parameterClause?.parameters ?? [])
            encodings.append(encoding(element, parameters))
            decodings.append(decoding(element, parameters))
        }
        // The default is the first case whose payload does not hold the enum itself, so it is a finite value.
        let base = elements.first { element in
            !(element.parameterClause?.parameters ?? []).contains { parameter in
                parameter.type.tokens(viewMode: .sourceAccurate).contains { $0.text == ownName }
            }
        } ?? elements[0]
        let tag = String(reflecting: CompiledVariantCase.tagField)
        return [try ExtensionDeclSyntax("""
        extension \(type.trimmed): SwiftTLA.TLAValueType {
            \(raw: access)static var defaultValue: Self {
                \(raw: defaultValue(base))
            }
            \(raw: access)var tlaValue: SwiftTLA.TLAValue {
                switch self {
                \(raw: encodings.joined(separator: "\n"))
                }
            }
            \(raw: access)init?(formalValue: SwiftTLA.TLAValue) {
                guard case .record(let record) = formalValue, let rawTag = record.value(named: \(raw: tag)),
                      case .string(let tag) = rawTag else { return nil }
                switch tag {
                \(raw: decodings.joined(separator: "\n"))
                default: return nil
                }
            }
        }
        """)]
    }

    private static func labels(_ parameters: [EnumCaseParameterSyntax]) -> [String] {
        parameters.compactMap { $0.firstName?.sourceIdentifierName }
    }

    /// `Self.node` or, for a labelled case, `Self.node(left:key:right:)`.
    private static func constructor(_ element: EnumCaseElementSyntax, _ parameters: [EnumCaseParameterSyntax]) -> String {
        let labels = labels(parameters)
        return "Self." + element.name.text + (labels.isEmpty ? "" : "(" + labels.map { "\($0):" }.joined() + ")")
    }

    private static func encoding(_ element: EnumCaseElementSyntax, _ parameters: [EnumCaseParameterSyntax]) -> String {
        let labels = labels(parameters)
        let bound = parameters.indices.map { "_payload\($0)" }
        var fields = [".init(\(String(reflecting: CompiledVariantCase.tagField)), "
            + ".string(\(String(reflecting: element.name.sourceIdentifierName))))"]
        if !labels.isEmpty {
            fields += zip(labels, bound).map { ".init(\(String(reflecting: $0)), \($1).tlaValue)" }
        } else if !bound.isEmpty {
            fields.append(".init(\(String(reflecting: CompiledVariantCase.valuesField)), "
                + ".tuple([\(bound.map { "\($0).tlaValue" }.joined(separator: ", "))]))")
        }
        let pattern = bound.isEmpty ? "" : "(\(bound.map { "let \($0)" }.joined(separator: ", ")))"
        return "case .\(element.name.text)\(pattern): return .record(SwiftTLA.TLARecord([\(fields.joined(separator: ", "))]))"
    }

    private static func decoding(_ element: EnumCaseElementSyntax, _ parameters: [EnumCaseParameterSyntax]) -> String {
        let caseName = String(reflecting: element.name.sourceIdentifierName)
        guard !parameters.isEmpty else {
            return "case \(caseName):\nguard record.fields.count == 1 else { return nil }\nself = .\(element.name.text)"
        }
        let labels = labels(parameters)
        let indices = parameters.indices
        let raws = labels.isEmpty
            ? indices.map { "values[\($0)]" }
            : labels.map { "record.value(named: \(String(reflecting: $0)))" }
        let tuple = labels.isEmpty
            ? "guard let rawValues = record.value(named: \(String(reflecting: CompiledVariantCase.valuesField))), "
                + "case .tuple(let values) = rawValues, values.count == \(indices.count) else { return nil }\n"
            : ""
        let reads = raws.enumerated().map { index, raw in
            labels.isEmpty ? "let payload\(index) = P\(index)(formalValue: \(raw))"
                : "let raw\(index) = \(raw), let payload\(index) = P\(index)(formalValue: raw\(index))"
        }
        let generics = indices.map { "P\($0): SwiftTLA.TLAValueType" }.joined(separator: ", ")
        let signature = indices.map { "P\($0)" }.joined(separator: ", ")
        let fieldCount = labels.isEmpty ? 2 : 1 + labels.count
        return """
        case \(caseName):
            guard record.fields.count == \(fieldCount) else { return nil }
            \(tuple)func decode<\(generics)>(_ make: (\(signature)) -> Self) -> Self? {
                guard \(reads.joined(separator: ", ")) else { return nil }
                return make(\(indices.map { "payload\($0)" }.joined(separator: ", ")))
            }
            guard let value = decode(\(constructor(element, parameters))) else { return nil }
            self = value
        """
    }

    private static func defaultValue(_ base: EnumCaseElementSyntax) -> String {
        let parameters = Array(base.parameterClause?.parameters ?? [])
        guard !parameters.isEmpty else { return "." + base.name.text }
        let generics = parameters.indices.map { "P\($0): SwiftTLA.TLAValueType" }.joined(separator: ", ")
        let signature = parameters.indices.map { "P\($0)" }.joined(separator: ", ")
        let values = parameters.indices.map { "P\($0).defaultValue" }.joined(separator: ", ")
        return """
        func make<\(generics)>(_ make: (\(signature)) -> Self) -> Self { make(\(values)) }
        return make(\(constructor(base, parameters)))
        """
    }

    private static func variantAccessPrefix(_ variant: EnumDeclSyntax, in context: some MacroExpansionContext) -> String {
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
