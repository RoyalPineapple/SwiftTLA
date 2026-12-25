import SwiftSyntax
import SwiftParser
import SwiftTLA
import SwiftTLACompilerSupport

extension SwiftEmitter {
    /// Serialize resolved native values only at the independent validation boundary.
    /// Every model gets the typed walk; the materialised projection is its fallback.
    func formalProjectionDeclarations() throws -> [DeclSyntax] {
        let fields = try program.layout.variables.map { variable in
            let name = variable.formalName
            guard TLAStateProjection.Token(validating: name) != nil else {
                throw unsupported("invalid formal state identifier: \(name)")
            }
            let type = program.variableTypes[variable.id]!
            return (formalName: name, id: variable.id, type: type)
        }
        let tokens = fields.map { field in
            "SwiftTLA._nativeFormalProjectionToken(validating: \(String(reflecting: field.formalName)))!"
        }.joined(separator: ", ")
        // A generic type has no static stored properties; a generic machine computes its table.
        let table = DeclSyntax(stringLiteral: program.typeParameters.isEmpty ? """
        private static let __swifttlaFormalProjectionTokens: [SwiftTLA.TLAStateProjection.Token] = [\(tokens)]
        """ : """
        private static var __swifttlaFormalProjectionTokens: [SwiftTLA.TLAStateProjection.Token] { [\(tokens)] }
        """)
        let visits = try formalVisits(fields) { try stateValue($0, prefix: "snapshot.") }
        var sinkType = "__SwiftTLAProjectionSink"
        while fields.contains(where: { field in (try? swiftType(field.type))?.contains(sinkType) ?? false }) { sinkType += "_" }
        let walk = DeclSyntax(stringLiteral: """
        public func _visitFormalProjection<\(sinkType): SwiftTLA._NativeProjectionSink>(
            of snapshot: Snapshot, into sink: inout \(sinkType)) throws -> \(nativeBoolType) {
            \(visits.joined(separator: "\n"))
            return true
        }
        """)
        let projection: DeclSyntax
        if program.layout.variables.contains(where: { $0.declaration.name == TransitionEffectCall.root })
            || fields.contains(where: { hasConstantFunctionDomain($0.type) }) {
            projection = DeclSyntax(stringLiteral: """
            public func formalProjection(of snapshot: Snapshot) throws -> SwiftTLA.TLAStateProjection {
                var sink = SwiftTLA._NativeProjectionCollector()
                _ = try _visitFormalProjection(of: snapshot, into: &sink)
                return try sink.projection()
            }
            """)
        } else {
            let entries = try fields.enumerated().map { index, field in
                let value = try materializedSnapshotValue(field.id, type: field.type)
                return "SwiftTLA._nativeFormalProjectionEntry(Self.__swifttlaFormalProjectionTokens, at: \(index), value: \(value))"
            }.joined(separator: ",\n")
            projection = DeclSyntax(stringLiteral: """
            public func formalProjection(of snapshot: Snapshot) throws -> SwiftTLA.TLAStateProjection {
                try SwiftTLA._nativeFormalProjection([\(entries)])
            }
            """)
        }
        return [table, projection, walk] + (try heldFieldsDeclaration(fields))
    }

    /// Each field's visit of the projection sink, in the projection's canonical order: the UTF-8 order of the formal
    /// names. `read` is where the field's value is read.
    private func formalVisits(
        _ fields: [(formalName: String, id: VariableID, type: CompiledValueType)], read: (VariableID) throws -> String
    ) throws -> [String] {
        let order = fields.indices.sorted { fields[$0].formalName.utf8.lexicographicallyPrecedes(fields[$1].formalName.utf8) }
        return try order.map { index in
            let field = fields[index]
            let token = "SwiftTLA._nativeFormalProjectionToken(Self.__swifttlaFormalProjectionTokens, at: \(index))"
            let value = try read(field.id)
            if program.layout.variables[field.id.ordinal].declaration.name == TransitionEffectCall.root {
                return "try sink.field(\(token), \(value)) { try $1.projected(.tuple(try $0.map { try $0.formalValue })) }"
            }
            return "try sink.field(\(token), \(value), \(try formalVisit(field.type)))"
        }
    }

