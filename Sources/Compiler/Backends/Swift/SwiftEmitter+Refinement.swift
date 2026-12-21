import SwiftSyntax
import SwiftTLA

extension SwiftEmitter {
    func parameterlessRefinementTarget() throws -> [DeclSyntax] {
        let hidden = program.layout.variables.filter { !$0.exposesPublicState }
        if model.authoredHeader != nil, hidden.isEmpty {
            return try authoredParameterlessRefinementTarget()
        }
        if hidden.isEmpty {
            return try nativeDeclarations("""
            public typealias Configuration = SwiftTLA.EmptyModelConfiguration
            public static func _machineForRefinement(_ state: State, configuration: SwiftTLA.EmptyModelConfiguration) throws -> Self {
                _machineForRefinement(state)
            }
            """)
        }
        guard hidden.count == 1, let pc = hidden.first, pc.declaration.origin == .programCounter,
              case .dictionary(let processType, .controlLocation) = program.variableTypes[pc.id] else {
            throw unsupported("refinement target requires a mapping for every hidden variable")
        }

        // The application State omits control. RefinementState must supply the whole snapshot.
        let pcField = try GeneratedMachineAPI.Variable(formalName: pc.formalName, id: pc.id)
        let fields = model.api.variables + [pcField]
        var declarations: [String] = []
        var parameters: [String] = []
        var identities: [String] = []
        var assignments: [String] = []
        var conversions: [String] = []
        var stateArguments: [String] = []
        for field in fields {
            let slot = program.layout.variables[field.id.ordinal]
            let type = program.variableTypes[field.id]!
            let name = field.swiftIdentifier
            let local = "_field\(field.id.ordinal)"
            let input: String
            if field.id == pc.id {
                // Every process has a location, so the control field is a total map.
                input = "SwiftTLA.TotalMap<\(try swiftType(processType)), Swift.String>"
            } else if case .dictionary(let key, let value) = type, containsSourceNominal(key) {
                input = "[\(try swiftType(key)): \(try swiftType(value))]"
            } else {
                input = try swiftType(type)
            }
            declarations.append("public let \(name): \(input)")
            parameters.append("\(name) \(local): \(input)")
            assignments.append("self.\(name) = \(local)")
            identities.append("\\Self.\(name): .init(swiftName: \(String(reflecting: name)), formalName: \(String(reflecting: slot.formalName)))")

            let storage = try swiftType(type)
            if field.id == pc.id || input != storage {
                let value = field.id == pc.id ? "try _location(entry.value)" : "entry.value"
                let entries = field.id == pc.id
                    ? "try SwiftTLA._nativeCheckedProjection(mapped.\(name)) as [\(try swiftType(processType)): Swift.String]"
                    : "mapped.\(name)"
                conversions.append("""
                var \(local): \(try swiftType(type)) = [:]
                for entry in \(entries) {
                    guard \(local).updateValue(\(value), forKey: entry.key) == nil else {
                        throw SwiftTLA.TLAStateProjectionDiagnostic.invalidValue(path: \(String(reflecting: slot.formalName)))
                    }
                }
                """)
                if field.id != pc.id {
                    // An authored field stored as another Swift type converts through its formal value.
                    let argument = needsStateProjection(field.id)
                        ? "try SwiftTLA._nativeCheckedProjection(\(local))" : local
                    stateArguments.append("\(field.argumentLabel): \(argument)")
                }
            } else {
                stateArguments.append("\(field.argumentLabel): " + (needsStateProjection(field.id)
                    ? "try SwiftTLA._nativeCheckedProjection(mapped.\(name))" : "mapped.\(name)"))
            }
        }
        let locations = program.layout.controlLocations.map {
            "case \(String(reflecting: $0.formalName)): return .location\($0.id.ordinal)"
        }
        // A returned Swift process stands at Position.finished. Its PlusCal location
        // is the generated Done label, which need not have that Swift spelling.
        let done = program.layout.controlLocations.first { $0.sourceName == CompilerControlSymbol.done.rawValue }
        let finished = done.map { "if $0 == .finished { return _ControlLocation.location\($0.id.ordinal) }" } ?? ""
        return try nativeDeclarations("""
        public typealias Configuration = SwiftTLA.EmptyModelConfiguration
        public struct RefinementState: SwiftTLA.GeneratedModelFields {
            \(declarations.joined(separator: "\n"))
            public init(\(parameters.joined(separator: ", "))) { \(assignments.joined(separator: "\n")) }
            public static var fieldIdentities: [PartialKeyPath<Self>: SwiftTLA.GeneratedModelFieldIdentity] {
                [\(identities.joined(separator: ",\n"))]
            }
        }
        private static func _location(_ label: \(nativeStringType)) throws -> _ControlLocation {
            switch label {
            \(locations.joined(separator: "\n"))
            default: throw SwiftTLA.TLAStateProjectionDiagnostic.invalidValue(path: \(String(reflecting: pc.formalName)))
            }
        }
        static func _machineForRefinement(_ state: State, position: [\(try swiftType(processType)): Position]) throws -> Self {
            let places = try position.mapValues {
                \(finished)
                return try _location($0.rawValue)
            }
            return Self(execution: Snapshot(state: state, \(variable(pc.id)): places))
        }
        public static func _machineForRefinement(_ mapped: RefinementState, configuration: SwiftTLA.EmptyModelConfiguration) throws -> Self {
            \(conversions.joined(separator: "\n"))
            return Self(execution: Snapshot(state: State(\(stateArguments.joined(separator: ", "))), \(variable(pc.id)): _field\(pc.id.ordinal)))
        }
        """)
    }

