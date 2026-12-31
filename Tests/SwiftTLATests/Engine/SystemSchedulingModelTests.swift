import Foundation
@_spi(Checking) import SwiftTLA
import SwiftTLAMacros
@testable import SwiftTLAEngineModels
import Testing
import UpstreamParity

/// The decisions of a system of wired models: only an enabled inside step is picked, the system is quiet exactly when
/// no inside step is enabled, a queue keeps its order and its capacity, a message leaves only when its receiver takes
/// it, an inside step sends only what the capacity admits, and an inside step that stays
/// enabled runs. Every action is taken and every outcome is reached, so the claims are not vacuous. With no wire and
/// only process steps, the model is the fair scheduler alone.
struct SystemSchedulingModelTests {
    private typealias Machine = SystemScheduling
    private typealias Configuration = SystemScheduling.Configuration

    /// One wire from box 1 to box 2, and one process step.
    private static func wireAndProcess(oldestFirst: Bool) -> Configuration {
        .init(boxes: 2, senders: [1], receivers: [2], processes: 1, capacities: [2],
              oldestFirst: oldestFirst)
    }

    /// Two boxes and two wires between them, one each way, each with its own capacity.
    private static func twoWires(capacities: [Int] = [2, 2], processes: Int = 0,
                                 oldestFirst: Bool = false) -> Configuration {
        .init(boxes: 2, senders: [1, 2], receivers: [2, 1], processes: processes, capacities: capacities,
              oldestFirst: oldestFirst)
    }

    /// One box with `count` process steps and no wire: the fair scheduler alone.
    private static func processesOnly(_ count: Int, oldestFirst: Bool) -> Configuration {
        .init(boxes: 1, senders: [], receivers: [], processes: count, capacities: [],
              oldestFirst: oldestFirst)
    }

    private static func scenario(_ name: String, _ configuration: Configuration) -> CheckRequest<Machine> {
        .init(name, configuration: configuration, checking: Set(Machine.Property.allCases), deadlock: nil)
    }

