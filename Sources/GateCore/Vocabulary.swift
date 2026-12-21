import SwiftSyntax

/// The one list of marks and model words the reader knows.
enum Vocabulary {
    static let library = "TLALibrary"
    static let shared = "TLAShared"
    static let model = "TLAModel"
    static let action = "Action"
    static let invariant = "Invariant"
    static let constraint = "Constraint"
    static let actionConstraint = "ActionConstraint"
    static let reachable = "Reachable"
    static let assumption = "Assumption"
    static let temporal = "Temporal"
    static let refinement = "Refinement"
    static let domain = "In"
    static let stateView = "StateView"
    static let symmetry = "Symmetry"
    static let fairness = "Fairness"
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
    static let outputs = "Outputs"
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
