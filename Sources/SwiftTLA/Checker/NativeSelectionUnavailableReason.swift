/// Why a selected requirement has no observed verdict.
public enum NativeSelectionUnavailableReason: Equatable, Sendable {
    case stateLimit
    case stoppedOnCounterexample
    case fingerprintOmittedSnapshots
    case temporal(TemporalDiagnosticReason)
    case refinement(NativeRefinementUnavailableReason)
    /// Traversal finished without an observation for this requirement.
    case missingObservation
}

extension CheckReport.Coverage {
    /// Nil for a property that has an observed verdict or was omitted.
    public func unavailabilityReason(for property: Machine.Property) -> NativeSelectionUnavailableReason? {
        reason(for: propertyResults[property])
    }

    /// Nil if deadlock checking was omitted or has an observed verdict.
    public var deadlockUnavailabilityReason: NativeSelectionUnavailableReason? { reason(for: deadlockResult) }

    /// Nil if the postcondition was omitted or has an observed verdict.
    public var postconditionUnavailabilityReason: NativeSelectionUnavailableReason? { reason(for: postconditionResult?.result) }

    private func reason(for result: CheckReport<Machine>.SelectionResult?) -> NativeSelectionUnavailableReason? {
        guard let result, result.observed == nil else { return nil }
        if let temporal = result.temporalReason { return .temporal(temporal) }
        if let refinement = result.refinementUnavailableReason { return .refinement(refinement) }
        return switch stopReason {
        case .stateLimit: .stateLimit
        case .counterexample: .stoppedOnCounterexample
        case .exhausted: context.traversal?.fingerprintOmittedSnapshots == true ? .fingerprintOmittedSnapshots : .missingObservation
        }
    }
}