    /// Every field of the author's struct, listed once (`_HeldFields`): each field the export writes, at its formal
    /// name, read from the struct, then each setting. The library builds the state's identity, its hash and its export
    /// from this one list, so the struct is the state. Only a model whose struct holds every field (`heldStored`) has
    /// one.
    private func heldFieldsDeclaration(
        _ fields: [(formalName: String, id: VariableID, type: CompiledValueType)]
    ) throws -> [DeclSyntax] {
        guard model.isSystemMember, heldStored() != nil else { return [] }
        let counter = authoredProcesses.count == 1 ? counter(of: 0)?.id : nil
        let kept = keptFields() ?? []
        func read(_ id: VariableID, _ model: String) throws -> String {
            if let field = stateMemberNames[id] { return try nativeStateValue(id, from: "\(model).\(field)") }
            if id == counter { return "Self._authoredLocation(\(model)._swiftTLAPosition)" }
            // A value the process keeps between its turns is stored on the struct in the machine's representation.
            if let stored = kept.first(where: { $0.variable == id }) { return "\(model).\(stored.property)" }
            return self.model.effectsType == nil ? "[SwiftTLA.TransitionEffectObservation]()"
                : "\(model)._swiftTLAOutputs._said.map(type(of: \(model)._swiftTLAOutputs)._observation)"
        }
        let order = fields.indices.sorted { fields[$0].formalName.utf8.lexicographicallyPrecedes(fields[$1].formalName.utf8) }
        let visits = try order.map { index in
            let field = fields[index]
            let token = "SwiftTLA._nativeFormalProjectionToken(Self.__swifttlaFormalProjectionTokens, at: \(index))"
            let write = program.layout.variables[field.id.ordinal].declaration.name == TransitionEffectCall.root
                ? "{ try $1.projected(.tuple(try $0.map { try $0.formalValue })) }" : try formalVisit(field.type)
            return "try visitor.field(\(token), \(try read(field.id, "left")), \(try read(field.id, "right")), \(write))"
        } + program.layout.parameters.map {
            "try visitor.setting(left.`\($0.reference.name)`, right.`\($0.reference.name)`)"
        }
        return [DeclSyntax(stringLiteral: """
        @_documentation(visibility: internal)
        public static func _heldFields<Visitor: SwiftTLA._HeldFieldVisitor>(
            _ left: \(model.typeName), _ right: \(model.typeName), into visitor: inout Visitor) throws {
            \(visits.joined(separator: "\n"))
        }
        """)]
    }

