import SwiftSyntax
import SwiftTLA

extension SwiftEmitter {
    func parameterlessRefinementTarget() throws -> [DeclSyntax] {
        let hidden = program.layout.variables.filter { !$0.exposesPublicState }
        if hidden.isEmpty {
            return try nativeDeclarations("public typealias Configuration = SwiftTLA.EmptyModelConfiguration")
        }
        guard hidden.count == 1, let pc = hidden.first, pc.declaration.origin == .programCounter,
              case .dictionary(let processType, .controlLocation) = program.variableTypes[pc.id] else {
            throw unsupported("refinement target requires a mapping for every hidden variable")
        }
        let locations = program.layout.controlLocations.map {
            "case \(String(reflecting: $0.formalName)): return .location\($0.id.ordinal)"
        }
        // A returned Swift process stands at Position.finished. Its PlusCal location
        // is the generated Done label, which need not have that Swift spelling.
        let done = model.finishedLocations.first.flatMap { $0 }
        let finished = done.map { "if $0 == .finished { return _ControlLocation.location\($0.id.ordinal) }" } ?? ""
        return try nativeDeclarations("""
        public typealias Configuration = SwiftTLA.EmptyModelConfiguration
        private static func _location(_ label: \(nativeStringType)) throws -> _ControlLocation {
            switch label {
            \(locations.joined(separator: "\n"))
            default: throw SwiftTLA.TLAStateProjectionDiagnostic.invalidValue(path: \(String(reflecting: pc.formalName)))
            }
        }
        static func _machineForRefinement(_ state: Self, position: [\(try swiftType(processType)): Position]) throws -> Self {
            let places = try position.mapValues {
                \(finished)
                return try _location($0.rawValue)
            }
            return Self._binding(_value: state, \(variable(pc.id)): places)
        }
        """)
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
        var checks: [String] = []
        for refinement in program.generatedRefinements {
            let property = propertyCases[refinement.id]!
            let storage = model.carriesStorage ? "{ (source: Self) in source._swiftTLACarried }" : "{ (_: Self) in () }"
            // The author's getter builds the target: call it on each state instead of compiling its body again.
            if let getter = model.surface.refinementGetters[refinement.name],
               !refinement.state.contains(where: { $0.projected || $0.fieldName == "position" }) {
                checks.append("""
                if checking.contains(.\(property)) {
                    try \(refinement.target)._swiftTLAProjectAuthored(\(storage), { (state: Self) in state.\(getter) }, from: self,
                        { initial, mapping in
                            try visitor.visit(.\(property), initialMachines: initial,
                                abstractBehavior: .\(refinement.behavior.rawValue), mapping: mapping)
                        })
                }
                """)
                continue
            }
            let inputs = try refinement.state.map { binding in
                let value = try generatedRefinementValue(binding, state: "state.")
                return "\(binding.fieldName): { state in \(value) }"
            }.joined(separator: ", ")
            let arguments = inputs.isEmpty ? "" : ", " + inputs
            // A trailing closure can bind to an omitted field. Keep the checker inside the
            // argument list so Swift diagnoses the missing field by its label.
            checks.append("""
            if checking.contains(.\(property)) {
                try \(refinement.target)._swiftTLAProject(\(storage)\(arguments), { initial, mapping in
                    try visitor.visit(.\(property), initialMachines: initial,
                        abstractBehavior: .\(refinement.behavior.rawValue), mapping: mapping)
                })
            }
            """)
        }
        let body = checks.joined(separator: "\n")
        let set = swiftCollectionName("Set")
        let checking = "checking: \(set)<Property> = \(set)(Property.allCases)"
        return try fragments.declarations("""
        public static var refinementProperties: [Property] {
            [\(try program.generatedRefinements.map { ".\(try propertyCase($0.id))" }.joined(separator: ", "))]
        }
        public func _visitRefinements(\(checking), _ visitor: some SwiftTLA._RefinementVisitor<Self>) throws {
            \(body)
        }
        """)
    }
}
