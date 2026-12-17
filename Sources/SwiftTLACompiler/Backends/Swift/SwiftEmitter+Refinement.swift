import SwiftSyntax
import SwiftTLA

extension SwiftEmitter {
    func parameterlessRefinementTarget() throws -> [DeclSyntax] {
        let hidden = program.layout.variables.filter { !$0.exposesPublicState }
        if model.authoredHeader != nil, hidden.allSatisfy(\.isControl) {
            return try authoredParameterlessRefinementTarget(controlFields: hidden)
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
                switch label {
                \(locations.joined(separator: "\n"))
                default: throw SwiftTLA.TLAStateProjectionDiagnostic.invalidValue(path: \(String(reflecting: pc.formalName)))
                }
            }
            \(conversions.joined(separator: "\n"))
            return Self(execution: Snapshot(state: State(\(stateArguments.joined(separator: ", "))), \(variable(pc.id)): _field\(pc.id.ordinal)))
        }
        """)
    }

    private func authoredParameterlessRefinementTarget(controlFields: [CompiledVariableLayout]) throws -> [DeclSyntax] {
        let publicFields = try model.api.variables.map { field in
            let layout = program.layout.variables[field.id.ordinal]
            let type = try layout.generatedSwiftType ?? swiftType(program.variableTypes[field.id]!)
            return (name: field.swiftIdentifier, label: field.argumentLabel, type: type,
                    formal: layout.formalName, local: "_field\(field.id.ordinal)")
        }
        var conversions: [String] = []
        var hiddenArguments: [String] = []
        let controls = try controlFields.map { layout in
            let field = try GeneratedMachineAPI.Variable(formalName: layout.declaration.name, id: layout.id)
            let type = program.variableTypes[field.id]!
            let local = "_field\(field.id.ordinal)"
            let projected = model.surface.refinementLabelFields.contains(layout.declaration.name)
            let input: String
            if projected {
                input = try refinementLabelInput(type, layout: layout, name: field.swiftIdentifier, into: &conversions)
            } else {
                input = try swiftType(type)
            }
            let value = projected ? local : "mapped.\(field.swiftIdentifier)"
            hiddenArguments.append("\(variable(layout.id)): \(value)")
            return (name: field.swiftIdentifier, label: field.argumentLabel, type: input, formal: layout.formalName, local: local)
        }
        let fields = publicFields + controls
        let declarations = fields.map { "public let \($0.name): \($0.type)" }.joined(separator: "\n")
        let parameters = fields.map { "\($0.label) \($0.local): \($0.type)" }.joined(separator: ", ")
        let assignments = fields.map { "self.\($0.name) = \($0.local)" }.joined(separator: "\n")
        let identities = fields.map { field in
            "\\Self.\(field.name): .init(swiftName: \(String(reflecting: field.name)), formalName: \(String(reflecting: field.formal)))"
        }.joined(separator: ",\n")
        let arguments = publicFields.map { "\($0.label): mapped.\($0.name)" }.joined(separator: ", ")
        let execution: String
        if controls.isEmpty {
            execution = "_machineForRefinement(State(\(arguments)))"
        } else {
            execution = "Self(execution: Snapshot(state: State(\(arguments)), \(hiddenArguments.joined(separator: ", "))))"
        }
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
            \(conversions.joined(separator: "\n"))
            return \(execution)
        }
        """)
    }

    private func refinementLabelInput(
        _ type: CompiledValueType, layout: CompiledVariableLayout, name: String, into conversions: inout [String]
    ) throws -> String {
        guard case .dictionary(let key, .named(let enumeration)) = type,
              let members = program.enums.cases[enumeration], !members.isEmpty else {
            throw unsupported("refinement labels for \(layout.formalName) require a string-valued enum dictionary")
        }
        let cases = try members.map { item in
            guard case .string(let label) = item.value else {
                throw unsupported("refinement labels for \(layout.formalName) require a string-valued enum dictionary")
            }
            return "case \(String(reflecting: label)): return .\(enumMember(item.name, of: enumeration))"
        }
        let ordinal = layout.id.ordinal
        let path = String(reflecting: layout.formalName)
        conversions.append("""
        func _controlLocation\(ordinal)(_ label: Swift.String) throws -> \(try swiftType(.named(enumeration))) {
            switch label {
            \(cases.joined(separator: "\n"))
            default: throw SwiftTLA.TLAStateProjectionDiagnostic.invalidValue(path: \(path))
            }
        }
        var _field\(ordinal): \(try swiftType(type)) = [:]
        for entry in mapped.\(name) {
            guard _field\(ordinal).updateValue(try _controlLocation\(ordinal)(entry.value), forKey: entry.key) == nil else {
                throw SwiftTLA.TLAStateProjectionDiagnostic.invalidValue(path: \(path))
            }
        }
        """)
        return "[\(try swiftType(key)): Swift.String]"
    }

    mutating func generatedRefinementParameters(_ refinement: CompiledGeneratedModelRefinement) throws -> String {
        try refinement.parameters.map { binding in
            try generatedRefinementArgument(binding, state: "")
        }.joined(separator: ", ")
    }

    private mutating func generatedRefinementArgument(_ binding: CompiledGeneratedModelBinding, state: String) throws -> String {
        let expression = binding.value.expression
        let value = try self.expression(expression, state: state)
        guard binding.projected else {
            // The abstract model receives a dictionary keyed by a source type as a Swift dictionary.
            if case .dictionary(let key, _) = expression.resultType, containsSourceNominal(key) {
                return "\(binding.fieldName): SwiftTLA._refinementFunction(\(value), key: { $0 }, value: { $0 })"
            }
            return "\(binding.fieldName): \(value)"
        }
        // The author's refinement mapping, written as plain Swift that Swift type-checks against the abstract
        // model's field: a struct is built with its memberwise initializer, an enum by an exhaustive switch.
        let conversion = try refinementConversion(value, from: expression.resultType)
        return "\(binding.fieldName): /* refinement mapping of \(binding.fieldName) */ "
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

    func supportsNativeRefinement(_ refinement: CompiledRefinementProgram) -> Bool {
        let abstract = refinement.abstract
        return abstract.layout.variables.allSatisfy(\.exposesPublicState)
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
                var abstractEmitter = SwiftEmitter(model: abstractModel, sharedTypes: typeDeclarations)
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
                    try refinement.variableMappings.map { binding in
                        let expression = binding.query.expression
                        let type = try emitter.swiftType(expression.resultType)
                        return "let value\(binding.target.id.ordinal): \(type) = \(try emitter.expression(expression))"
                    }
                }
                let arguments = try refinement.variableMappings.map { binding in
                    let target = binding.target
                    let field = try GeneratedMachineAPI.Variable(formalName: target.declaration.name, id: target.id)
                    return "\(field.argumentLabel): value\(target.id.ordinal)"
                }.joined(separator: ", ")
                declarations += try fragments.declarations("""
                private func _mapRefinement\(index)(_ state: Snapshot) throws -> \(name) {
                    \((projections + values).joined(separator: "\n"))
                    return \(name)._mapped(.init(\(arguments))\(hasConfiguration ? ", configuration: \(configuration)" : ""))
                }
                """)
                checks.append("""
                if checking.contains(.\(propertyCases[refinement.id]!)), let failure = try graph._checkRefinement(.\(propertyCases[refinement.id]!), \
                initialMachines: \(name).initialMachines(\(hasConfiguration ? "configuration: \(configuration)" : "")), \
                mapping: _mapRefinement\(index)) {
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
                // A typed State projection uses the same public field types as the target.
                // Parameterless struct targets already expose initialMachines() and a State factory.
                let direct = refinement.destination == .state
                let configured = !direct || !parameters.isEmpty
                let signature = configured ? ", configuration abstractConfiguration: \(target).Configuration" : ""
                let argument = configured ? ", configuration: abstractConfiguration" : ""
                let abstractState = direct ? "State" : "RefinementState"
                let attempt = !direct && parameters.isEmpty ? "try " : ""
                declarations += try fragments.declarations("""
                private func \(mapping)(_ state: Snapshot\(signature)) throws -> \(target) {
                    \(projections.map { $0 + "\n" }.joined())let abstractState = \(target).\(abstractState)(\(state))
                    return \(attempt)\(target)._machineForRefinement(abstractState\(argument))
                }
                """)
                let input = configured ? "_ configuration: \(target).Configuration" : ""
                let initial = configured ? "configuration: configuration" : ""
                let mapped = configured ? ", configuration: configuration" : ""
                let config = configured ? "\(target).Configuration(\(parameters))" : ""
                checks.append("""
                if checking.contains(.\(property)) {
                    func check(\(input)) throws -> RefinementFailure<Snapshot, Action>? {
                        try graph._checkRefinement(.\(property),
                            initialMachines: \(target).initialMachines(\(initial)),
                            abstractBehavior: .\(refinement.behavior.rawValue)
                        ) { try \(mapping)($0\(mapped)) }
                    }
                    if let failure = try check(\(config)) {
                        failures[.\(property)] = failure
                    }
                }
                """)
            }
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