    private static func exhausted(_ scenario: CheckRequest<Machine>) throws -> ReachabilityGraph<Machine>? {
        let report = try scenario.checkReport(maximumStates: 200_000)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("exploration did not finish without a finding:\n\(report)")
            return nil
        }
        #expect(graph.temporalResults[.enabledStepRuns]?.status == .satisfied)
        return graph
    }

    /// The kind of each action taken somewhere in `graph`.
    private static func actionKinds(_ graph: ReachabilityGraph<Machine>) -> Set<String> {
        Set(graph.transitions.values.flatMap { edges in
            edges.map { edge -> String in
                switch edge.action {
                case .input: "input"
                case .accept: "accept"
                case .refuse: "refuse"
                case .routeReturn: "routeReturn"
                case .answer: "answer"
                case .enable: "enable"
                case .disable: "disable"
                case .pick: "pick"
                }
            }
        })
    }

    @Test("With wires, every reachable state keeps the claims and every decision is taken")
    func wiresKeepTheClaims() throws {
        let configuration = Self.twoWires()
        guard let graph = try Self.exhausted(Self.scenario("Wires", configuration)) else { return }
        let states = graph.transitions.keys
        #expect(Self.actionKinds(graph) == ["input", "accept", "refuse", "routeReturn", "answer", "pick"])
        // A queue fills to its capacity and a message is delivered.
        #expect(states.contains { state in (0..<2).contains { state.length[$0] == configuration.capacities[$0] } })
        #expect(states.contains { $0.outcome == .delivered })
        // The system is quiet with a message waiting that its receiver refuses: `NoUnacceptedMessage` fails there.
        #expect(states.contains { state in
            Self.next(state, configuration) == 0
                && (1...2).contains { SystemScheduling.isUnaccepted(queued: state.length[$0 - 1], accepted: state.accepting.contains($0)) }
        })
        // A receiver takes the message, but its reply would overfill a queue that holds a message: the delivery waits.
        #expect(states.contains { state in
            (1...2).contains { wire in
                let reply = state.replies[wire - 1]
                return state.length[wire - 1] > 0 && state.accepting.contains(wire) && reply != 0
                    && state.length[reply - 1] == configuration.capacities[reply - 1]
                    && !Self.enabled(state, configuration).contains(wire)
            }
        })
        print("SystemScheduling: two wires, \(graph.transitions.count) states")
    }

    private static func enabled(_ state: SystemScheduling, _ configuration: Configuration) -> [Int] {
        SystemScheduling.enabledSteps(length: state.length, accepting: state.accepting, replies: state.replies,
                                      ready: state.ready, processes: configuration.processes,
                                      capacities: configuration.capacities)
    }

    private static func next(_ state: SystemScheduling, _ configuration: Configuration) -> Int {
        SystemScheduling.nextToRun(order: state.order, enabled: enabled(state, configuration),
                                   oldestFirst: configuration.oldestFirst)
    }

    @Test("Wires and a process step share one scheduler, under either rule", arguments: [false, true])
    func wiresAndAProcessShareTheScheduler(oldestFirst: Bool) throws {
        let configuration = Self.wireAndProcess(oldestFirst: oldestFirst)
        guard let graph = try Self.exhausted(Self.scenario("WireAndProcess", configuration)) else { return }
        let states = graph.transitions.keys
        // The wire's receiver sends on no wire of its own; the process step sends on the wire, so `answer` is taken.
        #expect(Self.actionKinds(graph) == ["input", "accept", "refuse", "routeReturn", "answer", "enable", "disable", "pick"])
        #expect(states.contains { $0.outcome == .processTurn })
        #expect(states.contains { $0.outcome == .delivered })
        // Both steps are enabled at once somewhere: the scheduler chooses between a delivery and a process.
        #expect(states.contains { Self.enabled($0, configuration) == [1, 2] })
    }

    @Test("A process step sends on a wire under the capacity rule an outside input obeys", arguments: [false, true])
    func processStepSendsUnderTheCapacityRule(oldestFirst: Bool) throws {
        let configuration = Self.wireAndProcess(oldestFirst: oldestFirst)
        guard let graph = try Self.exhausted(Self.scenario("ProcessSends", configuration)) else { return }
        let states = graph.transitions.keys
        // A process step put a message on the wire.
        #expect(states.contains { $0.outcome == .processTurn && $0.ranSent == 1 })
        // The wire's queue is full, and a process step that can run and sends on it waits: it is not enabled.
        #expect(states.contains { state in
            state.ready.contains(2) && state.replies[1] == 1 && state.length[0] == configuration.capacities[0]
                && !Self.enabled(state, configuration).contains(2)
        })
        // A process step that sends nothing runs on a full queue.
        #expect(states.contains { state in
            state.ready.contains(2) && state.replies[1] == 0 && state.length[0] == configuration.capacities[0]
                && Self.enabled(state, configuration).contains(2)
        })
    }

    @Test("A process step's message: the step waits exactly when a queue that holds a message would overflow")
    func processAdmissionIsTheRule() {
        let capacity = 2
        for queued in 0...3 {
            #expect(SystemScheduling.processRuns(length: [queued], reply: 1, capacities: [capacity])
                == (queued + 1 <= capacity))
            #expect(SystemScheduling.processRuns(length: [queued], reply: 0, capacities: [capacity]) == (queued <= capacity))
        }
        // The enabled steps of one wire and one ready process step that sends on it, as the wire's queue fills.
        for queued in 0...2 {
            let enabled = SystemScheduling.enabledSteps(length: [queued], accepting: [], replies: [0, 1], ready: [2],
                                                        processes: 1, capacities: [capacity])
            #expect(enabled == (queued < capacity ? [2] : []))
        }
    }

    @Test("An empty capacity-one wire refuses a pair before either send")
    func oversizedBatchWaits() throws {
        let routes = Configuration(boxes: 3, senders: [1, 1], receivers: [2, 3], processes: 0,
                                   capacities: [1, 1], oldestFirst: false)
        var machine = try Machine(configuredWith: routes)
        let initial = machine.snapshot
        #expect(try !machine.isEnabled(.input(box: 1, first: 1, second: 1)))
        #expect(machine.snapshot == initial)
        try machine.send(.input(box: 1, first: 1, second: 2))
        #expect(machine.queueIDs == [[0], [0]])
        #expect(try machine.violatedInvariants(checking: [.queueWithinCapacity], atLevel: 1).isEmpty)
    }

    @Test("A step that would overfill a queue holding a message is not a step")
    func overfillingAQueueThatHoldsAMessageIsRefused() throws {
        var machine = try Machine(configuredWith: Self.twoWires())
        try machine.send(.input(box: 1, first: 1, second: 0))
        #expect(try !machine.isEnabled(.input(box: 1, first: 1, second: 1)))
        try machine.send(.input(box: 1, first: 1, second: 0))
        #expect(machine.length == [2, 0])
        #expect(try !machine.isEnabled(.input(box: 1, first: 1, second: 0)))
        // The first message goes first: the queue's window starts at the oldest.
        try machine.send(.accept(wire: 1))
        try machine.send(.pick)
        #expect(machine.ran == 1)
        #expect(machine.removed == [1, 0])
        #expect(machine.sent == [2, 0])
    }

    @Test("FIFO preserves both IDs on an exactly full wire, then rejects reordered or wrong removal evidence")
    func fifoSequenceWitness() throws {
        let configuration = Self.twoWires(capacities: [2, 1], processes: 1)
        var machine = try Machine(configuredWith: configuration)
        try machine.send(.input(box: 1, first: 1, second: 1))
        #expect(machine.queueIDs == [[0, 1], []])
        #expect(try machine.violatedInvariants(checking: [.firstInFirstOut], atLevel: 1).isEmpty)
        #expect(try machine.violatedInvariants(checking: [.queueWithinCapacity], atLevel: 1).isEmpty)

        // The counters and length alone are unchanged by this mutation. The queue-order claim must detect it.
        var reorderedQueueIDs = machine.queueIDs
        reorderedQueueIDs[0].swapAt(0, 1)
        let wrongQueue = machine.replacing(queueIDs: reorderedQueueIDs)
        #expect(try wrongQueue.violatedInvariants(checking: [.firstInFirstOut], atLevel: 1) == [.firstInFirstOut])

        try machine.send(.accept(wire: 1))
        try machine.send(.pick)
        #expect(machine.queueIDs == [[1], []])
        #expect(machine.lastRemoved == 0)
        #expect(try machine.violatedInvariants(checking: [.firstInFirstOut], atLevel: 1).isEmpty)
        let wrongRemoval = machine.replacing(lastRemoved: 1)
        #expect(try wrongRemoval.violatedInvariants(checking: [.firstInFirstOut], atLevel: 1) == [.firstInFirstOut])

        // An intervening process turn is not a removal. The remaining message is still the next one to deliver.
        try machine.send(.enable(step: 3))
        try machine.send(.pick)
        #expect(machine.ran == 3 && machine.lastRemoved == -1)
        #expect(machine.queueIDs == [[1], []])
        try machine.send(.pick)
        #expect(machine.ran == 1 && machine.lastRemoved == 1)
        #expect(machine.queueIDs == [[], []])
        #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
    }

    // MARK: The decisions, written out by hand

    @Test("A return always requires its original operation and valid recipient binding")
    func returnRoutingIsTheRule() throws {
        let config = Self.wireAndProcess(oldestFirst: false)
        for retired in [false, true] {
            for operationMatches in [false, true] {
                for recipientMatches in [false, true] {
                    let expected: SystemScheduling.ReturnRoute = operationMatches && recipientMatches
                        ? (retired ? .retire : .resume) : .invalid
                    #expect(SystemScheduling.returnRoute(retired: retired, operationMatches: operationMatches,
                                                         recipientMatches: recipientMatches) == expected)
                    let route = Machine.Action.routeReturn(wire: 1, retired: retired, operationMatches: operationMatches,
                                                           recipientMatches: recipientMatches)
                    var machine = try Machine(configuredWith: config)
                    // An empty wire cannot route a return. A real request first occupies the wire.
                    #expect(try !machine.isEnabled(route))
                    try machine.send(.input(box: 1, first: 1, second: 0))
                    try machine.send(.accept(wire: 1))
                    try machine.send(route)
                    #expect(machine.queueIDs == [[0]])
                    #expect(machine.accepting.contains(1) == (expected != .invalid))
                    #expect(try machine.isEnabled(.pick) == (expected != .invalid))
                    if expected != .invalid {
                        try machine.send(.pick)
                        #expect(machine.lastRemoved == 0)
                        #expect(machine.queueIDs == [[]])
                    } else {
                        // Neither an invalid operation nor an invalid binding can inherit the prior accepting mark, even after retirement.
                        #expect(machine.queueIDs == [[0]])
                        #expect(SystemScheduling.isUnaccepted(queued: machine.length[0], accepted: false))
                    }
                }
            }
        }
    }

    @Test("Retirement matches the exact role and copy")
    func callerLifetimeIsTheRule() {
        #expect(SwiftTLA.AdmissionRules.retiresCaller(sameRole: true, sameCopy: true))
        #expect(!SwiftTLA.AdmissionRules.retiresCaller(sameRole: true, sameCopy: false))
        #expect(!SwiftTLA.AdmissionRules.retiresCaller(sameRole: false, sameCopy: true))
        #expect(!SwiftTLA.AdmissionRules.retiresCaller(sameRole: false, sameCopy: false))
    }

    @Test("Only an unfinished process with no successor stops a process model")
    func stoppingIsTheRule() {
        for successor in [false, true] {
            #expect(SystemScheduling.isStopped(hasSuccessor: successor, hasProcess: false, unfinishedProcess: false) == !successor)
            #expect(SystemScheduling.isStopped(hasSuccessor: successor, hasProcess: true, unfinishedProcess: true) == !successor)
            #expect(!SystemScheduling.isStopped(hasSuccessor: successor, hasProcess: true, unfinishedProcess: false))
        }
        #expect(SystemScheduling.checksStopping(hasProcess: true, hasWires: false))
        #expect(!SystemScheduling.checksStopping(hasProcess: false, hasWires: false))
        #expect(SystemScheduling.checksStopping(hasProcess: false, hasWires: true))
    }

    @Test("A system with wires stops where a message waits and no step can run, and nowhere else without a process")
    func stuckMessageIsTheStop() {
        for successor in [false, true] {
            for length in [[0, 0], [1, 0], [0, 2]] {
                let stuck = !successor && length != [0, 0]
                #expect(SystemScheduling.isStuck(length: length, hasSuccessor: successor) == stuck)
                #expect(SystemScheduling.stops(hasSuccessor: successor, hasProcess: false, unfinishedProcess: false,
                                               hasWires: true, length: length) == stuck)
                #expect(SystemScheduling.stops(hasSuccessor: successor, hasProcess: true, unfinishedProcess: true,
                                               hasWires: true, length: length) == !successor)
                #expect(SystemScheduling.stops(hasSuccessor: successor, hasProcess: true, unfinishedProcess: false,
                                               hasWires: true, length: length) == stuck)
            }
        }
    }

    @Test("An overtake without spending an earlier position violates the scheduler's progress claim")
    func overtakingWithoutProgressIsRejected() throws {
        let configuration = Self.processesOnly(3, oldestFirst: true)
        let state = try Machine(configuredWith: configuration)
        var stateOvertaken = state.overtaken
        stateOvertaken[2] = 1
        let incorrect = state.replacing(overtaken: stateOvertaken)
        #expect(try incorrect.violatedInvariants(checking: [.overtakingUsesEarlierPositions], atLevel: 1)
            == [.overtakingUsesEarlierPositions])
    }

    @Test("A delivery waits on an empty queue and delivers what its receiver takes; a refused message is unaccepted")
    func deliveryIsTheRule() {
        for queued in 0...2 {
            for accepted in [false, true] {
                let expected: SystemScheduling.Delivery = queued > 0 && accepted ? .deliver : .wait
                #expect(SystemScheduling.delivery(queued: queued, accepted: accepted) == expected)
                #expect(SystemScheduling.isUnaccepted(queued: queued, accepted: accepted) == (queued > 0 && !accepted))
            }
        }
    }

    @Test("Each wire reserves its complete batch against its own capacity")
    func admissionIsTheRule() {
        // Wire 1 holds one message, wire 2 three: each queue is held to its own wire's capacity.
        let capacities = [1, 3]
        for wire in 0..<2 {
            for before in 0...4 {
                for added in 0...4 {
                    let after = before + added
                    let refused = after > capacities[wire]
                    var lengthBefore = [0, 0], lengthAfter = [0, 0]
                    lengthBefore[wire] = before
                    lengthAfter[wire] = after
                    var batch = [0, 0]
                    batch[wire] = added
                    #expect(SystemScheduling.admits(length: lengthBefore, adding: batch, capacities: capacities)
                        == !refused)
                    #expect(SystemScheduling.withinCapacity(lengthAfter, capacities: capacities)
                        == (after <= capacities[wire]))
                }
            }
        }
    }

    @Test("A system is idle exactly when no message waits, no inside step is enabled and every member is idle")
    func idleIsTheRule() {
        for waiting in [[0, 0], [1, 0], [0, 2]] {
            for enabled in [[], [1], [3]] {
                for membersIdle in [false, true] {
                    let expected = waiting == [0, 0] && enabled.isEmpty && membersIdle
                    #expect(SystemScheduling.isIdle(length: waiting, enabled: enabled, membersIdle: membersIdle)
                        == expected)
                }
            }
        }
        // A model without wires and without inside steps is idle.
        #expect(SystemScheduling.isIdle(length: [], enabled: [], membersIdle: true))
    }

    @Test("Wires of different capacities keep the claims, and each queue fills to its own capacity")
    func unequalCapacitiesKeepTheClaims() throws {
        // An outside input sends up to two messages, so every capacity here is at least two (see `queueWithinCapacity`).
        let configuration = Self.twoWires(capacities: [2, 3])
        guard let graph = try Self.exhausted(Self.scenario("UnequalCapacities", configuration)) else { return }
        let states = graph.transitions.keys
        // Wire 2 fills to three; wire 1 refuses a third message.
        #expect(states.contains { $0.length[1] == 3 })
        #expect(states.contains { $0.length[0] == 2 })
        #expect(!states.contains { $0.length[0] > 2 || $0.length[1] > 3 })
    }

    // MARK: The scheduler alone

    @Test("With process steps only, every reachable state keeps the claims, and a step that stays enabled runs",
          arguments: [1, 2, 3], [false, true])
    func schedulerKeepsTheClaims(count: Int, oldestFirst: Bool) throws {
        guard let graph = try Self.exhausted(Self.scenario("Processes\(count)",
            Self.processesOnly(count, oldestFirst: oldestFirst))) else { return }
        let states = graph.transitions.keys
        #expect(Self.actionKinds(graph).isSuperset(of: ["enable", "disable", "pick"]))
        #expect(Set(states.map(\.ready)).count == 1 << count)
        // Oldest first passes a step over at most count - 1 times, and that bound is reached. Round robin keeps no count.
        let overtaken = Set(states.map { $0.overtaken.max() ?? 0 })
        #expect(overtaken == (oldestFirst ? Set(0..<count) : [0]))
        print("SystemScheduling: \(count) processes, \(oldestFirst ? "oldest first" : "round robin"), "
            + "\(graph.transitions.count) states")
    }

    /// Sends the steps to a fresh machine for three process steps.
    private func replay(_ steps: [Machine.Action], oldestFirst: Bool) throws -> [SystemScheduling] {
        var machine = try Machine(configuredWith: Self.processesOnly(3, oldestFirst: oldestFirst))
        var states: [SystemScheduling] = []
        for step in steps {
            try machine.send(step)
            states.append(machine)
        }
        return states
    }

    @Test("Round robin lets the environment pass a step over again and again; oldest first does not")
    func roundRobinIsNotStronglyFair() throws {
        // Step 1 is enabled at every pick that runs 3 and disabled at every pick that runs 2.
        let start: [Machine.Action] = [.enable(step: 2), .pick, .enable(step: 1), .enable(step: 3)]
        let round: [Machine.Action] = [.pick, .disable(step: 1), .pick, .enable(step: 1)]
        let robin = try replay(start + round + round + round, oldestFirst: false)
        // Step 1 was enabled at three picks and never ran.
        #expect(robin.last?.ran == 2)
        #expect(!robin.contains { $0.ran == 1 })
        // Oldest first runs step 1 at the first pick at which it is enabled: it has never run.
        let oldest = try replay(start + [.pick], oldestFirst: true)
        #expect(oldest.last?.ran == 1)
        #expect(oldest.last?.overtaken[0] == 0)
    }

    @Test("Nothing is picked while no inside step is enabled")
    func nothingIsPickedWhileQuiet() throws {
        for oldestFirst in [true, false] {
            var quiet = try Machine(configuredWith: Self.processesOnly(3, oldestFirst: oldestFirst))
            if !oldestFirst {
                try quiet.send(.enable(step: 1))
                try quiet.send(.disable(step: 1))
            }
            let before = quiet.snapshot
            #expect { try quiet.send(.pick) } throws: { error in
                if case GeneratedMachineError.noMatchingSuccessor = error { return true }
                return false
            }
            #expect(quiet.snapshot == before)
        }
        var machine = try Machine(configuredWith: Self.twoWires())
        try machine.send(.input(box: 1, first: 1, second: 0))
        #expect(try !machine.isEnabled(.pick))
    }

    /// Every ordering of `1...count`.
    private static func permutations(_ count: Int) -> [[Int]] {
        guard count > 0 else { return [[]] }
        return permutations(count - 1).flatMap { shorter in
            (0...shorter.count).map { place in
                var longer = shorter
                longer.insert(count, at: place)
                return longer
            }
        }
    }

    @Test("The choice is the rule written out by hand, for every order and enabled set of up to four steps",
          arguments: 1...4)
    func choiceIsTheRule(count: Int) {
        let subsets = (0..<(1 << count)).map { bits in (1...count).filter { bits & (1 << ($0 - 1)) != 0 } }
        for order in Self.permutations(count) {
            for index in order.indices {
                var expected = order
                let turn = expected.remove(at: index)
                expected.append(turn)
                #expect(SwiftTLA.AdmissionRules.afterRunning(turn, in: order) == expected)
            }
            for enabled in subsets {
                // Oldest first: the enabled step earliest in the order.
                let oldest = order.first { enabled.contains($0) } ?? 0
                #expect(SystemScheduling.nextToRun(order: order, enabled: enabled, oldestFirst: true) == oldest)
                // Round robin: the smallest enabled number above the last to run, else the smallest enabled number.
                let last = order[count - 1]
                let robin = enabled.filter { $0 > last }.min() ?? enabled.min() ?? 0
                #expect(SystemScheduling.nextToRun(order: order, enabled: enabled, oldestFirst: false) == robin)
            }
        }
        #expect(SystemScheduling.nextToRun(order: [], enabled: [], oldestFirst: false) == 0)
    }

    // MARK: Export and TLC

    private static func rendered(_ scenario: CheckRequest<Machine>) throws -> any GraphSpecification {
        try checkedScenario(scenario, in: "../../Sources/EngineModels/SystemScheduling.swift",
                            importing: ["../../Sources/EngineModels/AdmissionRules.swift"])
    }

    @Test("The model renders to TLA+ with every claim")
    func modelRendersToTLA() throws {
        let rendered = try Self.rendered(Self.scenario("Wires", Self.twoWires()))
        let bundle = try rendered.tlaBundle(checking: rendered.checkNames, checkDeadlock: false)
        for claim in ["enabledStepRuns", "onlyAnEnabledStepIsPicked", "quietExactlyWhenNothingIsEnabled",
                      "idleSystemIsQuiet",
                      "firstInFirstOut", "removedOnlyByAcceptance", "queueWithinCapacity",
                      "stoppingIsTheRule", "overtakingUsesEarlierPositions",
                      "oldestFirstChoosesEarliest",
                      "insideSendsAreAdmitted"] {
            #expect(bundle.root.tla.contains(claim))
        }
    }

    /// Runs only where the pinned tools are installed: set FINITE_GRAPH_TOOL_ROOT.
    @Test("TLC checks every claim of the exported model and finds the states our checker finds",
          .enabled(if: pinnedTLCIsInstalled),
          arguments: ["wires", "processes", "oldestFirst", "processSends"])
    func tlcChecksTheClaims(instance: String) throws {
        let configuration: Configuration = switch instance {
        case "processes": Self.processesOnly(3, oldestFirst: false)
        case "oldestFirst": Self.processesOnly(3, oldestFirst: true)
        case "processSends": Self.wireAndProcess(oldestFirst: false)
        default: Self.twoWires()
        }
        let scenario = Self.scenario(instance, configuration)
        let graph = try scenario.explore(maximumStates: 200_000)
        #expect(graph.safetyViolations.isEmpty)
        let (distinct, stdout) = try pinnedTLCDistinctStates(try Self.rendered(scenario),
                                                             id: "system-scheduling-\(instance)")
        #expect(distinct == graph.transitions.count, "TLC and the native checker disagree on the state count\n\(stdout)")
    }
}

