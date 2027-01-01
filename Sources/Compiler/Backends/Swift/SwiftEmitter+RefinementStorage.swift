import SwiftTLA

extension SwiftEmitter {
    /// A snapshot whose generated fields are copied by a refinement. Use the same names
    /// and types on both sides. A process location is carried by label, never by ordinal.
    struct RefinementStorage {
        let snapshot: String
        let factory: String
    }

    func refinementStorage(parameters: String, arguments: String) throws -> RefinementStorage? {
        guard model.carriesStorage else { return nil }
        var types = ["identity: ()"]
        var values = ["identity: ()"]
        var assignments: [String] = []
        for field in hiddenFields {
            let name = slot(of: field)
            let label = "stored" + name
            let storage = "carried." + label
            if case .process(let id) = field, case .position(let ordinal)? = processFields[id] {
                // A position is carried by its label, the raw value of the author's `Position`.
                let decode = positionDecoder(of: ordinal)
                if authoredProcesses[ordinal].family != nil {
                    types.append("\(label): [\(try familyType(of: ordinal)): \(nativeStringType)]")
                    values.append("\(label): SwiftTLA._refinementFunction(\(name), key: { $0 }, value: { $0.rawValue })")
                    assignments.append("\(name): try SwiftTLA._refinementFunction(\(storage), key: { $0 }, value: \(decode))")
                } else {
                    types.append("\(label): \(nativeStringType)")
                    values.append("\(label): \(name).rawValue")
                    assignments.append("\(name): try (\(decode))(\(storage))")
                }
            } else {
                types.append("\(label): \(try type(of: field))")
                values.append("\(label): \(name)")
                assignments.append("\(name): \(storage)")
            }
        }
        let stored = assignments.joined(separator: ", ")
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
