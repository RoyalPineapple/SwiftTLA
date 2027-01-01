import SwiftSyntax
import SwiftParser
import SwiftTLA
import SwiftTLACompilerSupport
import typealias SwiftTLACheckedModel.FieldID

extension HiddenField {
    /// The export keeps a process's fields and the outputs. It keeps no procedure frames, which go with the lowered
    /// program.
    var isProjected: Bool {
        if case .procedure = self { false } else { true }
    }
}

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
    }

    /// The fields the state projects, in the order of the token table.
    var projectedFields: [ProjectedField] {
        checked.fields.indices.map(FieldID.init).filter { stateMemberNames[$0] != nil }.map(ProjectedField.authored)
            + hiddenFields.filter(\.isProjected).map(ProjectedField.hidden)
    }

    /// The place of checked field `id` in the token table (`formalTokens`).
    func formalTokenIndex(of id: FieldID) -> Int {
        projectedFields.firstIndex { $0 == .authored(id) || $0 == .hidden(.process(id)) }!
    }

    /// How many fields the token table (`formalTokens`) names.
    var formalTokenCount: Int { projectedFields.count }

    /// The TLA+ name of projected field `field`, as the export names it. A holder keeps outputs the gate keeps no field
    /// for; they take the name the gate gives outputs.
    private func formalName(of field: ProjectedField) -> String {
        switch field {
        case .authored(let id), .hidden(.process(let id)): model.formalName(of: id)
        case .hidden(.outputs):
            checked.fields.indices.first { checked.fields[$0].storage == .effects }
                .map { model.formalName(of: FieldID($0)) } ?? "requestedEffects"
        case .hidden(.procedure): preconditionFailure("the export keeps no procedure frames")
        }
    }

    /// The closure that writes the formal value of hidden field `field`.
    private func formalWrite(of field: HiddenField) throws -> String {
        switch field {
        case .process(let id):
            guard let write = try processFieldWrite(id) else { throw unsupported("a process field without a formal value") }
            return write
        case .outputs: return "{ try $1.projected(.tuple(try $0.map { try $0.formalValue })) }"
        case .procedure: throw unsupported("a procedure frame, which the export does not keep")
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

    func formalValueExpression(_ value: String, type: CompiledValueType) throws -> String {
        if type.optionalScalar != nil { return "(\(value)).tlaValue" }
        func switching(_ cases: [String]) -> String {
            "try { () throws -> SwiftTLA.TLAValue in\nswitch \(value) {\n\(cases.joined(separator: "\n"))\n} }()"
        }
        switch type {
        case .parameter: return "\(value).tlaValue"
        case .int: return "SwiftTLA._nativeFormalInt(\(value))"
        case .bool: return "SwiftTLA.TLAValue.bool(\(value))"
        // A caller can supply a stored string that is not composed. An enum's raw value keeps its exact spelling.
        case .string: return "SwiftTLA._nativeFormalString(SwiftTLA._nativeSwiftString(\(value)))"
        case .modelValue: return "SwiftTLA.TLAValue.constant(\(value).rawValue)"
        // A process position's raw value is its formal label.
        case .controlLocation: return "SwiftTLA._nativeFormalString(\(value).rawValue)"
        case .named(let name) where program.enums.variants[name] != nil:
            // The enum's own conformance writes its tagged records, recursively.
            return "\(value).tlaValue"
        case .named(let name):
            guard let members = program.enums.cases[name] else { throw unsupported("unresolved formal enum: \(name)") }
            return switching(try members.map {
                "case .\(enumMember($0.name, of: name)): return \(try formalLiteral($0.value))"
            })
        case .finite(let members):
            return switching(try members.indices.map {
                "case .\(finiteCaseName(members, index: $0)): return \(try formalLiteral(members[$0]))"
            })
        case .union, .oneOf:
            return switching(try (type.unionAlternatives ?? []).enumerated().map {
                "case .\(unionCase(type, index: $0.offset))(let payload): return \(try formalValue("payload", type: $0.element))"
            })
        case .set(let element):
            return "try SwiftTLA.TLAStateProjection.losslessSet(\(value)) { (element) throws -> SwiftTLA.TLAValue in \(try formalValue("element", type: element)) }"
        case .array(let element):
            return "SwiftTLA.TLAValue.tuple(try \(value).map { (element) throws -> SwiftTLA.TLAValue in \(try formalValue("element", type: element)) })"
        case .tuple(let elements):
            let values = try elements.enumerated().map {
                try formalValue(fieldRead(value, type: type, index: $0.offset), type: $0.element)
            }
            return "SwiftTLA.TLAValue.tuple([\(values.joined(separator: ", "))])"
        case .record(let fields), .nominalRecord(_, let fields):
            let values = try fields.enumerated().map {
                ".init(\(String(reflecting: $0.element.name)), \(try formalValue(fieldRead(value, type: type, index: $0.offset), type: $0.element.type)))"
            }
            return "SwiftTLA.TLAValue.record(TLARecord([\(values.joined(separator: ", "))]))"
        case .dictionary(let key, let element):
            return """
            SwiftTLA.TLAValue.function(try \(value).reduce(into: [SwiftTLA.TLAValue: SwiftTLA.TLAValue]()) { result, entry in
                let key = \(try formalValue("entry.key", type: key))
                let value = \(try formalValue("entry.value", type: element))
                guard result.updateValue(value, forKey: key) == nil else {
                    throw TLAStateProjectionDiagnostic.invalidValue(path: "duplicate formal function key")
                }
            })
            """
        case .unknown: throw unsupported("unresolved formal projection type")
        }
    }

    func formalLiteral(_ value: CompiledValue) throws -> String {
        renderedLiteral(try value.rendered(using: program.layout))
    }

    func renderedLiteral(_ value: TLAValue) -> String {
        func emit(_ value: TLAValue) -> String {
            switch value {
            case .int(let value): return "SwiftTLA._nativeFormalInt(\(value == Int.min ? "SwiftTLA._nativeIntMinimum()" : String(value)))"
            case .bool(let value): return "SwiftTLA.TLAValue.bool(\(value))"
            case .string(let value): return "SwiftTLA._nativeFormalString(\(String(reflecting: value)))"
            case .constant(let value): return "SwiftTLA.TLAValue.constant(\(String(reflecting: value)))"
            case .set(let values): return "SwiftTLA.TLAValue.set([\(values.sorted().map(emit).joined(separator: ", "))])"
            case .tuple(let values): return "SwiftTLA.TLAValue.tuple([\(values.map(emit).joined(separator: ", "))])"
            case .record(let fields): return "SwiftTLA.TLAValue.record(TLARecord([\(fields.fields.map { ".init(\(String(reflecting: $0.name)), \(emit($0.value)))" }.joined(separator: ", "))]))"
            case .function(let values):
                let entries = values.sorted { $0.key < $1.key }.map { "\(emit($0.key)): \(emit($0.value))" }
                return "SwiftTLA.TLAValue.function([\(entries.isEmpty ? ":" : entries.joined(separator: ", "))])"
            }
        }
        return emit(value)
    }
}

extension SwiftEmitter {
    /// How a function's keys project, decided from the key type alone.
    private enum FormalKeys {
        /// Never an integer or a string: the formal value is always a mapping.
        case mapping
        case integers
        /// Formal strings, read by the expression for `key`.
        case strings((String) throws -> String)
        /// Unknown until the keys are seen.
        case mixed
    }

    private func formalKeys(_ type: CompiledValueType) throws -> FormalKeys {
        func literals(_ values: [CompiledValue]) throws -> [TLAValue] {
            try values.map { try $0.rendered(using: program.layout) }
        }
        func classify(_ values: [TLAValue], cases: [String]) -> FormalKeys {
            if values.allSatisfy({ if case .int = $0 { false } else if case .string = $0 { false } else { true } }) { return .mapping }
            let strings = values.compactMap { if case .string(let text) = $0 { text } else { nil } }
            guard strings.count == values.count else { return .mixed }
            return .strings { key in
                "{ () -> \(nativeStringType) in switch \(key) {\n" + zip(cases, strings).map {
                    "case .\($0.0): return \(String(reflecting: $0.1))"
                }.joined(separator: "\n") + "\n} }()"
            }
        }
        switch type {
        // String keys project as strings and model values as constants: known only when the keys are seen.
        case .parameter: return .mixed
        case .int: return .integers
        case .string: return .strings { "SwiftTLA._nativeSwiftString(\($0))" }
        case .controlLocation: return .strings { "\($0).rawValue" }
        case .bool, .modelValue, .set, .array, .tuple, .record, .nominalRecord, .dictionary: return .mapping
        case .named(let name) where program.enums.variants[name] != nil: return .mapping
        case .named(let name):
            guard let members = program.enums.cases[name], !members.isEmpty else { return .mixed }
            return classify(try literals(members.map(\.value)), cases: members.map { enumMember($0.name, of: name) })
        case .finite(let members):
            guard !members.isEmpty else { return .mixed }
            return classify(try literals(members), cases: members.indices.map { finiteCaseName(members, index: $0) })
        case .union, .oneOf:
            for alternative in type.unionAlternatives ?? [] {
                guard case .mapping = try formalKeys(alternative) else { return .mixed }
            }
            return .mapping
        case .unknown: return .mixed
        }
    }

    /// A compile-time formal value written as a shared literal, or projected when it is not a valid projection value.
    private func formalLiteralVisit(_ value: TLAValue) -> String {
        guard (try? TLAStateProjection.validate(value, at: "")) != nil else {
            return "try out.projected(\(renderedLiteral(value)))"
        }
        let literal = sharedConstant("_nativeFormalLiteral", type: "SwiftTLA._NativeFormalLiteral",
            value: "SwiftTLA._NativeFormalLiteral(\(renderedLiteral(value)))")
        return "try out.literal(\(literal))"
    }

    /// The typed formal walk of one value: a reference to a shared `(value, &sink)` function.
    /// It writes the same formal value as `formalValue`, without building it.
    func formalVisit(_ type: CompiledValueType) throws -> String {
        try sharedFormalVisit(type) {
            if type.optionalScalar != nil { return "try out.projected(value.tlaValue)" }
            switch type {
            case .parameter: return "try out.projected(value.tlaValue)"
            case .int: return "try out.integer(value)"
            case .bool: return "try out.boolean(value)"
            case .string: return "try out.string(SwiftTLA._nativeSwiftString(value))"
            case .modelValue:
                let cases = typeDeclarations.modelValueCases.sorted { $0.key < $1.key }
                guard !cases.isEmpty else { throw unsupported("model value without cases") }
                return "switch value {\n" + cases.map {
                    "case .\($0.value): \(formalLiteralVisit(.constant($0.key)))"
                }.joined(separator: "\n") + "\n}"
            case .controlLocation: return "try out.string(value.rawValue)"
            case .named(let name) where program.enums.variants[name] != nil:
                return "try out.projected(value.tlaValue)"
            case .named(let name):
                guard let members = program.enums.cases[name] else { throw unsupported("unresolved formal enum: \(name)") }
                return "switch value {\n" + (try members.map {
                    "case .\(enumMember($0.name, of: name)): \(formalLiteralVisit(try $0.value.rendered(using: program.layout)))"
                }).joined(separator: "\n") + "\n}"
            case .finite(let members):
                return "switch value {\n" + (try members.indices.map {
                    "case .\(finiteCaseName(members, index: $0)): \(formalLiteralVisit(try members[$0].rendered(using: program.layout)))"
                }).joined(separator: "\n") + "\n}"
            case .union, .oneOf:
                let cases = try (type.unionAlternatives ?? []).enumerated().map { index, member in
                    "case .\(unionCase(type, index: index))(let item): try \(try formalVisit(member))(item, &out)"
                }
                return "switch value {\n\(cases.joined(separator: "\n"))\n}"
            case .set(let member):
                return "try out.members(value, \(try formalVisit(member)))"
            case .array(let element):
                return "try out.sequence(value, \(try formalVisit(element)))"
            case .tuple(let elements):
                let cases = try elements.enumerated().map { index, element in
                    "case \(index): try \(try formalVisit(element))(\(fieldRead("value", type: type, index: index)), &child)"
                }
                return """
                try out.tuple(\(elements.count)) { position, child in
                    switch position {
                    \(cases.joined(separator: "\n"))
                    default: throw SwiftTLA.TLAStateProjectionDiagnostic.invalidValue(path: "tuple position")
                    }
                }
                """
            case .record(let fields), .nominalRecord(_, let fields):
                let names = fields.map { String(reflecting: $0.name) }.joined(separator: ", ")
                let layout = sharedConstant("_nativeFormalRecord", type: "SwiftTLA._NativeProjectionRecord",
                    value: "SwiftTLA._NativeProjectionRecord([\(names)])")
                let cases = try fields.enumerated().map { index, field in
                    "case \(index): try \(try formalVisit(field.type))(\(fieldRead("value", type: type, index: index)), &child)"
                }
                return """
                try out.record(\(layout)) { ordinal, child in
                    switch ordinal {
                    \(cases.joined(separator: "\n"))
                    default: throw SwiftTLA.TLAStateProjectionDiagnostic.invalidValue(path: "record field ordinal")
                    }
                }
                """
            case .dictionary(let key, let member):
                switch try formalKeys(key) {
                case .mapping:
                    return "try out.function(value, key: \(try formalVisit(key)), value: \(try formalVisit(member)))"
                case .integers:
                    return "try out.integerFunction(value, value: \(try formalVisit(member)))"
                case .strings(let read):
                    return "try out.stringFunction(value, key: { key in \(try read("key")) }, value: \(try formalVisit(member)))"
                case .mixed:
                    return "try out.projected(\(try formalValue("value", type: type)))"
                }
            case .unknown: throw unsupported("unresolved formal projection type")
            }
        }
    }
}
