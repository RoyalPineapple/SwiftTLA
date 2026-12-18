#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif
import SwiftTLA

/// The state limit when `#check` is not given one. The macro declarations repeat it for their default argument.
/// A public function's default argument may name only a public or `@usableFromInline` value.
@usableFromInline let checkStateLimit = 1_000_000

/// How a child process ends when the model did not trap.
///
/// A pass exits nonzero too. The parent expects `.failure`, which matches every nonzero code and every signal, so
/// Swift Testing never records an issue of its own and the parent turns each outcome into exactly one issue.
enum CheckChildExit: CInt {
    case held = 70
    /// The child wrote what it found between the markers of `ChildOutput`.
    case failed = 71
}

/// Runs the model's whole check, writes its `CheckReport` on standard output and ends the process with the outcome.
/// `#check` calls it inside the first child.
@_documentation(visibility: internal)
public func _runCheckInChild<Machine: StateMachine>(
    named model: String, maximumStates: Int = checkStateLimit, _ initialMachines: @escaping @Sendable () throws -> [Machine]
) -> Never {
    do {
        let full = try WholeModelScenario(name: model, makeInitialMachines: initialMachines)
            .checkReport(maximumStates: maximumStates)
        guard let report = CheckReport(full) else {
            finishChild(.failed, message: "\(model) could not be checked: the search did not count its states.\n"
                + full.description)
        }
        try writeUnbuffered(ReportOutput.text(report), to: 1)
        let verdict = switch report.outcome {
        case .held: finishChild(.held)
        case .stateLimitReached: "\(model) did not finish its check within \(maximumStates) states."
        case .violated, .deadlocked, .undetermined: "\(model) failed its check."
        }
        finishChild(.failed, message: verdict + "\n" + full.description)
    } catch {
        finishChild(.failed, message: "\(model) could not be checked: \(error)")
    }
}

/// Repeats the search and names each piece of the author's code before it runs. `#check` calls it inside a second
/// child, only after the first one died by a signal, so it is written to be plain rather than fast.
@_documentation(visibility: internal)
public func _runTracedCheckInChild<Machine: StateMachine>(
    named model: String, maximumStates: Int = checkStateLimit, _ initialMachines: @escaping @Sendable () throws -> [Machine]
) -> Never {
    do {
        try tracedSearch(maximumStates: maximumStates, initialMachines)
        finishChild(.held)
    } catch {
        finishChild(.failed, message: "\(model) could not be traced: \(error)")
    }
}

/// Every property of the model, every initial state and the model's own deadlock setting, through the scenario entry
/// point the generated scenarios use. Reachability goals are reported but not required.
struct WholeModelScenario<Machine: StateMachine>: ModelValidationScenario {
    typealias Property = Machine.Property

    let name: String
    let makeInitialMachines: @Sendable () throws -> [Machine]

    var displayName: String { name }
    var compilationIdentity: String { "" }
    var behavior: ModelBehavior { .specification }
    var checking: ModelChecks<Property> { ModelChecks(properties: Set(Property.allCases), checkDeadlock: Machine.checksDeadlock) }
    var expectations: [Property: ValidationExpectation] {
        let goals = Set(Machine.reachabilityProperties)
        return Dictionary(uniqueKeysWithValues: Property.allCases.filter { !goals.contains($0) }
            .map { ($0, ValidationExpectation.satisfied) })
    }
    var deadlockExpectation: ValidationExpectation? { Machine.checksDeadlock ? .satisfied : nil }
    /// The generated `initialMachines` enumerates every legal start of the configuration.
    var enumeratesAllInitialStates: Bool { true }
    var formalPropertyNames: [Property: String] { Machine.formalPropertyNames }

    func initialMachines() throws -> [Machine] { try makeInitialMachines() }
}

/// A breadth-first search through the machine's public step API, one action at a time, that writes a `TraceEvent`
/// before each call into the author's code. The checker steps all actions of a state in one generated call, so it has
/// no point between actions where a line could be written; this search makes that point without a hook in the product.
/// It runs the same generated step bodies as the check and evaluates the same predicates, but it decides nothing:
/// its only job is to be the last thing written when the process dies.
private func tracedSearch<Machine: StateMachine>(maximumStates: Int, _ initialMachines: () throws -> [Machine]) throws {
    TraceEvent.initial.write()
    let starts = try initialMachines()
    guard let first = starts.first else { return }
    let invariants = Set(Machine.invariantProperties)
    let goals = Set(Machine.reachabilityProperties)
    var registers = try first.initialCheckingRegisters()
    var ids: [Machine.Snapshot: Int] = [:]
    var queue: [(machine: Machine, id: Int, level: Int)] = []
    func admit(_ machine: Machine, parent: Int?, action: Machine.Action?, level: Int) throws {
        guard ids[machine.snapshot] == nil, ids.count < maximumStates else { return }
        let id = ids.count
        ids[machine.snapshot] = id
        try TraceEvent.state(id: id, parent: parent, action: action.map { String(describing: $0) },
                             description: machine.describeForReport(machine.snapshot)).write()
        queue.append((machine, id, level))
    }
    for start in starts { try admit(start, parent: nil, action: nil, level: 1) }
    var next = 0
    while next < queue.count {
        let (machine, id, level) = queue[next]
        next += 1
        TraceEvent.properties(id: id).write()
        _ = try machine.violatedInvariants(checking: invariants, atLevel: level)
        _ = try machine.matchedReachabilityProperties(checking: goals)
        guard try machine.satisfiesStateConstraint() else { continue }
        for action in try machine.actionCandidates() {
            TraceEvent.step(id: id, action: String(describing: action)).write()
            var context = CheckingContext(registers: registers, observations: nil, level: level)
            var successors: [Machine] = []
            _ = try machine.visitSuccessors(for: action, checking: &context) { successor in
                successors.append(successor)
                return true
            }
            for successor in successors {
                if Machine.hasActionConstraint {
                    TraceEvent.actionConstraint(id: id, action: String(describing: action)).write()
                }
                guard try machine.satisfiesActionConstraint(to: successor, checking: &context) else { continue }
                try admit(successor, parent: id, action: action, level: level + 1)
            }
            registers = context.registers
        }
    }
}

/// Writes the message for the parent and ends the child. The bytes go straight to the file descriptor, unbuffered, so
/// nothing is lost when `exit` runs.
private func finishChild(_ outcome: CheckChildExit, message: String? = nil) -> Never {
    if let message { writeToStandardError(ChildOutput.begin + "\n" + message + "\n" + ChildOutput.end + "\n") }
    exit(outcome.rawValue)
}

/// Writes with `write(2)` and no buffer: a trace line must already be out of the process when the next step traps.
func writeToStandardError(_ text: String) {
    writeUnbuffered(text, to: 2)
}

/// Writes all of `text` to a file descriptor, unbuffered, so nothing waits in a buffer when the process ends.
private func writeUnbuffered(_ text: String, to descriptor: CInt) {
    var bytes = Array(text.utf8)[...]
    while !bytes.isEmpty {
        let written = bytes.withUnsafeBytes { write(descriptor, $0.baseAddress, $0.count) }
        guard written > 0 else { return }
        bytes = bytes.dropFirst(written)
    }
}
