import SwiftSyntax
import SwiftParser
import SwiftTLA
import SwiftTLACompilerSupport
import typealias SwiftTLACheckedModel.FieldID

extension SwiftEmitter {
    /// One token table for the checked fields. Both the owner's typed walk and
    /// any remaining snapshot consumers index it in the layout's original order.
    var formalTokens: String {
        let home = model.surface.isOwnPart ? model.typeName : "Self"
        return "\(home).__swifttlaFormalProjectionTokens"
    }

    /// The place of checked field `id` in the token table (`formalTokens`).
    func formalTokenIndex(of id: FieldID) -> Int { model.storedVariables.firstIndex { $0.id == loweredVariable(of: id) }! }

    /// How many fields the token table (`formalTokens`) names.
    var formalTokenCount: Int { model.storedVariables.count }

    /// Emit one canonical field walk. Composable models share that walk with
    /// structural identity. A standalone refinement writes directly to the sink.
    func formalProjectionDeclarations(domains: inout [DeclSyntax]) throws -> [DeclSyntax] {
        let fields = try model.storedVariables.map { variable in
            let name = model.formalName(of: variable.id)
            guard TLAStateProjection.Token(validating: name) != nil else {
                throw unsupported("invalid formal state identifier: \(name)")
            }
            return (formalName: name, id: variable.id, checked: model.field(of: variable.id))
        }
        let tokens = fields.map { field in
            "SwiftTLA._nativeFormalProjectionToken(validating: \(String(reflecting: field.formalName)))!"
        }.joined(separator: ", ")
        // Generic declarations compute the table because they cannot store a static property.
        let table = DeclSyntax(stringLiteral: checked.keyParameters.isEmpty ? """
        private static let __swifttlaFormalProjectionTokens: [SwiftTLA.TLAStateProjection.Token] = [\(tokens)]
        """ : """
        private static var __swifttlaFormalProjectionTokens: [SwiftTLA.TLAStateProjection.Token] { [\(tokens)] }
        """)
        let member = model.isSystemMember
        var calls: [String] = []
        var arrivals = ""
        let order = fields.indices.sorted { fields[$0].formalName.utf8.lexicographicallyPrecedes(fields[$1].formalName.utf8) }
        for index in order {
            let field = fields[index]
            let token = "SwiftTLA._nativeFormalProjectionToken(\(formalTokens), at: \(index))"
            let variable = program.layout.variables[field.id.ordinal]
            let effects = variable.declaration.name == TransitionEffectCall.root
            // A stored property of the author's struct is written from the author's value by its checked type, and a
            // field the machine keeps for a process (where it stands, its kept values) by the process plan.
            let authored = try (effects ? nil : field.checked.flatMap { stateMemberNames[$0] }).map { property in
                (property: property, type: try checkedStateField(named: variable.declaration.name).type)
            }
            let write: String? = effects ? "{ try $1.projected(.tuple(try $0.map { try $0.formalValue })) }"
                : try authored.map { formalWrite($0.type) } ?? field.checked.flatMap(processFieldWrite)
            guard let write else { throw unsupported("a stored field that is neither the author's nor a process's") }
            if let authored {
                calls.append(member
                    ? "try visitor.field(\(token), { model in model.\(authored.property) }, \(write))"
                    : "try sink.field(\(token), snapshot.\(authored.property), \(write))")
                continue
            }
            if member {
                let read: String
                var prepare = ""
                if effects, !model.directOwner {
                    arrivals = ", arrivals: " + (try stateValue(of: field.id, prefix: "snapshot."))
                    guard let pending = heldControl(variable, on: "model") else {
                        throw unsupported("a member without storage for its pending outputs")
                    }
                    prepare = "let arriving = visitor.arrivals\n"
                    read = "arriving ?? " + pending
                } else {
                    read = try stateValue(of: field.id, prefix: "model.")
                }
                calls.append("\(prepare)try visitor.field(\(token), { model in \(read) }, \(write))")
            } else {
                let value = try stateValue(of: field.id, prefix: "snapshot.")
                calls.append("try sink.field(\(token), \(value), \(write))")
            }
        }
        let held = member ? try nativeDeclarations(SwiftBackend.holderFields(model.typeName, read: calls,
            settings: program.layout.parameters.map(\.reference.name), members: model.surface.ownedMembers)) : []
        if model.directOwner {
            domains.append(table)
            domains += held
            return []
        }
        if member {
            domains.append(DeclSyntax(stringLiteral: """
            @_documentation(visibility: internal)
            public static var _formalFieldNames: [\(nativeStringType)] {
                \(formalTokens).map { $0.description }
            }
            """))
        }
        let visits = member ? "try SwiftTLA._visitHeldProjection(snapshot, into: &sink\(arrivals))"
            : calls.joined(separator: "\n")
        var sinkType = "__SwiftTLAProjectionSink"
        let stateTypes = model.surface.authoredStruct?.stateTypes.values.map { $0 } ?? []
        while stateTypes.contains(where: { $0.contains(sinkType) }) { sinkType += "_" }
        let walk = DeclSyntax(stringLiteral: """
        public func _visitFormalProjection<\(sinkType): SwiftTLA._NativeProjectionSink>(
            of snapshot: Self, into sink: inout \(sinkType)) throws -> \(nativeBoolType) {
            \(visits)
            return true
        }
        """)
        let projection = DeclSyntax(stringLiteral: """
        public func formalProjection(of snapshot: Self) throws -> SwiftTLA.TLAStateProjection {
            var sink = SwiftTLA._NativeProjectionCollector()
            _ = try _visitFormalProjection(of: snapshot, into: &sink)
            return try sink.projection()
        }
        """)
        return [table, projection, walk] + held
    }
}
