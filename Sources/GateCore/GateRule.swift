/// A rule the gate enforces, by the stable id the macro, the build plugin and tests all use.
package enum GateRule: String, Sendable, CaseIterable {
    /// A refusal not yet given a rule of its own. Removed when the last one moves.
    case unsorted = "model-body"

    // What an author may write in a model (`Gate+Authoring.swift`).
    case oldWord = "renamed-model-word"
    case mutatingAccess = "mutating-method-access"
    case settableState = "settable-state"
    case staticStoredVar = "static-stored-var"
    case sharedPropertyName = "shared-property-name"
    case referenceState = "reference-type-state"
    case nestedReferenceType = "nested-reference-type"
    case processAccess = "process-access"
    case procedure = "process-procedure"
    case outputBetweenSteps = "output-between-steps"
    case actionCallsAction = "action-calls-action"
    case unsafeConstruct = "unsafe-construct"
    case hiddenInput = "hidden-input"
    case openDeclaration = "open-declaration"
    case unorderedIteration = "unordered-iteration"
    case unmarkedStep = "unmarked-step"
    case stepPlacement = "step-placement"
    case unawaitedStep = "unawaited-step"
    case stepCall = "step-call"
    case startingValuePlacement = "starting-value-placement"
    case assertionSite = "assertion-site"
}

extension Refusal {
    /// What a refusal says, with the names it needs. Each sentence is written once, here.
    enum Reason: Sendable, Equatable {
        case unsorted(String)

        var rule: GateRule {
            switch self {
            case .unsorted: .unsorted
            }
        }

        var message: String {
            switch self {
            case .unsorted(let text): text
            }
        }
    }
}