    func formalValueExpression(_ value: String, type: CompiledValueType) throws -> String {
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
        case .controlLocation:
            return switching(program.layout.controlLocations.map {
                "case .location\($0.id.ordinal): return SwiftTLA._nativeFormalString(\(String(reflecting: $0.formalName)))"
            })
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
            return try formalDictionaryValueExpression(value, key: formalValue("entry.key", type: key), element: element)
        case .unknown: throw unsupported("unresolved formal projection type")
        }
    }

    func formalDictionaryValueExpression(_ value: String, key: String, element: CompiledValueType) throws -> String {
        """
        SwiftTLA.TLAValue.function(try \(value).reduce(into: [SwiftTLA.TLAValue: SwiftTLA.TLAValue]()) { result, entry in
            let key = \(key)
            let value = \(try formalValue("entry.value", type: element))
            guard result.updateValue(value, forKey: key) == nil else {
                throw TLAStateProjectionDiagnostic.invalidValue(path: "duplicate formal function key")
            }
        })
        """
    }

    func formalJSONValue(_ value: String, type: CompiledValueType) throws -> String {
        let resultType = try swiftType(type)
        let invalid = "throw TLAStateProjectionDiagnostic.invalidValue(path: \"formal initial state\")"
        func decode(_ body: String) -> String {
            "try { () throws -> \(resultType) in \(body) }()"
        }
        switch type {
        case .parameter: throw unsupported("a formal initial state that holds a key")
        case .int:
            return decode("guard case .integer(let result) = \(value) else { \(invalid) }; return result")
        case .bool:
            return decode("guard case .boolean(let result) = \(value) else { \(invalid) }; return result")
        case .string:
            return decode("guard case .string(let result) = \(value) else { \(invalid) }; return SwiftTLA._nativeSwiftString(result)")
        case .modelValue:
            return decode("guard case .string(let name) = \(value), let result = _ModelValue(rawValue: name) else { \(invalid) }; return result")
        case .named(let name) where program.enums.variants[name] != nil:
            throw unsupported("a formal initial state that holds the enum with payloads \(name)")
        case .named(let name):
            guard let members = program.enums.cases[name] else { throw unsupported("unresolved formal enum: \(name)") }
            let choices = try members.map { member in
                "if \(value) == \(try formalJSONLiteral(member.value)) { return .\(enumMember(member.name, of: name)) }"
            }.joined(separator: "\n")
            return decode("\(choices)\n\(invalid)")
        case .finite(let members):
            let choices = try members.enumerated().map { index, member in
                "if \(value) == \(try formalJSONLiteral(member)) { return .\(finiteCaseName(members, index: index)) }"
            }.joined(separator: "\n")
            return decode("\(choices)\n\(invalid)")
        case .set(let element):
            let member = try formalJSONValue("item", type: element)
            return decode("""
                guard case .array(let items) = \(value) else { \(invalid) }
                let members = try items.map { item in \(member) }
                let result = \(try swiftType(type))(members)
                guard result.count == members.count else { \(invalid) }
                return result
                """)
        case .array(let element):
            let member = try formalJSONValue("item", type: element)
            return decode("""
                let items: [TLAJSONValue]
                switch \(value) {
                case .array(let members): items = members
                case .object(let fields) where fields.isEmpty: items = []
                default: \(invalid)
                }
                return try items.map { item in \(member) }
                """)
        case .dictionary(let key, let element):
            // shortcut: sampled reconstruction handles integer function keys; extend for a configured non-integer key case.
            guard key == .int else { throw unsupported("formal JSON dictionary key type") }
            let member = try formalJSONValue("item", type: element)
            return decode("""
                var result: [\(nativeIntType): \(try swiftType(element))] = [:]
                switch \(value) {
                case .object(let fields):
                    for (name, item) in fields {
                        guard let key = \(nativeIntType)(name), \(nativeStringType)(key).utf8.elementsEqual(name.utf8) else { \(invalid) }
                        guard result.updateValue(\(member), forKey: key) == nil else { \(invalid) }
                    }
                case .array(let items):
                    for (offset, item) in items.enumerated() {
                        guard result.updateValue(\(member), forKey: offset + 1) == nil else { \(invalid) }
                    }
                default: \(invalid)
                }
                return result
                """)
        case .record(let fields), .nominalRecord(_, let fields):
            let decoded = try fields.enumerated().map { index, field in
                fieldArgument(try formalJSONValue("fields[\(String(reflecting: field.name))]!", type: field.type), type: type, index: index)
            }.joined(separator: ", ")
            let names = fields.map { String(reflecting: $0.name) }.joined(separator: ", ")
            return decode("""
                guard case .object(let fields) = \(value),
                      Set(fields.keys) == Set([\(names)]) else { \(invalid) }
                return \(resultType)(\(decoded))
                """)
        case .tuple(let elements):
            let decoded = try elements.enumerated().map { index, element in
                fieldArgument(try formalJSONValue("items[\(index)]", type: element), type: type, index: index)
            }.joined(separator: ", ")
            return decode("""
                guard case .array(let items) = \(value), items.count == \(elements.count) else { \(invalid) }
                return \(resultType)(\(decoded))
                """)
        case .unknown, .controlLocation, .union, .oneOf:
            throw unsupported("formal JSON initial value type")
        }
    }

    private func formalJSONLiteral(_ value: CompiledValue) throws -> String {
        switch try value.rendered(using: program.layout) {
        case .int(let value): return ".integer(\(value == Int.min ? "SwiftTLA._nativeIntMinimum()" : String(value)))"
        case .bool(let value): return ".boolean(\(value))"
        case .string(let value), .constant(let value): return ".string(\(String(reflecting: value)))"
        default: throw unsupported("formal JSON enum literal")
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
    private func hasConstantFunctionDomain(_ type: CompiledValueType) -> Bool {
        guard case .dictionary(.named(let name), _) = type, let cases = program.enums.cases[name], !cases.isEmpty else { return false }
        return cases.allSatisfy { if case .constant = $0.value { true } else { false } }
    }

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
        case .string: return .strings { "\($0)" }
        case .controlLocation:
            let locations = program.layout.controlLocations
            return classify(locations.map { .string($0.formalName) }, cases: locations.map { "location\($0.id.ordinal)" })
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
            switch type {
            case .parameter: return "try out.projected(value.tlaValue)"
            case .int: return "try out.integer(value)"
            case .bool: return "try out.boolean(value)"
            case .string: return "try out.string(value)"
            case .modelValue:
                let cases = typeDeclarations.modelValueCases.sorted { $0.key < $1.key }
                guard !cases.isEmpty else { throw unsupported("model value without cases") }
                return "switch value {\n" + cases.map {
                    "case .\($0.value): \(formalLiteralVisit(.constant($0.key)))"
                }.joined(separator: "\n") + "\n}"
            case .controlLocation:
                return "switch value {\n" + program.layout.controlLocations.map {
                    "case .location\($0.id.ordinal): \(formalLiteralVisit(.string($0.formalName)))"
                }.joined(separator: "\n") + "\n}"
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
