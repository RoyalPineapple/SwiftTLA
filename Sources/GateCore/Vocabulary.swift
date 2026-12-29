import SwiftSyntax

/// The one list of marks and model words the reader knows.
enum Vocabulary {
    static let library = "TLALibrary"
    static let shared = "TLAShared"
    static let model = "TLAModel"
    static let action = "Action"
    static let invariant = Gate.CheckingRole.invariant.rawValue
    static let constraint = Gate.CheckingRole.constraint.rawValue
    static let actionConstraint = Gate.CheckingRole.actionConstraint.rawValue
    static let reachable = Gate.CheckingRole.reachable.rawValue
    static let assumption = Gate.CheckingRole.assumption.rawValue
    static let temporal = Gate.CheckingRole.temporal.rawValue
    static let refinement = "Refinement"
    static let domain = "In"
    static let stateView = Gate.CheckingRole.stateView.rawValue
    static let symmetry = Gate.CheckingRole.symmetry.rawValue
    static let fairness = Gate.CheckingRole.fairness.rawValue
    static let fair = "Fair"
    static let unfair = "Unfair"
    static let process = "Process"
    static let step = "Step"
    static let rename = "TLAName"
    static let when = "when"
    static let oneOf = "oneOf"
    static let anyOf = "anyOf"
    static let choose = "choose"
    static let owned = "Owned"
    static let linked = "Linked"
    /// `@Service var payments: any PaymentProcessor`: something outside the model that its processes call. Not state.
    static let service = "Service"
    static let outputs = "Outputs"
}

extension Gate {
    /// The names `@TLAModel` declares in a system. A member's type with one of them would be hidden by it.
    package static let systemTypes: Set<String> = [
        "Action", "Property", "Model", "Interleaving", "_SwiftTLASystem", "SystemActions", "Delivery",
        "Configuration"
    ]

    /// The read-only properties `@TLAModel` gives a model with members for its claims: the messages waiting on its own
    /// wires, and whether it is idle.
    package static let systemObservations: Set<String> = ["pendingDeliveries", "isIdle"]

    package static let systemMembers = systemTypes.union(systemObservations).union(["outputs", "position", "positions", "isEnabled"])
}

extension AttributeListSyntax {
    func attribute(_ name: String) -> AttributeSyntax? {
        for element in self {
            if let attribute = element.as(AttributeSyntax.self), attributeName(attribute) == name { return attribute }
        }
        return nil
    }

    func has(_ name: String) -> Bool { attribute(name) != nil }

    /// The names of the marks that are not in `known`.
    func unknown(besides known: [String]) -> [AttributeSyntax] {
        compactMap { $0.as(AttributeSyntax.self) }.filter { !known.contains(attributeName($0) ?? $0.attributeName.trimmedDescription) }
    }
}

extension AttributeSyntax {
    var argumentList: LabeledExprListSyntax? {
        if case .argumentList(let list) = arguments { list } else { nil }
    }
}