    private func authoredParameterlessRefinementTarget() throws -> [DeclSyntax] {
        let fields = try model.api.variables.map { field in
            let layout = program.layout.variables[field.id.ordinal]
            let type = try layout.generatedSwiftType ?? swiftType(program.variableTypes[field.id]!)
            return (name: field.swiftIdentifier, label: field.argumentLabel, type: type,
                    formal: layout.formalName, local: "_field\(field.id.ordinal)")
        }
        let declarations = fields.map { "public let \($0.name): \($0.type)" }.joined(separator: "\n")
        let parameters = fields.map { "\($0.label) \($0.local): \($0.type)" }.joined(separator: ", ")
        let assignments = fields.map { "self.\($0.name) = \($0.local)" }.joined(separator: "\n")
        let identities = fields.map { field in
            "\\Self.\(field.name): .init(swiftName: \(String(reflecting: field.name)), formalName: \(String(reflecting: field.formal)))"
        }.joined(separator: ",\n")
        let arguments = fields.map { "\($0.label): mapped.\($0.name)" }.joined(separator: ", ")
        return try nativeDeclarations("""
        public typealias Configuration = SwiftTLA.EmptyModelConfiguration
        public struct RefinementState: SwiftTLA.GeneratedModelFields {
            \(declarations)
            public init(\(parameters)) {
                \(assignments)
            }
            public static var fieldIdentities: [PartialKeyPath<Self>: SwiftTLA.GeneratedModelFieldIdentity] {
                [\(identities.isEmpty ? ":" : identities)]
            }
        }
        public static func _machineForRefinement(_ mapped: RefinementState, configuration: SwiftTLA.EmptyModelConfiguration) throws -> Self {
            return _machineForRefinement(State(\(arguments)))
        }
        """)
    }

    mutating func generatedRefinementParameters(_ refinement: CompiledGeneratedModelRefinement) throws -> String {
        try refinement.parameters.map { binding in
            try generatedRefinementArgument(binding, state: "")
        }.joined(separator: ", ")
    }

    private mutating func generatedRefinementArgument(_ binding: CompiledGeneratedModelBinding, state: String) throws -> String {
        "\(binding.fieldName): " + (try generatedRefinementValue(binding, state: state))
    }

    private mutating func generatedRefinementValue(_ binding: CompiledGeneratedModelBinding, state: String) throws -> String {
        let expression = binding.value.expression
        let value = try self.expression(expression, state: state)
        guard binding.projected else {
            // The abstract model receives a dictionary keyed by a source type as a Swift dictionary.
            if case .dictionary(let key, _) = expression.resultType, containsSourceNominal(key) {
                return "SwiftTLA._refinementFunction(\(value), key: { $0 }, value: { $0 })"
            }
            // The abstract field is a Swift dictionary or a total map: Swift picks the overload its type needs.
            if case .dictionary = expression.resultType {
                return "SwiftTLA._refinementField(\(value))"
            }
            return value
        }
        // The author's refinement mapping, written as plain Swift that Swift type-checks against the abstract
        // model's field: a struct is built with its memberwise initializer, an enum by an exhaustive switch.
        let conversion = try refinementConversion(value, from: expression.resultType)
        return "/* refinement mapping of \(binding.fieldName) */ "
            + (conversion.throws ? "try " : "") + conversion.code
    }