extension SystemSchedulingModelTests {
    @Test("An earlier pick cannot satisfy a new obligation while the same process stays ready")
    func progressPhasesRequireFreshPicks() throws {
        for oldestFirst in [false, true] {
            var machine = try Machine(configuredWith: Self.processesOnly(2, oldestFirst: oldestFirst))
            try machine.send(.enable(step: 1))
            try machine.send(.enable(step: 2))
            #expect(machine.progress == [false, false])
            try machine.send(.pick)
            #expect(machine.progress == [true, false])
            try machine.send(.pick)
            #expect(machine.progress == [true, true])
            try machine.send(.pick)
            #expect(machine.progress == [false, true])
            #expect(machine.ready == [1, 2])
        }
    }

    @Test("Wire progress follows the removal counter through wraparound and process progress starts after the wires")
    func wireAndProcessPhases() throws {
        let config = Configuration(boxes: 1, senders: [1], receivers: [1], processes: 1,
                                   capacities: [2], oldestFirst: false)
        var machine = try Machine(configuredWith: config)
        try machine.send(.input(box: 1, first: 1, second: 0))
        try machine.send(.accept(wire: 1))
        try machine.send(.answer(step: 1, sending: 1))
        #expect(machine.removed == [0])
        #expect(machine.progress == [false])
        #expect(machine.phases == [false, false])

        for (removed, phase) in [(1, true), (2, true), (0, false)] {
            try machine.send(.pick)
            #expect(machine.ran == 1)
            #expect(machine.length == [1] && machine.queueIDs == [[removed]])
            #expect(machine.removed == [removed])
            #expect(machine.progress == [false])
            #expect(machine.phases == [phase, false])
        }

        try machine.send(.enable(step: 2))
        try machine.send(.pick)
        #expect(machine.ran == 2)
        #expect(machine.removed == [0])
        #expect(machine.progress == [true])
        #expect(machine.phases == [false, true])
    }

