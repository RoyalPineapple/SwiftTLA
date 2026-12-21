import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftTLACompilerSupport

extension GeneratedSurface.AuthoredStruct {
    struct Query: Sendable {
        enum Context: Int, Sendable { case value, snapshot, machine }
        let context: Context
        let access: String
    }
}

extension StructModelSyntax {
    /// Preserve the source member's visibility independently of its formal spelling.
    /// Without a complete checked body only the complete machine can answer.
    var invariantQueries: [String: GeneratedSurface.AuthoredStruct.Query] {
        let claims = checkedModel?.claimDependencies.filter { $0.role == .invariant && $0.isAuthored } ?? []
        var result: [String: GeneratedSurface.AuthoredStruct.Query] = [:]
        for property in properties where property.role == .invariant {
            guard let declaration = property.declaration.as(VariableDeclSyntax.self) else { continue }
            guard let visibility = InvariantQueries.access(declaration.modifiers) else { continue }
            let requirement = claims.first { ($0.name.tla ?? $0.name.unescapedSwift) == property.name }?.requirements
            let context: GeneratedSurface.AuthoredStruct.Query.Context
            if let requirement, !requirement.needsMachine, !requirement.needsMembers {
                context = requirement.needsSnapshot ? .snapshot : .value
            } else {
                context = .machine
            }
            result[property.name] = .init(context: context, access: visibility)
        }
        return result
    }
}

extension MacroCompilation {
    /// State is emitted separately in both expansion hosts.
    package func stateQueries() throws -> [DeclSyntax] {
        let source = SwiftEmitter(model: self).queries.state
        return source.isEmpty ? [] : try nativeDeclarations(source)
    }
}

struct InvariantQueries {
    var owner = ""
    var state = ""
    var snapshot = ""
    var machine = ""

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
        _ name: String, for group: [Selection], owner: String, readable: Bool
    ) -> String {
        let readType = "@Sendable (\(owner)) -> \(nativeBoolType)"
        let members = group.map { entry in
            let read = readable ? ", read: { \(entry.read)($0) }" : ""
            return "\(entry.access)static var `\(entry.getter)`: Self { Self(.\(entry.property)\(read)) }"
        }
        return """
        public struct \(name): Sendable {
            fileprivate let _property: Machine.Property
            \(readable ? "fileprivate let _read: " + readType : "")
            private init(_ property: Machine.Property\(readable ? ", read: @escaping " + readType : "")) {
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
    var queries: InvariantQueries {
        var output = InvariantQueries()
        guard !model.surface.isOwnPart, let authored = model.surface.authoredStruct, model.hasMachine else { return output }
        let entries = program.behavior.invariants.compactMap { invariant -> Entry? in
            let ordinal = invariant.id.ordinal
            let key = program.layout.stateProperties[ordinal].declaration.name
            guard let getter = authored.invariants[key], let query = authored.queries[key],
                  let property = propertyCases[invariant.id] else { return nil }
            return Entry(ordinal: ordinal, getter: getter, property: property, query: query)
        }
        guard !entries.isEmpty else { return output }
        let owner = model.surface.typeName
        let configured = !program.layout.parameters.isEmpty
        let configuration = configured ? ", configuration: Configuration" : ""
        let arguments = configured ? ", configuration: configuration" : ""
        let complete = entries.count == authored.invariants.count
        let access = entries.allSatisfy { $0.query.access == "public " } ? "public "
            : entries.allSatisfy { !$0.query.access.isEmpty } ? "package " : ""
        let simple = entries.filter { $0.query.context == .value }
        let stored = entries.filter { $0.query.context != .machine }
        var selectors: [Int: String] = [:]
        func selector(_ name: String, for group: [Entry]) -> String {
            if let existing = selectors[group.count] { return existing }
            selectors[group.count] = name
            let readable = group.allSatisfy { $0.query.context != .machine }
            let selections = group.map {
                InvariantQueries.Selection(getter: $0.getter, property: $0.property, access: $0.query.access,
                    read: "Machine._readInvariant\($0.ordinal)")
            }
            output.owner += InvariantQueries.selector(name, for: selections, owner: owner, readable: readable)
            return name
        }
        func methods(_ name: String, _ group: [Entry], loading load: String, throwing: Bool = false, onModel: Bool = false) -> String {
            let parameters = onModel ? "" : configuration
            let throwsClause = throwing ? " throws" : ""
            var result = """
            public func satisfies(_ invariant: \(name)\(parameters))\(throwsClause) -> \(nativeBoolType) {
                let _value = \(load)
                return invariant._read(_value)
            }
            """
            guard complete, group.count == entries.count, entries.count == program.behavior.invariants.count else { return result }
            let checks = group.map { "if !Machine._readInvariant\($0.ordinal)(_value) { _all = false }" }.joined(separator: "\n")
            let body = "let _value = \(load)\nvar _all = true\n\(checks)\nreturn _all"
            if !parameters.isEmpty {
                result += "\n\(access)func satisfiesAll(configuration: Configuration)\(throwsClause) -> \(nativeBoolType) {\n\(body)\n}"
            } else {
                let implementation = throwing ? "get throws {\n\(body)\n}" : body
                result += "\n\(access)var satisfiesAll: \(nativeBoolType) {\n\(implementation)\n}"
            }
            return result
        }
        if !simple.isEmpty {
            let name = selector("Invariant", for: simple)
            let load = authoredLoad(owner, arguments: ["_swiftTLALoading: self"] + (configured ? ["configuration: configuration"] : []),
                defaultsChoose: authored.defaultsChoose)
            output.state = methods(name, simple, loading: load)
            output.owner += methods(name, simple, loading: "self", onModel: true) + "\n"
        }
        if !stored.isEmpty {
            let name = selector("SnapshotInvariant", for: stored)
            output.snapshot = methods(name, stored, loading: "try Machine._authoredModel(self\(arguments))", throwing: true)
        }
        let name = selector("MachineInvariant", for: entries)
        output.machine = """
        public func satisfies(_ invariant: \(name)) throws -> \(nativeBoolType) {
            try violatedInvariants(checking: [invariant._property], atLevel: 1).isEmpty
        }
        """
        if complete {
            output.machine += """

            \(access)var satisfiesAll: \(nativeBoolType) {
                get throws { try violatedInvariants(checking: Set(Self.invariantProperties), atLevel: 1).isEmpty }
            }
            """
        }
        return output
    }
}
