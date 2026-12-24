/// Why a generated machine stopped before its algorithm terminated.
///
/// The machine keeps the state after its last completed step. No step is half applied.
public enum RunToCompletionError: Error, Equatable, Sendable {
    /// More than one step is possible at `location` in a run the checker takes, where no step picks. `enabledActions`
    /// names the actions that have a successor there. An application's run picks one instead.
    case ambiguousStep(location: String, enabledActions: [String])
    /// No step is possible at `location`, and the algorithm has not terminated.
    case deadlock(location: String)
    /// The algorithm took `limit` steps and is at `location`, not at its end.
    case stepLimitExceeded(limit: Int, location: String)
}

/// Support for the generated `runToCompletion(maximumSteps:)`.
@_documentation(visibility: internal)
public enum _RunToCompletion {
    /// The run reads its cancellation, the task's or its preparation lane's, once in this many steps, starting with the first.
    public static let cancellationInterval = 1024

    /// Decides whether the run may take step number `steps` (counted from zero) at `location`.
    @inlinable
    public static func admit(_ steps: Int, limit: Int, at location: String) throws {
        try admission(steps, limit: limit, at: location)
    }

    @usableFromInline
    static func admission(_ steps: Int, limit: Int, at location: String) throws {
        let cancelled = LiveExecution.cancellationDue(steps: steps, interval: cancellationInterval) && LaneCancellation.isCancelled
        switch LiveExecution.stepAdmission(steps: steps, limit: limit, cancelled: cancelled) {
        case .admit: break
        case .cancelled: throw CancellationError()
        case .limit: throw RunToCompletionError.stepLimitExceeded(limit: limit, location: location)
        }
    }

    /// Takes one step of the author's method on the author's struct that the run holds, in place.
    ///
    /// The compiler sends a step here only when every point at which the step can refuse or throw comes before the
    /// step's first write, and the step makes no choice. So a step that refuses or throws has changed nothing, and a
    /// step that returns has one outcome. A refusal is the deadlock it is for `send`; any other error is rethrown.
    @inlinable
    public static func takeInPlace(at location: String, _ step: () throws -> Void) throws {
        do {
            try step()
        } catch is Refused {
            throw RunToCompletionError.deadlock(location: location)
        }
    }
}

/// Takes a member's process turn on the author's struct in place, for `SystemMemberMachine._systemTakeInPlace`: true
/// when it ran, false when it refused. The compiler sends a turn here only when every refusal and throw comes before the
/// turn's first write, so a refused turn has changed nothing. Any other error is rethrown.
@_documentation(visibility: internal)
@inlinable
public func _takeMemberTurnInPlace(_ step: () throws -> Void) throws -> Bool {
    do {
        try step()
        return true
    } catch let error where _isRefusal(error) {
        return false
    }
}