    @Test("A delivery reserves its reply before taking the front, even on the same queue")
    func admissionBelongsToThePick() throws {
        func waiting(capacity: Int) throws -> Machine {
            let config = Configuration(boxes: 1, senders: [1], receivers: [1], processes: 0,
                                       capacities: [capacity], oldestFirst: false)
            var machine = try Machine(configuredWith: config)
            try machine.send(.input(box: 1, first: 1, second: 0))
            try machine.send(.accept(wire: 1))
            try machine.send(.answer(step: 1, sending: 1))
            return machine
        }

        var full = try waiting(capacity: 1)
        let before = full.snapshot
        #expect(try !full.isEnabled(.pick))
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "chosen != 0 does not hold")) {
            try full.send(.pick)
        }
        #expect(full.snapshot == before)
        try full.send(.answer(step: 1, sending: 0))
        try full.send(.pick)
        #expect(full.lastRemoved == 0 && full.length == [0] && full.ranSent == 0)

        var machine = try waiting(capacity: 2)
        #expect(try machine.isEnabled(.pick))
        try machine.send(.pick)
        #expect(machine.lastRemoved == 0 && machine.queueIDs == [[1]])
        #expect(machine.ranAdmitted)
        #expect(machine.ranSent == 1)
        #expect(machine.length == [1])
        #expect(try machine.violatedInvariants(checking: [.insideSendsAreAdmitted], atLevel: 1).isEmpty)
        let rejected = machine.replacing(ranAdmitted: false)
        #expect(try rejected.violatedInvariants(checking: [.insideSendsAreAdmitted], atLevel: 1) == [.insideSendsAreAdmitted])
    }
}

