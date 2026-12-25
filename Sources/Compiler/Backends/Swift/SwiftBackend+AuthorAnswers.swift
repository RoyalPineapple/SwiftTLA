import SwiftSyntax
import SwiftTLACompilerSupport
import enum SwiftTLAGateCore.Gate

extension SwiftBackend {
    /// The members of `_LinkedComposable` that answer what the checker asks about the author's model, written on the
    /// author's struct from its own declaration: its claims (`_linkedClaims`), whether its processes have finished
    /// (`_finished`) and its state as a key (`_linkedKey`). Each reads the struct's own stored fields and `Bool`
    /// properties, so none needs a machine.
    ///
    /// - Parameters:
    ///   - positions: where each process stands (`_swiftTLAPosition…`), and whether it is a family's dictionary.
    ///   - keyFields: the struct's stored fields that make up its state, settings included. What a step said is not
    ///     among them: the composer takes it out before it keys the value.
    package static func authorAnswers(
        of model: some DeclGroupSyntax, positions: [(storage: String, family: Bool)], keyFields: [String]
    ) -> [String] {
        let finished = positions.isEmpty ? "true" : positions.map { position in
            position.family ? "\(position.storage).values.allSatisfy { $0 == .finished }" : "\(position.storage) == .finished"
        }.joined(separator: " && ")
        let fields = keyFields.map { "`" + $0 + "`" } + positions.map(\.storage)
        let key = fields.isEmpty ? "Swift.AnyHashable(0)"
            : "Swift.AnyHashable([\(fields.map { "Swift.AnyHashable(self.\($0))" }.joined(separator: ", "))] as [Swift.AnyHashable])"
        return [
            """
            @_documentation(visibility: internal)
            public static var _linkedClaims: [SwiftTLA._LinkedClaim<Self>] {
                [\(linkedClaims(of: model).joined(separator: ",\n"))]
            }
            """,
            """
            @_documentation(visibility: internal)
            public var _finished: SwiftTLA.TLAValue.BooleanLiteralType { \(finished) }
            """,
            """
            @_documentation(visibility: internal)
            public var _linkedKey: Swift.AnyHashable { \(key) }
            """
        ]
    }

    /// What a holder of only `@Owned` members answers the checker about the author's model: its own claims, then each
    /// owned member's, named `member.claim` and read through the member's stored value (`_ownedMemberClaims`), and
    /// whether its own processes and every member's have finished. Its key stays the holding's (`_OwnedHolding.key`).
    package static func ownedHolderAnswers(
        of host: StructDeclSyntax, own: StructDeclSyntax?, members: [(handle: String, typeName: String)]
    ) -> [String] {
        let positions = own.map { view in
            Gate.NativeStorage(view, checked: Gate.check(declaration: view)).positions
        } ?? []
        let ownFinished = positions.map { position in
            position.family != nil ? "\(position.storage).values.allSatisfy { $0 == .finished }"
                : "\(position.storage) == .finished"
        }
        let memberFinished = members.map { "SwiftTLA._ownedMemberFinished(self.`\($0.handle)`)" }
        let finished = ownFinished + memberFinished
        let memberClaims = members.map {
            "SwiftTLA._ownedMemberClaims(\\Self.`\($0.handle)`, named: \(String(reflecting: $0.handle)))"
        }
        return [
            """
            @_documentation(visibility: internal)
            public static var _linkedClaims: [SwiftTLA._LinkedClaim<Self>] {
                ([\(linkedClaims(of: host).joined(separator: ",\n"))] as [SwiftTLA._LinkedClaim<Self>])
                \(memberClaims.map { "+ " + $0 }.joined(separator: "\n"))
            }
            """,
            """
            @_documentation(visibility: internal)
            public var _finished: SwiftTLA.TLAValue.BooleanLiteralType { \(finished.isEmpty ? "true" : finished.joined(separator: " && ")) }
            """
        ]
    }

    /// One `_LinkedClaim` for each `Bool` claim the model marks, in declaration order. A claim whose result is a
    /// dictionary of `Bool`s (one for each id) is not among them yet.
    private static func linkedClaims(of model: some DeclGroupSyntax) -> [String] {
        let kinds: [(attribute: String, kind: String)] = [
            ("Invariant", "invariant"), ("Reachable", "reachable"), ("Eventually", "eventually"),
            ("AlwaysEventually", "alwaysEventually"), ("EventuallyAlways", "eventuallyAlways"), ("LeadsTo", "leadsTo"),
            ("Assumption", "assumption"), ("Constraint", "constraint"), ("ActionConstraint", "actionConstraint")
        ]
        var claims: [String] = []
        for member in model.memberBlock.members {
            if let variable = member.decl.as(VariableDeclSyntax.self),
               let binding = variable.bindings.first, variable.bindings.count == 1,
               let name = (binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text).map(bare),
               binding.typeAnnotation?.type.trimmedDescription == "Bool",
               let (attribute, kind) = kinds.lazy.compactMap({ entry in
                   StructModelSyntax.attribute(named: entry.attribute, in: variable.attributes).map { ($0, entry.kind) }
               }).first {
                let reads = "{ $0.`\(name)` }"
                if kind == "leadsTo" {
                    guard let from = attribute.arguments?.as(LabeledExprListSyntax.self)?
                        .first(where: { $0.label?.text == "from" })?.expression.trimmedDescription else { continue }
                    claims.append("SwiftTLA._LinkedClaim(leadsTo: \(String(reflecting: name)), from: { $0[keyPath: \(from)] }, "
                        + "to: \(reads))")
                } else if kind != "actionConstraint" {
                    claims.append("SwiftTLA._LinkedClaim(\(String(reflecting: name)), .\(kind), holds: \(reads))")
                }
            } else if let method = member.decl.as(FunctionDeclSyntax.self),
                      StructModelSyntax.attribute(named: "ActionConstraint", in: method.attributes) != nil,
                      let parameter = method.signature.parameterClause.parameters.first,
                      method.signature.parameterClause.parameters.count == 1 {
                let label = parameter.firstName.text == "_" ? "" : bare(parameter.firstName.text) + ": "
                let call = "$0.`\(bare(method.name.text))`(\(label)$1)"
                let throwing = method.signature.effectSpecifiers?.throwsClause != nil
                claims.append("SwiftTLA._LinkedClaim(actionConstraint: \(String(reflecting: bare(method.name.text))), "
                    + "allows: { \(throwing ? "(try? \(call)) ?? false" : call) })")
            }
        }
        return claims
    }

    /// A name as Swift spells it without backticks: `` `defer` `` is `defer`.
    private static func bare(_ name: String) -> String {
        name.hasPrefix("`") && name.hasSuffix("`") && name.count > 1 ? String(name.dropFirst().dropLast()) : name
    }
}
