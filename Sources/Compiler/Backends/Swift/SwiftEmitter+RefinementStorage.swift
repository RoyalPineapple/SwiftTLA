import SwiftTLA

extension SwiftEmitter {
    /// A snapshot whose generated fields are copied by a refinement. Use the same names
    /// and types on both sides. A process location is carried by label, never by ordinal.
    struct RefinementStorage {
        let snapshot: String
        let factory: String
    }

    func refinementStorage(_ fields: [CompiledVariableLayout], parameters: String, arguments: String) throws -> RefinementStorage? {
        guard !fields.isEmpty, model.surface.authoredStruct != nil, !model.surface.isOwnPart else { return nil }
        let sorted = fields.sorted { $0.declaration.name < $1.declaration.name }
        let labels = GeneratedMachineAPI.generatedIdentifiers(sorted.map { "stored_" + $0.declaration.name }, fallback: "slot")
        var types = ["identity: ()"]
        var values = ["identity: ()"]
        var assignments: [VariableID: String] = [:]
        var encode = "", decode = ""
        for (field, label) in zip(sorted, labels) {
            let name = variable(field.id)
            let storage = "carried." + label
            let type = program.variableTypes[field.id]!
            if field.declaration.origin == .programCounter {
                let locations = program.layout.controlLocations
                let names = locations.map { "case .location\($0.id.ordinal): return \(String(reflecting: $0.formalName))" }
                let cases = locations.map { "case \(String(reflecting: $0.formalName)): return .location\($0.id.ordinal)" }
                encode = """
                func label(_ value: _ControlLocation) -> \(nativeStringType) {
                    switch value {
                    \(names.joined(separator: "\n"))
                    }
                }
                """
                decode = """
                func location(_ label: \(nativeStringType)) throws -> _ControlLocation {
                    switch label {
                    \(cases.joined(separator: "\n"))
                    default: throw SwiftTLA.TLAStateProjectionDiagnostic.invalidValue(path: "position")
                    }
                }
                """
                if case .dictionary(let key, _) = type {
                    types.append("\(label): [\(try swiftType(key)): \(nativeStringType)]")
                    values.append("\(label): SwiftTLA._refinementFunction(\(name), key: { $0 }, value: label)")
                    assignments[field.id] = "try SwiftTLA._refinementFunction(\(storage), key: { $0 }, value: location)"
                } else {
                    types.append("\(label): \(nativeStringType)")
                    values.append("\(label): label(\(name))")
                    assignments[field.id] = "try location(\(storage))"
                }
            } else if field.declaration.origin == .procedureStack,
                      let stack = try carriedStack(type, source: name, stored: storage) {
                types.append("\(label): \(stack.type)")
                values.append("\(label): \(stack.value)")
                assignments[field.id] = stack.assignment
            } else {
                let spelling = field.declaration.name == TransitionEffectCall.root
                    ? "[SwiftTLA.TransitionEffectObservation]" : try swiftType(type)
                types.append("\(label): \(spelling)")
                values.append("\(label): \(name)")
                assignments[field.id] = storage
            }
        }
        let stored = fields.map { "\(variable($0.id)): \(assignments[$0.id]!)" }.joined(separator: ", ")
        return RefinementStorage(snapshot: """
            typealias _Carried = (\(types.joined(separator: ", ")))
            var _swiftTLACarried: _Carried {
                \(encode)
                return (\(values.joined(separator: ", ")))
            }
            """, factory: """
            static func _machineForRefinement(_ state: State, carrying carried: Snapshot._Carried\(parameters)) throws -> Self {
                \(decode)
                return Self(execution: Snapshot(state: state, \(stored))\(arguments))
            }
            """)
    }

    /// Each machine declares its own call frame. Carry its fields in a named tuple and
    /// rebuild the target's record, translating each return address just like the current step.
    private func carriedStack(_ type: CompiledValueType, source: String, stored: String) throws
        -> (type: String, value: String, assignment: String)? {
        if case .dictionary(let key, let value) = type,
           let stack = try carriedStack(value, source: "stack", stored: "stack") {
            return ("[\(try swiftType(key)): \(stack.type)]",
                "SwiftTLA._refinementFunction(\(source), key: { $0 }, value: { stack in \(stack.value) })",
                "try SwiftTLA._refinementFunction(\(stored), key: { $0 }, value: { stack in \(stack.assignment) })")
        }
        guard case .array(let frame) = type, case .record(let fields) = frame,
              fields.contains(where: { $0.type == .controlLocation }) else { return nil }
        let labels = GeneratedMachineAPI.generatedIdentifiers(fields.map { "saved_" + $0.name }, fallback: "field")
        var types: [String] = [], values: [String] = [], arguments: [String] = []
        for (index, field) in fields.enumerated() {
            let input = "frame." + fieldName(frame, index: index)
            let saved = "frame." + labels[index]
            let location = field.type == .controlLocation
            let spelling = location ? nativeStringType : try swiftType(field.type)
            types.append(labels[index] + ": " + spelling)
            values.append(labels[index] + ": " + (location ? "label(\(input))" : input))
            arguments.append(field.name + ": " + (location ? "try location(\(saved))" : saved))
        }
        return ("[(\(types.joined(separator: ", ")))]",
            "\(source).map { frame in (\(values.joined(separator: ", "))) }",
            "try \(stored).map { frame in \(try swiftType(frame))(\(arguments.joined(separator: ", "))) }")
    }
}
