import SwiftParser
import SwiftSyntax

package enum AuthoredIdentityMembers {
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

    package static func record(fields: [String], formalFields: Set<String>) -> [DeclSyntax] {
        guard !formalFields.isEmpty else { return [] }
        let equality = fields.map { name in
            formalFields.contains(name) ? formalEquality("lhs.`\(name)`", "rhs.`\(name)`") : "lhs.`\(name)` == rhs.`\(name)`"
        }.joined(separator: " && ")
        let hashing = fields.map { name in
            formalFields.contains(name) ? formalHash("self.`\(name)`") : "hasher.combine(self.`\(name)`)"
        }.joined(separator: "\n")
        return members(equality: "return " + equality, hashing: hashing)
    }

    package static func actions(_ action: EnumDeclSyntax, formalPayloads: [String: Set<Int>]) -> [DeclSyntax] {
        guard !formalPayloads.isEmpty else { return [] }
        let cases = action.memberBlock.members.compactMap { $0.decl.as(EnumCaseDeclSyntax.self) }.flatMap(\.elements)
        func pattern(_ name: String, _ count: Int, _ prefix: String) -> String {
            ".`\(name)`" + (count == 0 ? "" : "(" + (0..<count).map { "let \(prefix)\($0)" }.joined(separator: ", ") + ")")
        }
        var equal: [String] = []
        var hash: [String] = []
        for (ordinal, item) in cases.enumerated() {
            let name = item.name.sourceIdentifierName
            let count = item.parameterClause?.parameters.count ?? 0
            let pairs = (0..<count).map { index in
                formalPayloads[name]?.contains(index) == true
                    ? formalEquality("_lhs\(index)", "_rhs\(index)") : "_lhs\(index) == _rhs\(index)"
            }
            equal.append("case (\(pattern(name, count, "_lhs")), \(pattern(name, count, "_rhs"))):"
                + " return " + (pairs.isEmpty ? "true" : pairs.joined(separator: " && ")))
            let fields = (0..<count).map { index in
                formalPayloads[name]?.contains(index) == true
                    ? formalHash("_value\(index)") : "hasher.combine(_value\(index))"
            }
            hash.append("case \(pattern(name, count, "_value")):\nhasher.combine(\(ordinal))\n"
                + fields.joined(separator: "\n"))
        }
        if cases.count > 1 { equal.append("default: return false") }
        return members(equality: "switch (lhs, rhs) {\n" + equal.joined(separator: "\n") + "\n}",
                       hashing: "switch self {\n" + hash.joined(separator: "\n") + "\n}")
    }

    /// A value whose type holds source nominals is compared by its formal identity, not by Swift `==`.
    package static func formalEquality(_ lhs: String, _ rhs: String) -> String {
        "SwiftTLA._formalValuesEqual(\(lhs), \(rhs))"
    }

    package static func formalHash(_ value: String) -> String {
        "SwiftTLA._combineFormalHash(\(value), into: &hasher)"
    }

    private static func members(equality: String, hashing: String) -> [DeclSyntax] {
        let syntax = Parser.parse(source: """
            public static func == (lhs: Self, rhs: Self) -> SwiftTLA.TLAValue.BooleanLiteralType { \(equality) }
            public func hash(into hasher: inout SwiftTLA._NativeMachineOperations.StateHasher) { \(hashing) }
            """)
        return syntax.statements.compactMap { $0.item.as(DeclSyntax.self) }
    }
}
