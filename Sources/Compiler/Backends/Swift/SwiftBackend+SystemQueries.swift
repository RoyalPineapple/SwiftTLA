import SwiftSyntax
import SwiftTLACompilerSupport
import struct SwiftTLACheckedModel.Model

extension SwiftBackend {
    /// The machine always has the complete context. A declaration-only macro
    /// can offer a narrower receiver only for claims resolved by the gate.
    struct SystemQueries {
        let owner: String
        let specification: String
        let conformances: String

        init(_ system: WiredSystemSyntax.System, host: StructDeclSyntax, model: Model?, own: MacroCompilation?) throws {
            let ownerName = host.name.text
            let invariants = system.claims.compactMap { claim -> String? in
                guard case .invariant = claim.kind else { return nil }
                return claim.name
            }
            let facts = model?.claimDependencies.filter { $0.role == .invariant } ?? []
            let ordinary = Set(facts.compactMap { fact -> String? in
                guard fact.isAuthored, !fact.requirements.needsMachine, !fact.requirements.needsSnapshot else { return nil }
                return fact.name.swift
            })
            let accessible = invariants.filter(ordinary.contains)
            let complete = model.map { model in
                model.settings.isEmpty && model.fields.allSatisfy { Self.owned($0.storage) }
            } ?? false
            let projection = Self.projection(system, owner: ownerName, own: own, complete: complete, queries: !accessible.isEmpty)
            var ownerParts = [projection.owner]
            var specParts = [projection.specification]
            var protocols = [complete ? "SwiftTLA._OwnedSystemLoading" : "SwiftTLA._OwnedSystemProjection"]
            var introduced: Set<String> = ["OwnedState"]
            if complete && !facts.isEmpty { protocols.append("SwiftTLA._SystemInvariantAggregate") }
            if !accessible.isEmpty {
                introduced.formUnion(["Invariant", "satisfies"])
                ownerParts.append(Self.selector("Invariant", accessible))
                let cases = accessible.map { "case .`\($0)`: return self.`\($0)`" }.joined(separator: "\n")
                ownerParts.append("""
                    public func satisfies(_ invariant: Invariant) -> SwiftTLA.TLAValue.BooleanLiteralType {
                        switch invariant {
                        \(cases)
                        }
                    }
                    """)
            }
            if !invariants.isEmpty {
                let selector = accessible == invariants ? "Invariant" : "MachineInvariant"
                if selector != "Invariant" {
                    introduced.insert(selector)
                    ownerParts.append(Self.selector(selector, invariants))
                }
                protocols.append("SwiftTLA._SystemInvariantQueries")
                let cases = invariants.map { "case .`\($0)`: return .`\($0)`" }.joined(separator: "\n")
                specParts.append("""
                    public typealias _Invariant = \(ownerName).\(selector)
                    public static func _property(_ invariant: _Invariant) -> Property {
                        switch invariant {
                        \(cases)
                        }
                    }
                    """)
            }
            try Self.checkCollisions(host, names: introduced)
            owner = ownerParts.joined(separator: "\n")
            specification = specParts.joined(separator: "\n")
            conformances = protocols.joined(separator: ", ")
        }

        private static func selector(_ name: String, _ cases: [String]) -> String {
            "public enum \(name): Swift.Sendable {\n" + cases.map { "case `\($0)`" }.joined(separator: "\n") + "\n}"
        }

        /// A nested link stays private even under another owned role.
        private static func owned(_ storage: Model.Field.Storage) -> Bool {
            switch storage {
            case .linked, .queue: false
            case .owned(let children): children.allSatisfy(owned)
            default: true
            }
        }

        private static func checkCollisions(_ host: StructDeclSyntax, names: Set<String>) throws {
            for member in host.memberBlock.members {
                let token = member.decl.asProtocol(NamedDeclSyntax.self)?.name
                    ?? member.decl.as(VariableDeclSyntax.self)?.bindings.first?.pattern.as(IdentifierPatternSyntax.self)?.identifier
                guard let token, names.contains(token.sourceIdentifierName) else { continue }
                if let method = member.decl.as(FunctionDeclSyntax.self) {
                    let parameters = method.signature.parameterClause.parameters
                    guard method.name.text == "satisfies", parameters.count == 1, let first = parameters.first,
                          first.firstName.text == "_", first.type.trimmedDescription == "Invariant" else { continue }
                }
                throw SourceParseDiagnostic(message: "Rename '\(token.text)'. The composed model generates that name for invariant queries.",
                    source: token)
            }
        }

        private static func projection(
            _ system: WiredSystemSyntax.System, owner: String, own: MacroCompilation?, complete: Bool, queries: Bool
        ) -> (owner: String, specification: String) {
            var fields: [(name: String, type: String, value: String)] = []
            let roles = system.members.filter { !$0.isLinked }
            var ownName = "own"
            while roles.contains(where: { $0.handle == ownName }) { ownName += "_" }
            let variables = own?.api.variables ?? []
            var loads: [String] = []
            if !variables.isEmpty {
                let parts = variables.map { "\($0.argumentLabel): _model.\($0.swiftIdentifier)" }
                fields.append((ownName, "\(owner).State", "\(owner).State(\(parts.joined(separator: ", ")))"))
                loads += variables.map { "self.\($0.swiftIdentifier) = _state.\(ownName).\($0.swiftIdentifier)" }
            }
            for member in roles {
                let machine = member.typeName + ".Machine", field = member.handle
                var type = machine + "._OwnedState"
                var value = "\(machine)._ownedState(_model._\(field))"
                var load = "\(machine)._ownedModel(_state.`\(field)`)"
                if member.isCopies {
                    type = "[SwiftTLA.MemberID<\(member.typeName)>: \(type)]"
                    value = "_model._\(field).mapValues { \(machine)._ownedState($0) }"
                    load = "_state.`\(field)`.mapValues { \(machine)._ownedModel($0) }"
                }
                fields.append((field, type, value))
                loads.append("self._\(field) = \(load)")
            }
            let properties = fields.map { "public let `\($0.name)`: \($0.type)" }.joined(separator: "\n")
            let arguments = fields.map { "`\($0.name)`: \($0.type)" }.joined(separator: ", ")
            let assignments = fields.map { "self.`\($0.name)` = `\($0.name)`" }.joined(separator: "\n")
            let values = fields.map { "\($0.name): \($0.value)" }.joined(separator: ", ")
            let query = complete && queries ? """
                public func satisfies(_ invariant: \(owner).Invariant) -> SwiftTLA.TLAValue.BooleanLiteralType {
                    \(owner)._SwiftTLASystem._ownedModel(self).satisfies(invariant)
                }
                """ : ""
            let load = complete ? "private init(_swiftTLAOwned _state: OwnedState) {\n" + loads.joined(separator: "\n") + "\n}" : ""
            let build = complete ? """
                public static func _ownedModel(_ state: _OwnedState) -> Model {
                    SwiftTLA._buildAuthoredModel { Model(_swiftTLAOwned: state) }
                }
                """ : ""
            return ("""
                public struct OwnedState {
                    \(properties)
                    public init(\(arguments)) {
                        \(assignments)
                    }
                    \(query)
                }
                \(load)
                """, """
                public typealias _OwnedState = \(owner).OwnedState
                public static func _ownedState(_ _model: Model) -> _OwnedState {
                    _OwnedState(\(values))
                }
                \(build)
                """)
        }
    }
}
