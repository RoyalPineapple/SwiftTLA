import Combine
import SwiftTLA

/// Runs the generated merge for a view.
///
/// The machine holds the algorithm's state. The session keeps only what the platform needs: the
/// task of a run in progress and the steps to show.
@MainActor
public final class MergeSession: ObservableObject {
    public enum Status: Equatable, Sendable {
        /// A machine is loaded and has taken no step.
        case ready
        /// The machine has taken steps with `send` and has not reached the end.
        case stepping
        case running
        /// The algorithm reached its end after this many steps.
        case finished(steps: Int)
        /// The machine keeps the state after its last completed step.
        case stopped(reason: String)
    }

    /// One step taken with `send`.
    public struct Step: Identifiable, Sendable {
        public let id: Int
        public let action: SortedMerge.Action
        public let state: SortedMerge.State
        /// The control location after the step: the one action that can run next.
        public let next: SortedMerge.Action?
    }

    private struct Completed: Sendable {
        let machine: SortedMerge.Machine
        let status: Status
    }

    @Published public private(set) var machine: SortedMerge.Machine?
    @Published public private(set) var status: Status?
    @Published public private(set) var steps: [Step] = []
    private var running: Task<Completed, Never>?

    public init() {}

    /// The lengths the app's Random Lists menu offers for each input. The longest is the largest machine the app builds
    /// without typing, and `LiveConfigurationSessionTests` runs it.
    public nonisolated static let randomListLengths = [8, 1_000, 200_000]

    /// One sorted input of `count` values for the Random Lists menu. Values repeat.
    public nonisolated static func randomList(count: Int, using generator: inout some RandomNumberGenerator) -> [Int] {
        (0..<count).map { _ in Int.random(in: 0...(2 * count), using: &generator) }.sorted()
    }

    /// The control location of the loaded machine: the one action that can run next.
    public var location: SortedMerge.Action? {
        guard let machine, let enabled = try? machine.enabledActions() else { return nil }
        return enabled.first
    }

    /// Builds a new machine from the two lists and discards a run in progress.
    public func load(left: [Int], right: [Int]) {
        running?.cancel()
        running = nil
        steps = []
        do {
            let loaded = try SortedMerge.Machine.makeMachine(configuration: .init(left: left, right: right))
            machine = loaded
            status = try loaded.assumptionsHold()
                ? .ready
                : .stopped(reason: "An input is not in ascending order. The model assumes sorted inputs.")
        } catch {
            machine = nil
            status = .stopped(reason: Self.describe(error))
        }
    }

    /// Takes the one possible step with `send`, the call the model checker explores.
    public func step() {
        guard var current = machine, status == .ready || status == .stepping else { return }
        do {
            guard let action = try current.enabledActions().first else {
                status = .stopped(reason: "No step is possible here.")
                return
            }
            try current.send(action)
            let next = try current.enabledActions().first
            steps.append(Step(id: steps.count + 1, action: action, state: current.state, next: next))
            machine = current
            status = next == .Terminating ? .finished(steps: steps.count) : .stepping
        } catch {
            status = .stopped(reason: Self.describe(error))
        }
    }

    /// Runs the loaded machine to its end with `runToCompletion`, off the main actor.
    /// `cancel()` stops the run at its next cancellation check.
    public func run() async {
        guard let start = machine, status == .ready || status == .stepping else { return }
        let taken = steps.count
        let limit = start.configuration.stepBound
        let task = Task.detached(priority: .userInitiated) {
            MergeSession.complete(start, maximumSteps: limit, after: taken)
        }
        running = task
        status = .running
        let completed = await task.value
        // A later `load` replaced this run.
        guard running == task else { return }
        running = nil
        machine = completed.machine
        status = completed.status
    }

    public func cancel() {
        running?.cancel()
    }

    private nonisolated static func complete(
        _ start: SortedMerge.Machine, maximumSteps: Int, after taken: Int
    ) -> Completed {
        var machine = start
        do {
            let steps = try machine.runToCompletion(maximumSteps: maximumSteps)
            return Completed(machine: machine, status: .finished(steps: taken + steps))
        } catch {
            // The machine holds the state after its last completed step.
            return Completed(machine: machine, status: .stopped(reason: describe(error)))
        }
    }

    private nonisolated static func describe(_ error: any Error) -> String {
        if error is CancellationError { return "Cancelled." }
        guard let stop = error as? RunToCompletionError else { return String(describing: error) }
        switch stop {
        case .stepLimitExceeded(let limit, let location):
            return "Stopped at \(location): the limit of \(limit) steps was reached."
        case .deadlock(let location):
            return "No step is possible at \(location)."
        case .ambiguousStep(let location, _):
            return "More than one step is possible at \(location)."
        }
    }
}