    /// `value`, of the concrete model's type `type`, rebuilt as the abstract model's type that receives it, and
    /// whether that can throw. The abstract type is the receiving context's, so the conversion names no abstract
    /// type: a field the abstract struct lacks, a wrong field type or an unhandled case is a Swift compile error
    /// at this mapping. Each body is one expression, so Swift infers it from the field it is passed to.
    func refinementConversion(_ value: String, from type: CompiledValueType) throws -> (code: String, throws: Bool) {
        func mapping(_ body: String, throws canThrow: Bool) throws -> (code: String, throws: Bool) {
            let source = try swiftType(type)
            return ("SwiftTLA._refinementMapping(\(value)) { (_refinementValue: \(source)) in \(canThrow ? "try " : "")\(body) }", canThrow)
        }
        func members(_ parts: [(label: String, value: String, type: CompiledValueType)]) throws -> (String, Bool) {
            var throwing = false
            let arguments = try parts.map { part -> String in
                let converted = try refinementConversion(part.value, from: part.type)
                throwing = throwing || converted.throws
                return "\(part.label)\(converted.code)"
            }
            return (arguments.joined(separator: ", "), throwing)
        }
        switch type {
        case .bool:
            return (value, false)
        case .int:
            return ("SwiftTLA._refinementInteger(\(value))", true)
        case .string:
            return ("SwiftTLA._refinementString(\(value))", true)
        case .named(let name) where program.enums.variants[name] != nil && !program.enums.isRecursiveVariant(name):
            guard let variant = program.enums.variants[name] else { throw unsupported("refinement variant \(name)") }
            var throwing = false
            let cases = try variant.cases.map { declared in
                let caseName = ".`\(declared.name)`"
                if declared.payload.isEmpty { return "case \(caseName): \(caseName)" }
                let names = declared.payload.indices.map { "payload\($0)" }
                let arguments = try declared.payload.indices.map { index in
                    let converted = try refinementConversion(names[index], from: declared.payload[index])
                    throwing = throwing || converted.throws
                    let label = declared.labels.map { "\($0[index]): " } ?? ""
                    return label + (converted.throws ? "try " : "") + converted.code
                }
                let pattern = names.map { "let \($0)" }.joined(separator: ", ")
                return "case \(caseName)(\(pattern)): \(caseName)(\(arguments.joined(separator: ", ")))"
            }
            let mapped = try mapping("switch _refinementValue { \(cases.joined(separator: "\n")) }", throws: false)
            return (mapped.code, throwing)
        case .named:
            return ("SwiftTLA._refinementCase(\(value))", true)
        case .modelValue:
            return ("SwiftTLA._nativeRefinementRawValue(\(value).rawValue)", true)
        case .nominalRecord(_, let fields), .record(let fields):
            let (arguments, throwing) = try members(fields.indices.map {
                ("\(fieldName(type, index: $0, escaped: false)): ", fieldRead("_refinementValue", type: type, index: $0), fields[$0].type)
            })
            let mapped = try mapping(".init(\(arguments))", throws: throwing)
            return (mapped.code, mapped.throws || fields.indices.contains { checksDictionaryFieldProjection(type, index: $0) })
        case .tuple(let elements):
            let (arguments, throwing) = try members(elements.indices.map {
                ("\(fieldName(type, index: $0, escaped: false)): ", fieldRead("_refinementValue", type: type, index: $0), elements[$0])
            })
            return try mapping(".init(\(arguments))", throws: throwing)
        case .oneOf(let first, let second):
            let left = try refinementConversion("member", from: first), right = try refinementConversion("member", from: second)
            let mark = { (converted: (code: String, throws: Bool)) in (converted.throws ? "try " : "") + converted.code }
            let body = try mapping("switch _refinementValue { case .first(let member): .first(\(mark(left))) "
                + "case .second(let member): .second(\(mark(right))) }", throws: false)
            return (body.code, left.throws || right.throws)
        case .array(let element), .set(let element):
            let member = try refinementConversion("member", from: element)
            let map = "\(member.throws ? "try " : "")_refinementValue.map { member in \(member.throws ? "try " : "")\(member.code) }"
            let isSet = if case .set = type { true } else { false }
            let body = try mapping(isSet ? ".init(\(map))" : map, throws: false)
            return (body.code, member.throws)
        case .dictionary(let key, let element):
            let keyCode = try refinementConversion("entry", from: key)
            let valueCode = try refinementConversion("entry", from: element)
            let throwing = keyCode.throws || valueCode.throws
            let keyType = try swiftType(key), valueType = try swiftType(element)
            return ("SwiftTLA._refinementFunction(\(value), key: { (entry: \(keyType)) in \(keyCode.throws ? "try " : "")"
                + keyCode.code
                + " }, value: { (entry: \(valueType)) in \(valueCode.throws ? "try " : "")"
                + valueCode.code + " })", throwing)
        default:
            throw unsupported("refinement mapping of \(type)")
        }
    }

