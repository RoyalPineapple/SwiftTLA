import SwiftTLA

extension SwiftEmitter {
    /// A snapshot whose generated fields are copied by a refinement. Use the same names
    /// and types on both sides. A process location is carried by label, never by ordinal.
    struct RefinementStorage {
        let snapshot: String
        let factory: String
    }

    func refinementStorage(parameters: String, arguments: String) throws -> RefinementStorage? {
        let fields = model.carriedFields
        guard !fields.isEmpty else { return nil }
        let sorted = fields.sorted { $0.declaration.name < $1.declaration.name }
        let labels = GeneratedMachineAPI.generatedIdentifiers(sorted.map { "stored_" + $0.declaration.name }, fallback: "slot")
        var types = ["identity: ()"]
        var values = ["identity: ()"]
        var assignments: [VariableID: String] = [:]
        for (field, label) in zip(sorted, labels) {
            let name = slotName(field.id)
            let storage = "carried." + label
            if case .position(let ordinal)? = model.field(of: field.id).flatMap({ processFields[$0] }) {
                // A position is carried by its label, the raw value of the author's `Position`.
                let decode = positionDecoder(of: ordinal)
                if authoredProcesses[ordinal].family != nil {
                    types.append("\(label): [\(try familyType(of: ordinal)): \(nativeStringType)]")
                    values.append("\(label): SwiftTLA._refinementFunction(\(name), key: { $0 }, value: { $0.rawValue })")
                    assignments[field.id] = "try SwiftTLA._refinementFunction(\(storage), key: { $0 }, value: \(decode))"
                } else {
                    types.append("\(label): \(nativeStringType)")
                    values.append("\(label): \(name).rawValue")
                    assignments[field.id] = "try (\(decode))(\(storage))"
                }
            } else {
                guard let hidden = hiddenField(of: field) else { throw unsupported("a carried field the machine does not keep") }
                let spelling = try self.type(of: hidden)
                types.append("\(label): \(spelling)")
                values.append("\(label): \(name)")
                assignments[field.id] = storage
            }
        }
        // The machine's `_binding` takes its hidden fields in `hiddenFields` order.
        let order = hiddenFields
        let stored = fields.sorted { field, other in
            (hiddenField(of: field).flatMap(order.firstIndex) ?? .max) < (hiddenField(of: other).flatMap(order.firstIndex) ?? .max)
        }.map { "\(slotName($0.id)): \(assignments[$0.id]!)" }.joined(separator: ", ")
        return RefinementStorage(snapshot: """
            typealias _Carried = (\(types.joined(separator: ", ")))
            var _swiftTLACarried: _Carried {
                (\(values.joined(separator: ", ")))
            }
            """, factory: """
            static func _machineForRefinement(_ state: Self, carrying carried: _Carried\(parameters)) throws -> Self {
                return \(bindingControls("state", ", " + stored))
            }
            """)
    }
}
