import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftTLACompilerSupport
import struct SwiftTLACheckedModel.Model

extension GeneratedSurface.AuthoredStruct {
    struct Query: Sendable {
        let checked: Bool
        let access: String
    }
}

extension StructModelSyntax.CheckingProperty {
    /// Visibility controls the public selector. Private getters still have
    /// checked inputs and are evaluated when the checker selects their claim.
    func query(requirements: Model.ClaimRequirements?) -> GeneratedSurface.AuthoredStruct.Query? {
        guard role == .invariant, let property = declaration.as(VariableDeclSyntax.self),
              let access = InvariantQueries.access(property.modifiers) else { return nil }
        guard let requirements, !requirements.needsMachine, !requirements.needsMembers else {
            return .init(checked: true, access: access)
        }
        return .init(checked: requirements.needsSnapshot, access: access)
    }
}

enum InvariantQueries {
    static func access(_ modifiers: DeclModifierListSyntax) -> String? {
        let access = modifiers.map(\.name.text)
        guard !access.contains("private"), !access.contains("fileprivate") else { return nil }
        return access.contains("public") ? "public " : access.contains("package") ? "package " : ""
    }

    struct Selection {
        let getter: String
        let property: String
        let access: String
        let read: String
    }

    /// Keep the checker's property ID inside the token. Only the author's
    /// eligible Swift names construct it, at the getter's access level.
    static func selector(
        _ name: String, for group: [Selection], owner: String, subject: String, readable: Bool
    ) -> String {
        let readType = "@Sendable (\(owner)) -> \(nativeBoolType)"
        let members = group.map { entry in
            let read = readable ? ", read: { \(entry.read)($0) }" : ""
            return "\(entry.access)static var `\(entry.getter)`: Self { Self(.\(entry.property)\(read)) }"
        }
        return """
        public struct \(name): Sendable {
            fileprivate let _property: \(subject).Property
            \(readable ? "fileprivate let _read: " + readType : "")
            private init(_ property: \(subject).Property\(readable ? ", read: @escaping " + readType : "")) {
                self._property = property
                \(readable ? "self._read = read" : "")
            }
            \(members.joined(separator: "\n"))
        }

        """
    }
}

extension SwiftEmitter {
    private struct Entry {
        let ordinal: Int
        let getter: String
        let property: String
        let query: GeneratedSurface.AuthoredStruct.Query
    }

    /// The public token has an owner and a receiver capability. Its property is the
    /// existing checker ID. A narrower token calls the very same getter as checking.
    var invariantQueries: String {
        var output = ""
        guard !model.surface.isOwnPart, let authored = model.surface.authoredStruct, model.hasMachine else { return output }
        let entries = program.behavior.invariants.compactMap { invariant -> Entry? in
            let ordinal = invariant.id.ordinal
            let key = program.layout.stateProperties[ordinal].declaration.name
            guard let claim = authored.invariants[key], let query = claim.query,
                  let property = propertyCases[invariant.id] else { return nil }
            return Entry(ordinal: ordinal, getter: claim.getter, property: property, query: query)
        }
        guard !entries.isEmpty else { return output }
        let owner = model.surface.typeName
        let complete = entries.count == authored.invariants.count
        let access = entries.allSatisfy { $0.query.access == "public " } ? "public "
            : entries.allSatisfy { !$0.query.access.isEmpty } ? "package " : ""
        func selector(_ name: String, for group: [Entry], readable: Bool) -> String {
            let selections = group.map {
                InvariantQueries.Selection(getter: $0.getter, property: $0.property, access: $0.query.access,
                    read: "\(owner)._readInvariant\($0.ordinal)")
            }
            return InvariantQueries.selector(name, for: selections, owner: owner, subject: owner, readable: readable)
        }
        let direct = entries.filter { !$0.query.checked }
        let checked = entries.filter { $0.query.checked }
        if !direct.isEmpty {
            output += selector("Invariant", for: direct, readable: true)
            output += """
            public func satisfies(_ invariant: Invariant) -> \(nativeBoolType) {
                invariant._read(self)
            }

            """
        }
        if !checked.isEmpty {
            output += selector("CheckedInvariant", for: checked, readable: false)
            output += """
            public func satisfies(_ invariant: CheckedInvariant) throws -> \(nativeBoolType) {
                try violatedInvariants(checking: [invariant._property], atLevel: 1).isEmpty
            }

            """
            if complete {
                output += """
                \(access)var satisfiesAll: \(nativeBoolType) {
                    get throws { try violatedInvariants(checking: Set(Self.invariantProperties), atLevel: 1).isEmpty }
                }
                """
            }
        } else if complete, entries.count == program.behavior.invariants.count {
            let checks = direct.map { "if !\(owner)._readInvariant\($0.ordinal)(self) { _all = false }" }.joined(separator: "\n")
            output += """
            \(access)var satisfiesAll: \(nativeBoolType) {
                var _all = true
                \(checks)
                return _all
            }
            """
        }
        return output
    }
}