/// Step 1 ran once before a continuously ready step stopped making progress.
/// The unfair scheduler may leave its last pick unchanged while the independent environment takes turns.
@TLAModel
private struct StarvingScheduler {
    private(set) var progress = [true, false]
    private(set) var ran = 1

    @Action mutating func pick() {
        progress[0] = !progress[0]
        ran = 1
    }

    @Fair @Action mutating func environment() {
        progress[1] = !progress[1]
    }

    @Temporal func enabledStepRuns(phase: Bool) -> TemporalProperty {
        .leadsTo(progress[0] == phase, progress[0] != phase)
    }
}

extension SystemSchedulingModelTests {
    @Test("An unfair pick loop with a stale last pick violates fresh progress")
    func unfairNegativeControl() throws {
        let scenario = CheckRequest<StarvingScheduler>(
            "StarvingScheduler", checking: [.enabledStepRuns], deadlock: nil)
        let graph = try scenario.explore(maximumStates: 200_000)
        #expect(graph.temporalResults[.enabledStepRuns]?.status == .violated)
    }
}

private extension SystemScheduling {
    func replacing(queueIDs queueIDsValue: [[Int]]? = nil, lastRemoved lastRemovedValue: Int? = nil,
        ranAdmitted ranAdmittedValue: Bool? = nil, overtaken overtakenValue: [Int]? = nil) -> Self {
        Self(boxes: boxes, senders: senders, receivers: receivers, processes: processes, capacities: capacities,
            oldestFirst: oldestFirst, length: length, sent: sent, removed: removed,
            queueIDs: queueIDsValue ?? queueIDs, lastRemoved: lastRemovedValue ?? lastRemoved,
            accepting: accepting, replies: replies, ready: ready, order: order, ran: ran, outcome: outcome,
            ranAccepted: ranAccepted, ranSent: ranSent, ranAdmitted: ranAdmittedValue ?? ranAdmitted,
            progress: progress, overtaken: overtakenValue ?? overtaken)
    }
}
