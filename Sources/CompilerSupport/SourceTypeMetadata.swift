import SwiftTLA
import SwiftSyntax
import SwiftSyntaxBuilder
import Foundation

/// One enum declaration shared by source parsing and type resolution.
package struct SourceEnum: Sendable {
    package let typeName: String
    package let cases: [(name: String, value: TLAValue)]
    package let finiteValues: [TLAValue]
    package let isFiniteDomain: Bool
    package var ownsSetIdentity = false
    package let supportsOptional: Bool

    package init(typeName: String, cases: [(name: String, value: TLAValue)] = [],
                 finiteValues: [TLAValue]? = nil, isFiniteDomain: Bool = false, supportsOptional: Bool = false) {
        self.typeName = typeName
        self.cases = cases
        self.finiteValues = finiteValues ?? cases.map(\.value)
        self.isFiniteDomain = isFiniteDomain
        self.supportsOptional = supportsOptional
    }

    package var stringRawValues: [(TLAValue, String)]? {
        var result: [(TLAValue, String)] = []
        for entry in cases {
            switch entry.value {
            case .string(let raw), .constant(let raw): result.append((entry.value, raw))
            default: return nil
            }
        }
        return result.isEmpty ? nil : result
    }

    package func value(named name: String) -> TLAValue? {
        cases.first { $0.name == name }?.value
    }
}

package struct SourceTypeMetadata: Sendable {
    package let aliases: [String: TypeSyntax]
    package let structs: [String: StructDeclSyntax]
    /// Qualified spellings of model-owned structs, keyed to their declaration entries.
    package let structQualifications: [String: String]
    package let enums: [SourceEnum]
    /// The enums whose cases carry payloads, by name.
    package let variants: [String: SourceVariantEnum]
    package let actionNamespace: String?
    /// The model's type parameters, such as `Key` in `enum Closure<Key: Hashable & Sendable>`.
    package let typeParameters: [String]
    package init(aliases: [String: TypeSyntax] = [:],
                 structs: [String: StructDeclSyntax] = [:], enums: [SourceEnum] = [], actionNamespace: String? = nil,
                 typeParameters: [String] = [], variants: [String: SourceVariantEnum] = [:],
                 structQualifications: [String: String] = [:]) {
        self.aliases = aliases
        self.structs = structs
        self.structQualifications = structQualifications
        self.enums = enums
        self.variants = variants
        self.actionNamespace = actionNamespace
        self.typeParameters = typeParameters
    }
}