    mutating func refinementDeclarations() throws -> [DeclSyntax] {
        let fragments = NativeExpressionFragments()
        expressionFragments = fragments
        defer { expressionFragments = nil }
        var declarations: [DeclSyntax] = []
        var checks: [String] = []
        // A refinement of a builder module has no machine for its abstract side.
        let unsupported = program.refinements.map { refinement in
            "if checking.contains(.\(propertyCases[refinement.id]!)) { throw ExplorationError.unsupportedRefinement(\(String(reflecting: propertyCases[refinement.id]!))) }"
        }
        for (index, refinement) in program.generatedRefinements.enumerated() {
            let target = refinement.targetModelType
            let property = propertyCases[refinement.id]!
            if refinement.destination == .model {
                let owner = String(target.dropLast(".Machine".count))
                let inputs = try refinement.state.map { binding in
                    let value = try generatedRefinementValue(binding, state: "state.")
                    return "\(binding.fieldName): { state in \(value) }"
                }.joined(separator: ", ")
                let arguments = inputs.isEmpty ? "" : ", " + inputs
                let carries = program.layout.variables.contains { !$0.exposesPublicState }
                let storage = carries ? "{ (source: Snapshot) in source._swiftTLACarried }" : "{ (_: Snapshot) in () }"
                // A trailing closure can bind to an omitted field. Keep the checker inside the
                // argument list so Swift diagnoses the missing field by its label.
                checks.append("""
                if checking.contains(.\(property)) {
                    let failure = try \(owner)._swiftTLAProject(\(storage)\(arguments), { initial, mapping in
                        try graph._checkRefinement(.\(property), initialMachines: initial,
                            abstractBehavior: .\(refinement.behavior.rawValue), mapping: mapping)
                    })
                    if let failure { failures[.\(property)] = failure }
                }
                """)
                continue
            }
            let parameters = try generatedRefinementParameters(refinement)
            let (projections, arguments) = try projectingStateOnce { emitter in
                try refinement.state.map { binding in
                    try emitter.generatedRefinementArgument(binding, state: "state.")
                }
            }
            let state = arguments.joined(separator: ", ")
            let mapping = "_mapRefinement\(index)"
            // A target with explicit process control receives the full execution state.
            let attempt = parameters.isEmpty ? "try " : ""
            declarations += try fragments.declarations("""
            private func \(mapping)(_ state: Snapshot, configuration abstractConfiguration: \(target).Configuration) throws -> \(target) {
                \(projections.map { $0 + "\n" }.joined())let abstractState = \(target).RefinementState(\(state))
                return \(attempt)\(target)._machineForRefinement(abstractState, configuration: abstractConfiguration)
            }
            """)
            checks.append("""
            if checking.contains(.\(property)) {
                func check(_ configuration: \(target).Configuration) throws -> RefinementFailure<Snapshot, Action>? {
                    try graph._checkRefinement(.\(property),
                        initialMachines: \(target).initialMachines(configuration: configuration),
                        abstractBehavior: .\(refinement.behavior.rawValue)
                    ) { try \(mapping)($0, configuration: configuration) }
                }
                if let failure = try check(\(target).Configuration(\(parameters))) {
                    failures[.\(property)] = failure
                }
            }
            """)
        }
        let failureType = "RefinementFailure<Snapshot, Action>"
        let body = checks.isEmpty
            ? unsupported.joined(separator: "\n") + "\nreturn [:]"
            : "var failures: [Property: \(failureType)] = [:]\n"
                + (checks + unsupported).joined(separator: "\n") + "\nreturn failures"
        let set = swiftCollectionName("Set")
        let checking = "checking: \(set)<Property> = \(set)(Property.allCases)"
        declarations += try fragments.declarations("""
        public static var refinementProperties: [Property] {
            [\((program.refinements.map(\.id) + program.generatedRefinements.map(\.id)).map {
                ".\(propertyCases[$0]!)"
            }.joined(separator: ", "))]
        }
        public func refinementFailures(in graph: inout ReachabilityGraph<Self>, \(checking)) throws -> [Property: \(failureType)] {
            \(body)
        }
        """)
        return declarations
    }
}
