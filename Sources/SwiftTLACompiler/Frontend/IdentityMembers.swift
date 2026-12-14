import SwiftTLACompilerSupport
import SwiftParser
import SwiftSyntax

/// The one writer of `==` and `hash(into:)` for model values: the authored State, Configuration and Action,
/// and the generated Snapshot and Action. A caller says how each stored value compares; this writes both bodies.
package enum IdentityMembers {
    /// How one stored value is compared and hashed. `equal` reads two values; `hash` feeds one into `hasher`.
    package struct Comparison {
        let equal: (String, String) -> String
        let hash: (String) -> String

        package init(equal: @escaping (String, String) -> String, hash: @escaping (String) -> String) {
            self.equal = equal
            self.hash = hash
        }

        /// Swift `==` and `hash(into:)`.
        package static var swift: Self { Self(equal: { "\($0) == \($1)" }, hash: { "hasher.combine(\($0))" }) }
        /// A value whose type holds source nominals is compared by its formal identity, not by Swift `==`.
        package static var formal: Self {
            Self(equal: { "SwiftTLA._formalValuesEqual(\($0), \($1))" }, hash: { "SwiftTLA._combineFormalHash(\($0), into: &hasher)" })
        }
    }

    private static func argument(_ label: String, in attribute: AttributeSyntax) -> ExprSyntax? {
        attribute.arguments?.as(LabeledExprListSyntax.self)?.first { $0.label?.text == label }?.expression
    }

    package static func fields(in attribute: AttributeSyntax) -> Set<String> {
        Set(argument("formalIdentityFields", in: attribute)?.as(ArrayExprSyntax.self)?.elements.compactMap {
            $0.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue
        } ?? [])
    }

    package static func payloads(in attribute: AttributeSyntax) -> [String: Set<Int>] {
        guard let pairs = argument("formalIdentityPayloads", in: attribute)?.as(DictionaryExprSyntax.self)?
            .content.as(DictionaryElementListSyntax.self) else { return [:] }
        var result: [String: Set<Int>] = [:]
        for pair in pairs {
            guard let name = pair.key.as(StringLiteralExprSyntax.self)?.representedLiteralValue,
                  let indices = pair.value.as(ArrayExprSyntax.self) else { continue }
            result[name] = Set(indices.elements.compactMap {
                $0.expression.as(IntegerLiteralExprSyntax.self).flatMap { Int($0.literal.text) }
            })
        }
        return result
    }

    /// The bodies for a struct whose stored values are `fields`, each named by its path from the value.
    package static func structBodies(_ fields: [(path: String, comparison: Comparison)]) -> (equality: String, hashing: String) {
        let equality = fields.map { "guard \($0.comparison.equal("lhs." + $0.path, "rhs." + $0.path)) else { return false }" }
        return ((equality + ["return true"]).joined(separator: "\n"),
                fields.map { $0.comparison.hash("self." + $0.path) }.joined(separator: "\n"))
    }

    /// The bodies for an enum with `cases`, each with the comparison of each payload in order.
    package static func enumBodies(_ cases: [(name: String, payloads: [Comparison])]) -> (equality: String, hashing: String) {
        func pattern(_ name: String, _ count: Int, _ prefix: String) -> String {
            "." + name + (count == 0 ? "" : "(" + (0..<count).map { "let \(prefix)\($0)" }.joined(separator: ", ") + ")")
        }
        var equal: [String] = []
        var hash: [String] = []
        for (ordinal, item) in cases.enumerated() {
            let pairs = item.payloads.enumerated().map { $0.element.equal("_lhs\($0.offset)", "_rhs\($0.offset)") }
            equal.append("case (\(pattern(item.name, item.payloads.count, "_lhs")), \(pattern(item.name, item.payloads.count, "_rhs"))):"
                + " return " + (pairs.isEmpty ? "true" : pairs.joined(separator: " && ")))
            let fields = item.payloads.enumerated().map { $0.element.hash("_value\($0.offset)") }
            hash.append("case \(pattern(item.name, item.payloads.count, "_value")):\nhasher.combine(\(ordinal))\n"
                + fields.joined(separator: "\n"))
        }
        if cases.count > 1 { equal.append("default: return false") }
        return ("switch (lhs, rhs) {\n" + equal.joined(separator: "\n") + "\n}",
                "switch self {\n" + hash.joined(separator: "\n") + "\n}")
    }

    /// `==` and `hash(into:)` of an authored State or Configuration whose `formalFields` hold source nominals.
    package static func record(fields: [String], formalFields: Set<String>) -> [DeclSyntax] {
        guard !formalFields.isEmpty else { return [] }
        let bodies = structBodies(fields.map { ("`\($0)`", formalFields.contains($0) ? .formal : .swift) })
        return members(bodies)
    }

    /// `==` and `hash(into:)` of an authored Action whose `formalPayloads` hold source nominals.
    package static func actions(_ action: EnumDeclSyntax, formalPayloads: [String: Set<Int>]) -> [DeclSyntax] {
        guard !formalPayloads.isEmpty else { return [] }
        let cases = action.memberBlock.members.compactMap { $0.decl.as(EnumCaseDeclSyntax.self) }.flatMap(\.elements)
        return members(enumBodies(cases.map { item in
            let name = item.name.sourceIdentifierName
            let count = item.parameterClause?.parameters.count ?? 0
            return ("`\(name)`", (0..<count).map { formalPayloads[name]?.contains($0) == true ? .formal : .swift })
        }))
    }

    package static func members(_ bodies: (equality: String, hashing: String)) -> [DeclSyntax] {
        let syntax = Parser.parse(source: """
            public static func == (lhs: Self, rhs: Self) -> SwiftTLA.TLAValue.BooleanLiteralType {
            \(bodies.equality)
            }
            public func hash(into hasher: inout SwiftTLA._NativeMachineOperations.StateHasher) {
            \(bodies.hashing)
            }
            """)
        return syntax.statements.compactMap { $0.item.as(DeclSyntax.self) }
    }
}
