import SwiftSyntax
import SwiftTLA

extension NativeSwiftEmitter {
    func parameterlessRefinementTarget() throws -> [DeclSyntax] {
        let hidden = program.layout.variables.filter { $0.declaration.origin != .source }
        if hidden.isEmpty {
            guard model.authoredHeader != nil else {
                return try nativeDeclarations("""
                public typealias Configuration = SwiftTLA.EmptyModelConfiguration
                public static func _machineForRefinement(_ state: State, configuration: SwiftTLA.EmptyModelConfiguration) throws -> Self {
                    _machineForRefinement(state)
                }
                """)
            }
            return try authoredParameterlessRefinementTarget()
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
                input = "[\(try swiftType(processType)): Swift.String]"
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
                conversions.append("""
                var \(local): \(try swiftType(type)) = [:]
                for entry in mapped.\(name) {
                    guard \(local).updateValue(\(value), forKey: entry.key) == nil else {
                        throw SwiftTLA.TLAStateProjectionDiagnostic.invalidValue(path: \(String(reflecting: slot.formalName)))
                    }
                }
                """)
                if field.id != pc.id { stateArguments.append("\(field.argumentLabel): \(local)") }
            } else {
                stateArguments.append("\(field.argumentLabel): mapped.\(name)")
            }
        }
        let locations = program.layout.controlLocations.map {
            "case SwiftTLA._NativeString(formalString: \(String(reflecting: $0.formalName))): return .location\($0.id.ordinal)"
        }
        return try nativeDeclarations("""
        public typealias Configuration = SwiftTLA.EmptyModelConfiguration
        public struct RefinementState: SwiftTLA.GeneratedModelFields {
            \(declarations.joined(separator: "\n"))
            public init(\(parameters.joined(separator: ", "))) { \(assignments.joined(separator: "\n")) }
            public static var fieldIdentities: [PartialKeyPath<Self>: SwiftTLA.GeneratedModelFieldIdentity] {
                [\(identities.joined(separator: ",\n"))]
            }
        }
        public static func _machineForRefinement(_ mapped: RefinementState, configuration: SwiftTLA.EmptyModelConfiguration) throws -> Self {
            func _location(_ label: Swift.String) throws -> _ControlLocation {
                switch SwiftTLA._NativeString(formalString: label) {
                \(locations.joined(separator: "\n"))
                default: throw SwiftTLA.TLAStateProjectionDiagnostic.invalidValue(path: \(String(reflecting: pc.formalName)))
                }
            }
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
            _machineForRefinement(State(\(arguments)))
        }
        """)
    }

    mutating func generatedRefinementParameters(_ refinement: CompiledGeneratedModelRefinement) throws -> String {
        try refinement.parameters.map { binding in
            try generatedRefinementArgument(binding, state: "")
        }.joined(separator: ", ")
    }

    private mutating func generatedRefinementArgument(_ binding: CompiledGeneratedModelBinding, state: String) throws -> String {
        let expression = binding.value.expression
        let value = try self.expression(expression, state: state)
        guard binding.projected else { return "\(binding.fieldName): \(value)" }
        // The author's refinement mapping, written as plain Swift that Swift type-checks against the abstract
        // model's field: a struct is built with its memberwise initializer, an enum by an exhaustive switch.
        return "\(binding.fieldName): /* refinement mapping of \(binding.fieldName) */ "
            + (try refinementConversion(value, from: expression.resultType))
    }

    /// `value`, of the concrete model's type `type`, rebuilt as the abstract model's type that receives it.
    /// The abstract type is the receiving context's, so the conversion names no abstract type: a field the
    /// abstract struct lacks, a wrong field type or an unhandled case is a Swift compile error at this mapping.
    func refinementConversion(_ value: String, from type: CompiledValueType) throws -> String {
        let source = try swiftType(type)
        func closure(_ body: String) -> String {
            "(try { (_refinementValue: \(source)) throws in\n\(body)\n}(\(value)))"
        }
        switch type {
        case .int, .bool, .string:
            return value
        case .named(let name):
            guard let cases = program.enums.cases[name] else { throw unsupported("refinement mapping of \(name)") }
            let arms = cases.map { "case .\(enumMember($0.name, of: name)): return .\(enumMember($0.name, of: name))" }
            return closure("switch _refinementValue {\n\(arms.joined(separator: "\n"))\n}")
        case .modelValue:
            return "(try SwiftTLA._NativeMachineOperations.refinementRawValue(\(value).rawValue))"
        case .nominalRecord(_, let fields), .record(let fields):
            let arguments = try fields.indices.map { index in
                "\(fieldName(type, index: index, escaped: false)): "
                    + (try refinementConversion(fieldRead("_refinementValue", type: type, index: index), from: fields[index].type))
            }
            return closure("return .init(\(arguments.joined(separator: ", ")))")
        case .tuple(let elements):
            let arguments = try elements.indices.map { index in
                "\(fieldName(type, index: index, escaped: false)): "
                    + (try refinementConversion(fieldRead("_refinementValue", type: type, index: index), from: elements[index]))
            }
            return closure("return .init(\(arguments.joined(separator: ", ")))")
        case .oneOf(let first, let second):
            return closure("""
            switch _refinementValue {
            case .first(let member): return .first(\(try refinementConversion("member", from: first)))
            case .second(let member): return .second(\(try refinementConversion("member", from: second)))
            }
            """)
        case .array(let element):
            return "(try \(value).map { (member: \(try swiftType(element))) throws in \(try refinementConversion("member", from: element)) })"
        case .set(let element):
            return "(.init(try \(value).map { (member: \(try swiftType(element))) throws in \(try refinementConversion("member", from: element)) }))"
        case .dictionary(let key, let element):
            return "(.init(uniqueKeysWithValues: try \(value).map { entry in (\(try refinementConversion("entry.key", from: key)), "
                + "\(try refinementConversion("entry.value", from: element))) }))"
        default:
            throw unsupported("refinement mapping of \(type)")
        }
    }

    func supportsNativeRefinement(_ refinement: CompiledRefinementProgram) -> Bool {
        let abstract = refinement.abstract
        return abstract.layout.variables.allSatisfy { $0.declaration.origin == .source }
            && abstract.layout.parameters.allSatisfy { parameter in
                program.layout.parameters.contains { concrete in
                    concrete.reference == parameter.reference
                        && program.bindingTypes[concrete.binder] == abstract.bindingTypes[parameter.binder]
                }
            }
    }

    mutating func refinementDeclarations(nested: Bool) throws -> [DeclSyntax] {
        let fragments = NativeExpressionFragments()
        expressionFragments = fragments
        defer { expressionFragments = nil }
        var declarations: [DeclSyntax] = []
        var checks: [String] = []
        let unsupported = program.refinements.filter { !supportsNativeRefinement($0) }.map { refinement in
            "if checking.contains(.\(propertyCases[refinement.id]!)) { throw ExplorationError.unsupportedRefinement(\(String(reflecting: propertyCases[refinement.id]!))) }"
        }
        if !nested {
            for (index, refinement) in program.refinements.enumerated() where supportsNativeRefinement(refinement) {
                let name = "_Refinement\(index)"
                let abstractModel = try MacroCompilation(program: refinement.abstract, surface: GeneratedSurface(typeName: name))
                var abstractEmitter = NativeSwiftEmitter(model: abstractModel, sharedTypes: typeDeclarations)
                let members = try abstractEmitter.machineMembers(nested: true).map(\.description).joined(separator: "\n")
                let configurationArguments = refinement.abstract.layout.parameters.map { parameter in
                    "\(parameter.reference.name): configuration.`\(parameter.reference.name)`"
                }.joined(separator: ", ")
                let configuration = "try \(name).Configuration(\(configurationArguments))"
                let hasConfiguration = !refinement.abstract.layout.parameters.isEmpty
                declarations += try fragments.declarations("""
                @_documentation(visibility: internal)
                public struct \(name): StateMachine {
                    \(members)
                    fileprivate static func _mapped(_ state: State\(hasConfiguration ? ", configuration: Configuration" : "")) -> Self {
                        Self(execution: Snapshot(state: state)\(hasConfiguration ? ", configuration: configuration" : ""))
                    }
                }
                """)
                // Every mapped variable reads the one snapshot `state`.
                let (projections, values) = try projectingStateOnce { emitter in
                    try refinement.variableMappings.enumerated().map { offset, query in
                        let type = try emitter.swiftType(query.expression.resultType)
                        return "let value\(offset): \(type) = \(try emitter.expression(query.expression))"
                    }
                }
                let arguments = abstractModel.api.variables.enumerated().map {
                    "\($0.element.argumentLabel): value\($0.offset)"
                }.joined(separator: ", ")
                declarations += try fragments.declarations("""
                private func _mapRefinement\(index)(_ state: Snapshot) throws -> \(name) {
                    \((projections + values).joined(separator: "\n"))
                    return \(name)._mapped(.init(\(arguments))\(hasConfiguration ? ", configuration: \(configuration)" : ""))
                }
                """)
                checks.append("""
                if checking.contains(.\(propertyCases[refinement.id]!)), let failure = try graph.refinementFailure(initialMachines: \(name).initialMachines(\(hasConfiguration ? "configuration: \(configuration)" : "")), mapping: _mapRefinement\(index)) {
                    failures[.\(propertyCases[refinement.id]!)] = failure
                }
                """)
            }
            for (index, refinement) in program.generatedRefinements.enumerated() {
                let target = refinement.targetModelType
                let parameters = try generatedRefinementParameters(refinement)
                let (projections, arguments) = try projectingStateOnce { emitter in
                    try refinement.state.map { binding in
                        try emitter.generatedRefinementArgument(binding, state: "state.")
                    }
                }
                let state = arguments.joined(separator: ", ")
                let property = propertyCases[refinement.id]!
                let mapping = "_mapRefinement\(program.refinements.count + index)"
                declarations += try fragments.declarations("""
                private func \(mapping)(_ state: Snapshot, configuration abstractConfiguration: \(target).Configuration) throws -> \(target) {
                    \(projections.map { $0 + "\n" }.joined())let abstractState = \(target).RefinementState(\(state))
                    return \(parameters.isEmpty ? "try " : "")\(target)._machineForRefinement(abstractState, configuration: abstractConfiguration)
                }
                """)
                checks.append("""
                if checking.contains(.\(property)) {
                    func check(_ configuration: \(target).Configuration) throws -> RefinementFailure<Snapshot, Action>? {
                        try graph.refinementFailure(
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
        }
        let body = checks.isEmpty
            ? unsupported.joined(separator: "\n") + "\nreturn [:]"
            : "var failures: [Property: RefinementFailure<Snapshot, Action>] = [:]\n"
                + (checks + unsupported).joined(separator: "\n") + "\nreturn failures"
        declarations += try fragments.declarations("""
        public static var refinementProperties: [Property] {
            [\((program.refinements.map(\.id) + program.generatedRefinements.map(\.id)).map {
                ".\(propertyCases[$0]!)"
            }.joined(separator: ", "))]
        }
        public func refinementFailures(in graph: inout ReachabilityGraph<Self>, checking: Set<Property> = Set(Property.allCases)) throws -> [Property: RefinementFailure<Snapshot, Action>] {
            \(body)
        }
        """)
        return declarations
    }
}
