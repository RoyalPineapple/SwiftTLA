import SwiftParser
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftTLA

/// The same tagged record witnesses serve authored variants and generated model inputs and replies.
package enum VariantValueMembers {
    package static let defaultTag = CompiledVariantCase.defaultTagField
    /// The field that holds each case's tag: the enum's `@TLATag` literal, or `tag`.
    package static func tagFieldName(_ variant: EnumDeclSyntax) -> String {
        for attribute in variant.attributes.compactMap({ $0.as(AttributeSyntax.self) })
        where SourceDeclarationTypes.attributeName(attribute) == "TLATag" {
            if let field = attribute.arguments?.as(LabeledExprListSyntax.self)?.first?.expression
                .as(StringLiteralExprSyntax.self)?.representedLiteralValue { return field }
        }
        return defaultTag
    }

    /// Each case with its tag: its `@TLAName` literal, or the case name.
    package static func taggedElements(_ variant: EnumDeclSyntax) -> [(EnumCaseElementSyntax, String)] {
        variant.memberBlock.members.compactMap { $0.decl.as(EnumCaseDeclSyntax.self) }.flatMap { declaration in
            declaration.elements.map { ($0, SourceDeclarationTypes.modelValueName(of: $0, in: declaration)) }
        }
    }

    /// Constructor spelling and payload layout are already known to the
    /// checked caller. Swift infers the payload types from the constructor.
    package struct Element {
        let name: String
        let tag: String
        let labels: [String]
        let count: Int

        package init(name: String, tag: String, labels: [String], count: Int) {
            self.name = name
            self.tag = tag
            self.labels = labels
            self.count = count
        }

        package init(_ element: EnumCaseElementSyntax, tag: String) {
            let parameters = Array(element.parameterClause?.parameters ?? [])
            self.init(name: element.name.text, tag: tag, labels: VariantValueMembers.labels(parameters), count: parameters.count)
        }
    }

    package static func witnesses(
        of variant: EnumDeclSyntax, access: String, tagged: [(EnumCaseElementSyntax, String)]
    ) throws -> [DeclSyntax] {
        let elements = tagged.map(\.0)
        guard !elements.isEmpty else { throw ModelMacroError.emptyValueEnum }
        let ownName = variant.name.text
        // The default is the first case whose payload does not hold the enum itself, so it is a finite value.
        let base = elements.first { element in
            !(element.parameterClause?.parameters ?? []).contains { parameter in
                parameter.type.tokens(viewMode: .sourceAccurate).contains { $0.text == ownName }
            }
        } ?? elements[0]
        return witnesses(tagField: tagFieldName(variant), elements: tagged.map { Element($0.0, tag: $0.1) },
            base: Element(base, tag: ""), access: access)
    }

    private static func witnesses(tagField: String, elements: [Element], base: Element, access: String) -> [DeclSyntax] {
        let encodings = elements.map { encoding($0, tagField: tagField) }
        let decodings = elements.map(decoding)
        let tag = String(reflecting: tagField)
        let initial: DeclSyntax = """
        \(raw: access)static var defaultValue: Self {
            \(raw: defaultValue(base))
        }
        """
        let value: DeclSyntax = """
        \(raw: access)var tlaValue: SwiftTLA.TLAValue {
            switch self {
            \(raw: encodings.joined(separator: "\n"))
            }
        }
        """
        let decode: DeclSyntax = """
        \(raw: access)init?(formalValue: SwiftTLA.TLAValue) {
            guard case .record(let record) = formalValue, let rawTag = record.value(named: \(raw: tag)),
                  case .string(let tag) = rawTag else { return nil }
            switch tag {
            \(raw: decodings.joined(separator: "\n"))
            default: return nil
            }
        }
        """
        return [initial, value, decode]
    }

    package static func labels(_ parameters: [EnumCaseParameterSyntax]) -> [String] {
        parameters.compactMap { $0.firstName?.sourceIdentifierName }
    }

    /// `Self.node` or, for a labelled case, `Self.node(left:key:right:)`.
    private static func constructor(_ element: Element) -> String {
        let labels = element.labels
        return "Self." + element.name + (labels.isEmpty ? "" : "(" + labels.map { "\($0):" }.joined() + ")")
    }

    private static func encoding(_ element: Element, tagField: String) -> String {
        let labels = element.labels
        let bound = (0..<element.count).map { "_payload\($0)" }
        var fields = [".init(\(String(reflecting: tagField)), .string(\(String(reflecting: element.tag))))"]
        if !labels.isEmpty {
            fields += zip(labels, bound).map { ".init(\(String(reflecting: $0)), \($1).tlaValue)" }
        } else if !bound.isEmpty {
            fields.append(".init(\(String(reflecting: CompiledVariantCase.valuesField)), "
                + ".tuple([\(bound.map { "\($0).tlaValue" }.joined(separator: ", "))]))")
        }
        let pattern = bound.isEmpty ? "" : "(\(bound.map { "let \($0)" }.joined(separator: ", ")))"
        return "case .\(element.name)\(pattern): return .record(SwiftTLA.TLARecord([\(fields.joined(separator: ", "))]))"
    }

    private static func decoding(_ element: Element) -> String {
        let caseName = String(reflecting: element.tag)
        guard element.count > 0 else {
            return "case \(caseName):\nguard record.fields.count == 1 else { return nil }\nself = .\(element.name)"
        }
        let labels = element.labels
        let indices = (0..<element.count)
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
            guard let value = decode(\(constructor(element))) else { return nil }
            self = value
        """
    }

    private static func defaultValue(_ element: Element) -> String {
        guard element.count > 0 else { return "." + element.name }
        let generics = (0..<element.count).map { "P\($0): SwiftTLA.TLAValueType" }.joined(separator: ", ")
        let signature = (0..<element.count).map { "P\($0)" }.joined(separator: ", ")
        let values = (0..<element.count).map { "P\($0).defaultValue" }.joined(separator: ", ")
        return """
        func make<\(generics)>(_ make: (\(signature)) -> Self) -> Self { make(\(values)) }
        return make(\(constructor(element)))
        """
    }

    /// Equality and hashing case by case and payload by payload, as Swift would synthesize them. Written here, they win
    /// over any default a protocol brings (`RawRepresentable` compares raw values), so two values are equal exactly
    /// when their tagged records are.
    package static func identity(_ elements: [Element], access: String) -> String {
        func pattern(_ element: Element, _ prefix: String) -> String {
            let count = element.count
            let bound = (0..<count).map { "let \(prefix)\($0)" }.joined(separator: ", ")
            return "." + element.name + (count == 0 ? "" : "(\(bound))")
        }
        let equal = elements.map { element in
            let count = element.count
            let same = count == 0 ? "true" : (0..<count).map { "l\($0) == r\($0)" }.joined(separator: " && ")
            return "case (\(pattern(element, "l")), \(pattern(element, "r"))): \(same)"
        }
        let hash = elements.enumerated().map { index, element in
            let count = element.count
            let combine = (0..<count).map { "hasher.combine(p\($0))" }
            return "case \(pattern(element, "p")):\n" + (["hasher.combine(\(index))"] + combine).joined(separator: "\n")
        }
        // A `default` that can never run is a warning, and some builds treat warnings as errors.
        let otherwise = elements.count > 1 ? "\ndefault: false" : ""
        return """
        \(access)static func == (lhs: Self, rhs: Self) -> SwiftTLA._NativeMachineOperations.Equality {
            switch (lhs, rhs) {
            \(equal.joined(separator: "\n"))\(otherwise)
            }
        }
        \(access)func hash(into hasher: inout SwiftTLA._NativeMachineOperations.StateHasher) {
            switch self {
            \(hash.joined(separator: "\n"))
            }
        }
        """
    }

    /// Emit one conformance per stored family, after the target has resolved
    /// all its bindings. The original enum may live in another source file.
    package static func storedValue(
        type: String, elements: [Element], tagField: String?, needsHash: Bool, access: String
    ) -> String {
        guard let base = elements.first else { return "" }
        let hash = needsHash ? ", Swift.Hashable" : ""
        let members: String
        if let tagField {
            members = witnesses(tagField: tagField, elements: elements, base: base, access: access)
                .map(\.trimmedDescription).joined(separator: "\n")
        } else {
            // The public case spelling is independent of Machine.Action's
            // formal raw value. This also covers a reply with no payloads.
            let tags = elements.map { ($0.name, String(reflecting: $0.tag)) }
            let encodings = tags.map { "case .\($0.0): .string(\($0.1))" }.joined(separator: "\n")
            let decodings = tags.map { "case .string(\($0.1)): self = .\($0.0)" }.joined(separator: "\n")
            members = """
                \(access)static var defaultValue: Self { .\(base.name) }
                \(access)var tlaValue: SwiftTLA.TLAValue {
                    switch self {
                    \(encodings)
                    }
                }
                \(access)init?(formalValue: SwiftTLA.TLAValue) {
                    switch formalValue {
                    \(decodings)
                    default: return nil
                    }
                }
                """
        }
        let equality = needsHash ? identity(elements, access: access) : ""
        return """
            extension \(type): SwiftTLA.TLAValueType\(hash) {
                \(members)
                \(equality)
            }

            """
    }
}
