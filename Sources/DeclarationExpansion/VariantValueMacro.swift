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
        let access = variantAccessPrefix(variant, in: context)
        let tagField = String(reflecting: tagFieldName(variant))
        return taggedElements(variant).compactMap { element, tag -> DeclSyntax? in
            let parameters = Array(element.parameterClause?.parameters ?? [])
            guard !parameters.isEmpty else { return nil }
            let labels = labels(parameters)
            let spelled = parameters.enumerated().map { index, parameter in
                let label = labels.isEmpty ? "_" : "`\(labels[index])`"
                return "\(label) _payload\(index): some SwiftTLA.TypedExpression<\(parameter.type.trimmedDescription)>"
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
            return """
            @_disfavoredOverload
            \(raw: access)static func `\(raw: element.name.text)`(\(raw: spelled.joined(separator: ", "))) -> SwiftTLA.Expr<Self> {
                SwiftTLA.Expr(.recordLiteral(.init(orderedFields: [\(raw: fields.joined(separator: ", "))])))
            }
            """
        }
    }

    /// The field that holds each case's tag: the enum's `@TLATag` literal, or `tag`.
    static func tagFieldName(_ variant: EnumDeclSyntax) -> String {
        for attribute in variant.attributes.compactMap({ $0.as(AttributeSyntax.self) })
        where SourceDeclarationTypes.attributeName(attribute) == "TLATag" {
            if let field = attribute.arguments?.as(LabeledExprListSyntax.self)?.first?.expression
                .as(StringLiteralExprSyntax.self)?.representedLiteralValue { return field }
        }
        return CompiledVariantCase.defaultTagField
    }

    /// Each case with its tag: its `@TLAName` literal, or the case name.
    static func taggedElements(_ variant: EnumDeclSyntax) -> [(EnumCaseElementSyntax, String)] {
        variant.memberBlock.members.compactMap { $0.decl.as(EnumCaseDeclSyntax.self) }.flatMap { declaration in
            declaration.elements.map { ($0, SourceDeclarationTypes.modelValueName(of: $0, in: declaration)) }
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
        let access = variantAccessPrefix(variant, in: context)
        let tagged = taggedElements(variant)
        let elements = tagged.map(\.0)
        guard !elements.isEmpty else { throw ModelMacroError.emptyValueEnum }
        let ownName = variant.name.text
        let tagField = tagFieldName(variant)
        var encodings: [String] = []
        var decodings: [String] = []
        for (element, tag) in tagged {
            let parameters = Array(element.parameterClause?.parameters ?? [])
            encodings.append(encoding(element, parameters, tag: tag, tagField: tagField))
            decodings.append(decoding(element, parameters, tag: tag))
        }
        // The default is the first case whose payload does not hold the enum itself, so it is a finite value.
        let base = elements.first { element in
            !(element.parameterClause?.parameters ?? []).contains { parameter in
                parameter.type.tokens(viewMode: .sourceAccurate).contains { $0.text == ownName }
            }
        } ?? elements[0]
        let tag = String(reflecting: tagField)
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
        """), try queuedValueExtension(of: type, tagged.map(\.0), access: access)]
    }

    /// The enum's compact form in the checker's queue: the case's position, then its payload in order.
    private static func queuedValueExtension(of type: some TypeSyntaxProtocol, _ elements: [EnumCaseElementSyntax],
                                             access: String) throws -> ExtensionDeclSyntax {
        var encodings: [String] = []
        var decodings: [String] = []
        for (index, element) in elements.enumerated() {
            let parameters = Array(element.parameterClause?.parameters ?? [])
            let labels = labels(parameters)
            let bound = parameters.indices.map { "_payload\($0)" }
            let pattern = bound.isEmpty ? "" : "(\(bound.map { "let \($0)" }.joined(separator: ", ")))"
            let writes = bound.map { "try SwiftTLA._queuedEncode(\($0), into: &writer)" }
            encodings.append((["case .`\(element.name.text)`\(pattern):", "writer._writeCase(\(index))"] + writes)
                .joined(separator: "\n"))
            let reads = parameters.indices.map { position in
                (labels.isEmpty ? "" : "\(labels[position]): ") + "try SwiftTLA._queuedDecode(from: &reader)"
            }
            decodings.append("case \(index): return .`\(element.name.text)`"
                + (reads.isEmpty ? "" : "(\(reads.joined(separator: ", ")))"))
        }
        return try ExtensionDeclSyntax("""
        extension \(type.trimmed): SwiftTLA._QueuedValue {
            \(raw: access)func _queuedEncode(into writer: inout SwiftTLA._QueuedStateWriter) throws {
                switch self {
                \(raw: encodings.joined(separator: "\n"))
                }
            }
            \(raw: access)static func _queuedDecode(from reader: inout SwiftTLA._QueuedStateReader) throws -> Self {
                switch try reader._readCase() {
                \(raw: decodings.joined(separator: "\n"))
                default: throw SwiftTLA._QueuedStateDecodingError.malformed
                }
            }
        }
        """)
    }

    static func labels(_ parameters: [EnumCaseParameterSyntax]) -> [String] {
        parameters.compactMap { $0.firstName?.sourceIdentifierName }
    }

    /// `Self.node` or, for a labelled case, `Self.node(left:key:right:)`.
    private static func constructor(_ element: EnumCaseElementSyntax, _ parameters: [EnumCaseParameterSyntax]) -> String {
        let labels = labels(parameters)
        return "Self." + element.name.text + (labels.isEmpty ? "" : "(" + labels.map { "\($0):" }.joined() + ")")
    }

    private static func encoding(_ element: EnumCaseElementSyntax, _ parameters: [EnumCaseParameterSyntax],
                                 tag: String, tagField: String) -> String {
        let labels = labels(parameters)
        let bound = parameters.indices.map { "_payload\($0)" }
        var fields = [".init(\(String(reflecting: tagField)), .string(\(String(reflecting: tag))))"]
        if !labels.isEmpty {
            fields += zip(labels, bound).map { ".init(\(String(reflecting: $0)), \($1).tlaValue)" }
        } else if !bound.isEmpty {
            fields.append(".init(\(String(reflecting: CompiledVariantCase.valuesField)), "
                + ".tuple([\(bound.map { "\($0).tlaValue" }.joined(separator: ", "))]))")
        }
        let pattern = bound.isEmpty ? "" : "(\(bound.map { "let \($0)" }.joined(separator: ", ")))"
        return "case .\(element.name.text)\(pattern): return .record(SwiftTLA.TLARecord([\(fields.joined(separator: ", "))]))"
    }

    private static func decoding(_ element: EnumCaseElementSyntax, _ parameters: [EnumCaseParameterSyntax],
                                 tag: String) -> String {
        let caseName = String(reflecting: tag)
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
