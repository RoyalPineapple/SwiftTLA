package struct VariableID: Hashable, Sendable {
    package let ordinal: Int
    package init(ordinal: Int) { self.ordinal = ordinal }
}

package struct BinderID: Hashable, Sendable {
    package let ordinal: Int
    // Only assignment definitions can retain a target displaced from their terminal frame.
    package let displacedAssignmentTarget: VariableID?

    package init(ordinal: Int, displacedAssignmentTarget: VariableID? = nil) {
        self.ordinal = ordinal
        self.displacedAssignmentTarget = displacedAssignmentTarget
    }

    package static func == (lhs: Self, rhs: Self) -> Bool { lhs.ordinal == rhs.ordinal }
    package func hash(into hasher: inout Hasher) { hasher.combine(ordinal) }
}

package struct CheckingRegisterID: Hashable, Sendable {
    package let ordinal: Int
    package init(ordinal: Int) { self.ordinal = ordinal }
}

package struct CompiledCheckingRegisterLayout: Hashable, Sendable {
    package let id: CheckingRegisterID
    package let reference: CheckingRegisterReference
    package let swiftType: String
    package init(id: CheckingRegisterID, reference: CheckingRegisterReference, swiftType: String) { self.id = id; self.reference = reference; self.swiftType = swiftType }

}

package struct CompiledParameterLayout: Hashable, Sendable {
    package let binder: BinderID
    package let reference: ParameterReference
    package let swiftType: String
    package init(binder: BinderID, reference: ParameterReference, swiftType: String) { self.binder = binder; self.reference = reference; self.swiftType = swiftType }

}

package struct ActionID: Hashable, Sendable {
    package let ordinal: Int
    package init(ordinal: Int) { self.ordinal = ordinal }
}

package struct PropertyID: Hashable, Sendable {
    package let ordinal: Int
    package init(ordinal: Int) { self.ordinal = ordinal }
}

package struct ControlLocationID: Hashable, Sendable {
    package let ordinal: Int
    package init(ordinal: Int) { self.ordinal = ordinal }
}

package struct OperatorID: Hashable, Sendable {
    package let ordinal: Int
    package init(ordinal: Int) { self.ordinal = ordinal }
}

package struct ProcedureID: Hashable, Sendable {
    package let ordinal: Int
    package init(ordinal: Int) { self.ordinal = ordinal }
}

package struct ModuleInstanceID: Hashable, Sendable {
    package let ordinal: Int
    package init(ordinal: Int) { self.ordinal = ordinal }
}

package enum ControlOwner: Hashable, Sendable {
    case sequential(algorithm: String)
    case process(algorithm: String, ordinal: Int, typeName: String)
    case procedure(algorithm: String, name: String)
    case generated(algorithm: String, purpose: String)

    package var canonicalEncoding: String {
        switch self {
        case .sequential(let algorithm):
            return "sequential:\(algorithm)"
        case .process(let algorithm, let ordinal, let typeName):
            return "process:\(algorithm):\(ordinal):\(typeName)"
        case .procedure(let algorithm, let name):
            return "procedure:\(algorithm):\(name)"
        case .generated(let algorithm, let purpose):
            return "generated:\(algorithm):\(purpose)"
        }
    }
}

public struct ControlLocationReference: Hashable, Sendable {
    package let owner: ControlOwner?
    package let sourceName: String

    package var declarationIdentity: (owner: ControlOwner?, sourceName: String) {
        (owner, sourceName)
    }

    package static let done = Self(CompilerControlSymbol.done.rawValue)

    package init(_ sourceName: String) {
        self.owner = nil
        self.sourceName = sourceName
    }

    package init(owner: ControlOwner, sourceName: String) {
        self.owner = owner
        self.sourceName = sourceName
    }
}

extension ControlOwner {
    package var description: ControlOwnerDescription {
        switch self {
        case .sequential(let algorithm):
            return .sequential(algorithm: algorithm)
        case .process(let algorithm, let ordinal, let typeName):
            return .process(
                algorithm: algorithm,
                declarationOrder: ordinal,
                typeName: typeName
            )
        case .procedure(let algorithm, let name):
            return .procedure(algorithm: algorithm, name: name)
        case .generated(let algorithm, let purpose):
            return .generated(algorithm: algorithm, purpose: purpose)
        }
    }
}
