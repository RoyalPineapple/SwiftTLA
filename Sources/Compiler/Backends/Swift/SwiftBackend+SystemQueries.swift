import SwiftSyntax
import enum SwiftTLAGateCore.Gate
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
            var readers: [String] = []
            var invariants: [InvariantQueries.Selection] = []
            for (index, claim) in system.claims.enumerated() {
                guard case .invariant = claim.kind else { continue }
                readers.append("""
                    fileprivate static func _readInvariant\(index)(_ model: Model) -> \(nativeBoolType) {
                        \(SwiftBackend.claimRead(claim.name, on: "model", in: system))
                    }
                    """)
                guard let access = InvariantQueries.access(claim.declaration.modifiers) else { continue }
                invariants.append(.init(getter: claim.name, property: "`\(claim.name)`", access: access,
                    read: "\(systemSpecificationName)._readInvariant\(index)"))
            }
            let facts = model?.claimDependencies.filter { $0.role == .invariant } ?? []
            let ordinary = Set(facts.compactMap { fact -> String? in
                guard fact.isAuthored, !fact.requirements.needsMachine, !fact.requirements.needsSnapshot else { return nil }
                return fact.name.unescapedSwift
            })
            let accessible = invariants.filter { ordinary.contains($0.getter) }
            let complete = model.map { model in
                model.settings.isEmpty && system.members.allSatisfy { $0.configuration == nil }
                    && system.unloadableRoles.isEmpty
                    && model.fields.allSatisfy { Self.owned($0.storage) }
            } ?? false
            let projection = try Self.projection(system, host: host, own: own, complete: complete, queries: !accessible.isEmpty)
            var ownerParts = [projection.owner]
            var specParts = readers + [projection.specification]
            var protocols = [complete ? "SwiftTLA._OwnedSystemLoading" : "SwiftTLA._OwnedSystemProjection"]
            if complete && !facts.isEmpty && Self.visibleClaims(host, to: InvariantQueries.access(host.modifiers) ?? "") {
                protocols.append("SwiftTLA._SystemInvariantAggregate")
            }
            if !accessible.isEmpty {
                ownerParts.append(InvariantQueries.selector("Invariant", for: accessible, owner: ownerName,
                    subject: "SwiftTLA._CheckedSubject<" + ownerName + ">", readable: true))
                ownerParts.append("""
                    public func satisfies(_ invariant: Invariant) -> \(nativeBoolType) {
                        invariant._read(self)
                    }
                    """)
            }
            if !invariants.isEmpty {
                let selector = accessible.count == invariants.count ? "Invariant" : "MachineInvariant"
                if selector != "Invariant" {
                    ownerParts.append(InvariantQueries.selector(selector, for: invariants, owner: ownerName,
                        subject: "SwiftTLA._CheckedSubject<" + ownerName + ">", readable: false))
                }
                protocols.append("SwiftTLA._SystemInvariantQueries")
                specParts.append("""
                    public typealias _Invariant = \(ownerName).\(selector)
                    public static func _property(_ invariant: _Invariant) -> Property { invariant._property }
                    """)
            }
            owner = ownerParts.joined(separator: "\n")
            specification = specParts.joined(separator: "\n")
            conformances = protocols.joined(separator: ", ")
        }

        /// The aggregate is a public method on the machine. Keep it only
        /// when no carried or authored private verdict could become visible.
        private static func visibleClaims(_ owner: StructDeclSyntax, to access: String) -> Bool {
            for member in owner.memberBlock.members {
                if let child = member.decl.as(StructDeclSyntax.self),
                   StructModelSyntax.attribute(named: "TLAModel", in: child.attributes) != nil,
                   !visibleClaims(child, to: access) { return false }
                guard let variable = member.decl.as(VariableDeclSyntax.self),
                      StructModelSyntax.attribute(named: "Invariant", in: variable.attributes) != nil else { continue }
                guard let visibility = InvariantQueries.access(variable.modifiers),
                      access.isEmpty || visibility == "public " || visibility == access else { return false }
            }
            return true
        }

        /// A nested link stays private even under another owned role.
        static func owned(_ storage: Model.Field.Storage) -> Bool {
            switch storage {
            case .linked, .queue: false
            case .owned(let children): children.allSatisfy(owned)
            default: true
            }
        }

        private static func projection(
            _ system: WiredSystemSyntax.System, host: StructDeclSyntax, own: MacroCompilation?, complete: Bool, queries: Bool
        ) throws -> (owner: String, specification: String) {
            let owner = host.name.text
            var fields: [(name: String, type: String, value: String)] = []
            let roles = system.members.filter { !$0.isLinked }
            var loads: [String] = []
            var argumentsByField: [String: String] = [:]
            if let own {
                let properties = host.memberBlock.members.compactMap(Gate.StoredProperty.init)
                let emitter = SwiftEmitter(model: own)
                for variable in own.api.variables {
                    let name = variable.argumentLabel
                    guard let property = properties.first(where: { $0.name == name }) else {
                        throw emitter.unsupported("owned projection of missing stored field \(name)")
                    }
                    // Projection copies the Swift value itself. Its formal storage can differ, e.g. TotalMap.
                    let type = try property.binding.typeAnnotation?.type.trimmedDescription
                        ?? emitter.swiftType(own.program.variableTypes[variable.id]!)
                    fields.append((name, type, "_model.\(variable.swiftIdentifier)"))
                    argumentsByField[name] = "_state.\(variable.swiftIdentifier)"
                    loads.append("self.`\(property.backingName)` = _state.\(variable.swiftIdentifier)")
                }
            }
            for member in roles {
                let machine = "SwiftTLA._CheckedSubject<\(member.typeName)>", field = member.handle
                var type = machine + "._OwnedState"
                var value = "\(machine)._ownedState(_model.\(system.storage(field)))"
                var load = "\(machine)._ownedModel(_state.`\(field)`)"
                if member.isCopies {
                    type = "[SwiftTLA.MemberID<\(member.typeName)>: \(type)]"
                    value = "_model.\(system.storage(field)).mapValues { \(machine)._ownedState($0) }"
                    load = "_state.`\(field)`.mapValues { \(machine)._ownedModel($0) }"
                }
                fields.append((field, type, value))
                argumentsByField[field] = load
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
            if system.targetBinding && complete {
                let arguments = ["_swiftTLAFields: ()"] + host.memberBlock.members.compactMap(Gate.StoredProperty.init).compactMap { field in
                    argumentsByField[field.name].map { "\(field.identifier.text): \($0)" }
                }
                loads = ["self.init(\(arguments.joined(separator: ", ")))"]
            }
            let load = complete ? "private init(_swiftTLAOwned _state: OwnedState) {\n" + loads.joined(separator: "\n") + "\n}" : ""
            let build = complete ? """
                public static func _ownedModel(_ state: _OwnedState) -> Model {
                    Model(_swiftTLAOwned: state)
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
