import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftTLACompilerSupport
import struct SwiftTLACheckedModel.Model

extension GeneratedSurface.AuthoredStruct {
    struct Query: Sendable {
        enum Context: Int, Sendable { case value, snapshot, machine }
        let context: Context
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
            return .init(context: .machine, access: access)
        }
        return .init(context: requirements.needsSnapshot ? .snapshot : .value, access: access)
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
            fileprivate let _property: \(owner).Subject.Property
            \(readable ? "fileprivate let _read: " + readType : "")
            private init(_ property: \(owner).Subject.Property\(readable ? ", read: @escaping " + readType : "")) {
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
            guard let claim = authored.invariants[key], let query = claim.query,
                  let property = propertyCases[invariant.id] else { return nil }
            return Entry(ordinal: ordinal, getter: claim.getter, property: property, query: query)
        }
        guard !entries.isEmpty else { return output }
        let owner = model.surface.typeName
        let configured = !program.layout.parameters.isEmpty
        let configuration = configured ? ", configuration: Configuration" : ""
        let complete = entries.count == authored.invariants.count
        let access = entries.allSatisfy { $0.query.access == "public " } ? "public "
            : entries.allSatisfy { !$0.query.access.isEmpty } ? "package " : ""
        let simple = entries.filter { $0.query.context == .value }
        let stored = entries.filter { $0.query.context != .machine }
        var selectors: [[Int]: String] = [:]
        func selector(_ name: String, for group: [Entry]) -> String {
            if let existing = selectors[group.map(\.ordinal)] { return existing }
            selectors[group.map(\.ordinal)] = name
            let readable = group.allSatisfy { $0.query.context != .machine }
            let selections = group.map {
                InvariantQueries.Selection(getter: $0.getter, property: $0.property, access: $0.query.access,
                    read: "\(owner)._readInvariant\($0.ordinal)")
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
            let checks = group.map { "if !\(owner)._readInvariant\($0.ordinal)(_value) { _all = false }" }.joined(separator: "\n")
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
            let load = authoredLoad(owner, arguments: ["_swiftTLALoading: self"] + (configured ? ["configuration: configuration"] : []))
            output.state = methods(name, simple, loading: load)
            output.owner += methods(name, simple, loading: "self", onModel: true) + "\n"
        }
        if configured, !stored.isEmpty {
            let name = selector("SnapshotInvariant", for: stored)
            // The caller can explicitly choose settings other than the subject's.
            let controls = program.layout.variables.filter { stateMemberNames[$0.id] == nil }
                .map { ", \(variable($0.id)): self.\(variable($0.id))" }.joined()
            output.snapshot = methods(name, stored,
                loading: "Self._restore(_stateFields\(controls), configuration: configuration)", throwing: true)
        }
        let checked = entries.filter { $0.query.context != .value }
        guard !checked.isEmpty else { return output }
        let name = selector("CheckedInvariant", for: checked)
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
