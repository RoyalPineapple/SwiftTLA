extension SafetyCounterexample: CustomDebugStringConvertible {
    /// A bounded summary of the original checking evidence for explicit Swift reflection.
    public var debugDescription: String {
        "Safety counterexample (transitions=\(transitions.count), snapshots=\(trace.count), "
            + "violations=\(violations.count), arrival=\(admission.reportDescription))"
    }
}

extension NativeCounterexampleAdmission {
    package var reportDescription: String {
        switch self {
        case .admitted: "admitted snapshot"
        case .excludedByActionConstraint: "excluded by action constraint"
        case .excludedByStateConstraint: "excluded by state constraint"
        case .unclassified: "unclassified by traversal"
        }
    }
}
