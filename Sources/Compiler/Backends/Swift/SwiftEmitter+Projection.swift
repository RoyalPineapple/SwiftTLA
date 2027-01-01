import SwiftSyntax
import SwiftParser
import SwiftTLA
import SwiftTLACompilerSupport
import typealias SwiftTLACheckedModel.FieldID

extension SwiftEmitter {
    /// One token table for the fields the state projects: the author's stored properties in the checked model's
    /// order, then the fields the machine keeps beside them (`hiddenFields`).
    var formalTokens: String {
        let home = model.surface.isOwnPart ? model.typeName : "Self"
        return "\(home).__swifttlaFormalProjectionTokens"
    }

    /// A field the state projects: one of the author's stored properties, or one the machine keeps beside them.
    enum ProjectedField: Hashable {
        case authored(FieldID)
        case hidden(HiddenField)

        /// The checked field it is, when it is one: the author's, or a process's.
        var checkedField: FieldID? {
            switch self {
            case .authored(let id), .hidden(.process(let id)): id
            case .hidden(.outputs): nil
            }
        }
    }

    /// The fields the state projects, in the order of the token table.
    var projectedFields: [ProjectedField] {
        checked.fields.indices.map(FieldID.init).filter { stateMemberNames[$0] != nil }.map(ProjectedField.authored)
            + hiddenFields.map(ProjectedField.hidden)
    }

    /// The place of checked field `id` in the token table (`formalTokens`).
    func formalTokenIndex(of id: FieldID) -> Int {
        projectedFields.firstIndex { $0 == .authored(id) || $0 == .hidden(.process(id)) }!
    }

    /// How many fields the token table (`formalTokens`) names.
    var formalTokenCount: Int { projectedFields.count }

    /// The TLA+ name of projected field `field`, as the export names it. A holder keeps outputs the gate keeps no field
    /// for; they take the name the gate gives outputs.
    func formalName(of field: ProjectedField) -> String {
        switch field {
        case .authored(let id), .hidden(.process(let id)): model.formalName(of: id)
        case .hidden(.outputs):
            checked.fields.indices.first { checked.fields[$0].storage == .effects }
                .map { model.formalName(of: FieldID($0)) } ?? "requestedEffects"
        }
    }

    /// The closure that writes the formal value of hidden field `field`.
    private func formalWrite(of field: HiddenField) throws -> String {
        switch field {
        case .process(let id):
            guard let write = try processFieldWrite(id) else { throw unsupported("a process field without a formal value") }
            return write
        case .outputs: return "{ try $1.projected(.tuple(try $0.map { try $0.formalValue })) }"
        }
    }

    /// Hidden field `field` of the state `state` names. A model its holder runs in place keeps it on the author's struct.
    private func hiddenValue(_ field: HiddenField, of state: String) throws -> String {
        guard readsOwnedValue else { return try value(of: field, prefix: state + ".") }
        guard let value = heldControl(field, on: state) else {
            throw unsupported("a projected holder variable without authored storage")
        }
        return value
    }

    /// Emit one canonical field walk. Composable models share that walk with
    /// structural identity. A standalone refinement writes directly to the sink.
    func formalProjectionDeclarations(domains: inout [DeclSyntax]) throws -> [DeclSyntax] {
        let fields = projectedFields
        let names = try fields.map { field in
            let name = formalName(of: field)
            guard TLAStateProjection.Token(validating: name) != nil else {
                throw unsupported("invalid formal state identifier: \(name)")
            }
            return name
        }
        let tokens = names.map {
            "SwiftTLA._nativeFormalProjectionToken(validating: \(String(reflecting: $0)))!"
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
        let order = fields.indices.sorted { names[$0].utf8.lexicographicallyPrecedes(names[$1].utf8) }
        for index in order {
            let token = "SwiftTLA._nativeFormalProjectionToken(\(formalTokens), at: \(index))"
            switch fields[index] {
            case .authored(let id):
                // A stored property of the author's struct is read and written as the author's value.
                let property = stateMemberNames[id]!
                let write = formalWrite(checked.fields[id.index].type)
                calls.append(member
                    ? "try visitor.field(\(token), { model in model.\(property) }, \(write))"
                    : "try sink.field(\(token), snapshot.\(property), \(write))")
            case .hidden(let field):
                let write = try formalWrite(of: field)
                if !member {
                    calls.append("try sink.field(\(token), \(try hiddenValue(field, of: "snapshot")), \(write))")
                } else if field == .outputs, !model.directOwner {
                    // A held model reads the outputs its holder hands it, or else the ones it keeps.
                    arrivals = ", arrivals: " + (try hiddenValue(field, of: "snapshot"))
                    guard let pending = heldControl(field, on: "model") else {
                        throw unsupported("a member without storage for its pending outputs")
                    }
                    calls.append("let arriving = visitor.arrivals\n"
                        + "try visitor.field(\(token), { model in arriving ?? \(pending) }, \(write))")
                } else {
                    calls.append("try visitor.field(\(token), { model in \(try hiddenValue(field, of: "model")) }, \(write))")
                }
            }
        }
        let held = member ? try nativeDeclarations(SwiftBackend.holderFields(model.typeName, read: calls,
            settings: checkedSettings.map(\.name.unescapedSwift), members: model.surface.ownedMembers)) : []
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
        let spelled = Array(model.surface.authoredStruct?.stateTypes.values ?? [:].values)
        while spelled.contains(where: { $0.contains(sinkType) }) { sinkType += "_" }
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
