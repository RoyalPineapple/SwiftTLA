import SwiftTLA
import SwiftTLAMacros

/// Every decision of a system of wired models (`SystemMachine`): which inside step may run, what a delivery does to
/// the queues, which requests the capacity admits, and which enabled inside step runs next when the system runs.
///
/// The model knows numbers only. Boxes (the members of a system) are `1...boxes` and wires are `1...wires`, where
/// `wires` is `senders.count`. `SystemMachine` keeps each box's state and the messages on each wire, and asks this
/// model, through the generated copy of its functions, what to do with them. A customer's state graph therefore holds
/// the boxes and the queues and nothing of this model.
///
/// Inside steps are the steps no outside input causes. They are numbered `1...wires + processes`. Step `w`, for `w` in
/// `1...wires`, delivers on wire `w`. Steps `wires + 1 ... wires + processes` are process steps: the inside steps of the
/// boxes, box by box. A box's inside step is a turn of its `@Process`, or a delivery on a wire inside a box that is
/// itself a wired model. A process step is enabled when its box can take it (here the environment sets `ready`) and
/// the capacity admits the message it sends. Taking it runs the box's step and appends the step's requests to their
/// wires, as a delivery does.
///
/// The environment is everything a box answers: whether the receiver of a wire takes the message at the front of the
/// wire's queue (`accepting`), whether a process step can run (`ready`), which wire each inside step then sends on
/// (`replies`: the receiver's step for a delivery, the box's step for a process step), and the outside inputs (`input`)
/// with the wires their steps send on. The environment changes any answer at any time, so the claims hold whatever the
/// boxes do. A delivery's receiver sends only on its own wires. The model does not know which box takes a process step,
/// so a process step may send on any wire: that covers every box. One inside step sends at most one message; an outside
/// input sends up to two, which is enough to show both sides of the capacity rule.
///
/// The decisions, each a function that `SystemMachine` calls:
///
/// - `requestRoute(wireMatches:passthroughMatches:)`: the first matching wire carries a request, otherwise
///   the first matching passthrough carries it out, otherwise the request is ignored.
/// - `isStopped(hasSuccessor:hasProcess:unfinishedProcess:)`: a state with no successor is a stop unless it
///   belongs to a model whose processes have all finished. A check of an action-only model may explicitly ask
///   to detect deadlock.
/// - `delivery(queued:accepted:discards:)`: a delivery on a wire with an empty queue waits. Otherwise the receiver
///   takes the front message when it accepts it. When it refuses, a `.discard` wire drops the message and every other
///   wire keeps it waiting. A refused message on a `.fail` wire is a failure of the system's built-in claim
///   `NoUnacceptedMessage` (`isUnaccepted(queued:accepted:fails:)`).
/// - `admits(before:after:capacities:)`: each wire has a capacity of its own (`@Outputs(of: \Self.$x, capacity: 3)`, 1 when the
///   wire does not say). A step that appends to a queue is refused (it is not a step) when that queue held a message
///   before the step and holds more than its wire's capacity after it. A step may fill an empty queue past the
///   capacity; the built-in claim `NoQueueOverfill` (`withinCapacity(_:capacities:)`) then reports it. The rule is the
///   same for every step that sends: an outside input, a delivery whose receiver answers, and a process step.
/// - `isIdle(length:enabled:membersIdle:)`: a system is idle when no message waits on any of its wires, no inside step
///   is enabled, and every member is idle (no message waits inside it either). A system can be quiet and not idle: a
///   message waits that its receiver refuses.
/// - `nextToRun(order:enabled:oldestFirst:)` and `afterRunning(_:in:)`: the scheduler of a running system, below.
/// - `takesInput(running:)` and `continuesRun(taken:)`: when a running model takes an input, and how many inside
///   steps one run may take before it stops with an error. A single model runs the same way: it is a system of one box,
///   whose inside steps are the turns of its process.
///
/// Checking and running. A check takes every enabled outside input and every enabled inside step from every state:
/// it explores every order. A running system takes an outside input, then the inside step `pick` takes, again and
/// again, until no inside step is enabled. `pick` runs only an enabled inside step (`onlyAnEnabledStepIsPicked`), so
/// every run is one of the checked orders, and the system is quiet exactly when no inside step is enabled
/// (`quietExactlyWhenNothingIsEnabled`).
///
/// The scheduler. `order` holds every inside step once, the one that ran longest ago first. One function chooses
/// under one of two rules:
///
/// - Round robin (`oldestFirst == false`), for weak fairness: the first enabled step after the one that ran last, in
///   cyclic order of number. Every wire is weakly fair, so a running system uses this rule.
/// - Oldest first (`oldestFirst == true`), for strong fairness: the enabled step that ran longest ago.
///
/// With weak fairness of `pick` (a running system never stops while an inside step is enabled, which discharges it):
///
/// - Both rules: a step that stays enabled runs (`enabledStepRuns`). Each pick that passes it over chooses a step
///   between the last one to run and it, cyclically for round robin and in the order for oldest first, so it runs
///   within `wires + processes` picks. That is TLA+ weak fairness of each wire and process.
/// - Oldest first: a step that is enabled at a pick and passed over moves one place nearer the front of the order,
///   and no pick moves it back until it runs. So it is passed over at most `wires + processes - 1` times between two
///   of its runs (`boundedOvertaking`). That is TLA+ strong fairness of each step only when every state in which a
///   step is enabled is followed by a pick, not by an environment step: a running system meets it, because it runs
///   inside steps until none is enabled before it takes the next outside input.
/// - Round robin does not bound overtaking from three steps on: the environment can disable a step exactly at the
///   picks that would reach it. So round robin gives weak fairness, not strong.
///
/// A queue is a window of sequence numbers counted modulo its wire's capacity plus one: the messages sent and not yet
/// removed. A push gives the next number `sent`, a pop takes the oldest number `removed`. `firstInFirstOut` says the
/// window is the queue. `ran`, `outcome`, `ranAccepted`, `ranSent` and `overtaken` exist for the claims; a running
/// system keeps only `order`.
@TLAModel
struct SystemScheduling {
    /// What a delivery on a wire does now.
    enum Delivery: String, CaseIterable, Sendable {
        /// The receiver takes the message at the front.
        case deliver
        /// The message at the front leaves the queue and no box changes.
        case discard
        /// Nothing: the queue is empty, or the receiver refuses and the wire keeps the message waiting.
        case wait
    }

    /// What the last pick did.
    enum Outcome: String, CaseIterable, Sendable { case nothing, delivered, discarded, processTurn }

    /// The number of boxes. A check instance binds small values; `SystemMachine` binds the system's.
    let boxes: Int
    /// For each wire, the box whose requests it carries.
    let senders: [Int]
    /// For each wire, the box whose action takes its messages.
    let receivers: [Int]
    /// The number of process steps, numbered after the wires.
    let processes: Int
    /// The wires that drop a message their receiver refuses (`unaccepted: .discard`).
    let discarding: Set<Int>
    /// The wires on which a refused message is a failure (`unaccepted: .fail`). Every other wire waits.
    let failing: Set<Int>
    /// For each wire, the number of messages its queue holds.
    let capacities: [Int]
    /// The scheduler's rule: oldest first (strong fairness) when true, round robin (weak fairness) when false.
    let oldestFirst: Bool

    var boxNumbers: ClosedRange<Int> { 1...boxes }
    var wireNumbers: Set<Int> { Set((1..<senders.count + 1).map { wire in wire }) }
    /// A wire, or zero for no wire.
    var wireOrNothing: ClosedRange<Int> { 0...senders.count }
    var insideSteps: ClosedRange<Int> { 1...(senders.count + processes) }

    /// The number of messages waiting on each wire.
    private(set) var length: [Int]
    /// For each wire, the messages sent on it, modulo its capacity plus one: the number the next message gets.
    private(set) var sent: [Int]
    /// For each wire, the messages removed from it, modulo its capacity plus one: the number of the oldest waiting
    /// message.
    private(set) var removed: [Int]
    /// The wires whose receiver takes the message at the front now.
    private(set) var accepting: Set<Int> = []
    /// For each inside step, the wire on which it sends, or zero: for a delivery, the receiver's step when it takes the
    /// front message; for a process step, the box's step.
    private(set) var replies: [Int]
    /// The process steps whose box can take a turn now.
    private(set) var ready: Set<Int> = []
    /// Every inside step once: the one that ran longest ago first, the one that ran last at the end. It starts in
    /// order of number, so round robin starts at step 1.
    private(set) var order: [Int]
    /// The step the last pick ran, or zero before the first pick.
    private(set) var ran: Int = 0
    /// What the last pick did.
    private(set) var outcome: Outcome = .nothing
    /// Whether the receiver accepted the front message of the wire the last pick ran.
    private(set) var ranAccepted: Bool = false
    /// The wire on which the last pick sent, or zero.
    private(set) var ranSent: Int = 0
    /// For each step, with oldest first, the picks since it last ran at which it was enabled and another step ran,
    /// counted up to the number of steps.
    private(set) var overtaken: [Int]

    init(boxes: Int, senders: [Int], receivers: [Int], processes: Int, discarding: Set<Int>, failing: Set<Int>,
         capacities: [Int], oldestFirst: Bool) {
        self.boxes = boxes
        self.senders = senders
        self.receivers = receivers
        self.processes = processes
        self.discarding = discarding
        self.failing = failing
        self.capacities = capacities
        self.oldestFirst = oldestFirst
        length = Array(repeating: 0, count: senders.count)
        sent = Array(repeating: 0, count: senders.count)
        removed = Array(repeating: 0, count: senders.count)
        replies = Array(repeating: 0, count: senders.count + processes)
        order = (1..<senders.count + processes + 1).map { step in step }
        overtaken = Array(repeating: 0, count: senders.count + processes)
    }

    // MARK: The decisions `SystemMachine` calls

    /// The destination of a request. Positive numbers name wires, negative numbers name passthroughs (both numbered
    /// from one), and zero ignores the request. The caller supplies the identity comparisons of the box and effect.
    static func requestRoute(wireMatches: [Bool], passthroughMatches: [Bool]) -> Int {
        let wires = (1..<wireMatches.count + 1).map { wire in wire }.filter { wire in wireMatches[wire - 1] }
        let outputs = (1..<passthroughMatches.count + 1).map { output in output }.filter { output in passthroughMatches[output - 1] }
        return !wires.isEmpty ? wires[0] : (!outputs.isEmpty ? -outputs[0] : 0)
    }

    /// A process that finished is not blocked. An action-only model still has an ordinary deadlock when a caller
    /// explicitly asks to check for it. `unfinishedProcess` includes all processes inside every nested member.
    static func isStopped(hasSuccessor: Bool, hasProcess: Bool, unfinishedProcess: Bool) -> Bool {
        !hasSuccessor && (!hasProcess || unfinishedProcess)
    }

    /// `#check` asks for the stopping finding only for a model containing a process.
    static func checksStopping(hasProcess: Bool) -> Bool { hasProcess }

    /// What a delivery does to a queue holding `queued` messages, when the receiver accepts the front message or not.
    static func delivery(queued: Int, accepted: Bool, discards: Bool) -> Delivery {
        queued == 0 ? Delivery.wait : (accepted ? Delivery.deliver : (discards ? Delivery.discard : Delivery.wait))
    }

    /// Whether a step that leaves the queue lengths `after`, from `before`, is a step. A queue that held a message
    /// before the step may not hold more than its wire's capacity after it.
    static func admits(before: [Int], after: [Int], capacities: [Int]) -> Bool {
        (0..<before.count).allSatisfy { wire in
            after[wire] <= before[wire] || before[wire] == 0 || after[wire] <= capacities[wire]
        }
    }

    /// Whether a `.fail` wire's receiver refuses the message at the front: the built-in claim `NoUnacceptedMessage`
    /// fails.
    static func isUnaccepted(queued: Int, accepted: Bool, fails: Bool) -> Bool {
        fails && queued > 0 && !accepted
    }

    /// Whether every queue holds at most its wire's capacity: the built-in claim `NoQueueOverfill`.
    static func withinCapacity(_ length: [Int], capacities: [Int]) -> Bool {
        (0..<length.count).allSatisfy { wire in length[wire] <= capacities[wire] }
    }

    /// Whether a system is idle: no message waits on any of its wires, none of its inside steps is enabled, and each
    /// of its members is idle. `enabled` lists the enabled inside steps.
    static func isIdle(length: [Int], enabled: [Int], membersIdle: Bool) -> Bool {
        membersIdle && enabled.isEmpty && length.allSatisfy { queued in queued == 0 }
    }

    /// The scheduler's first order of `count` inside steps: in order of number.
    static func firstOrder(count: Int) -> [Int] {
        (1..<count + 1).map { step in step }
    }

    /// The inside step that runs next, or zero when none of `enabled` is: the system is quiet. `order` holds each
    /// inside step once.
    ///
    /// Oldest first takes the first enabled step of `order`. Round robin takes the first enabled step of the numbers
    /// after the last one to run, `order[order.count - 1]`, taken cyclically.
    static func nextToRun(order: [Int], enabled: [Int], oldestFirst: Bool) -> Int {
        let queue = oldestFirst ? order
            : (1..<order.count + 1).map { offset in (order[order.count - 1] + offset - 1) % order.count + 1 }
        let candidates = queue.filter { step in enabled.contains(step) }
        return candidates.isEmpty ? 0 : candidates[0]
    }

    /// `order` after `step` ran: it moves to the end, and the others keep their order.
    static func afterRunning(_ step: Int, in order: [Int]) -> [Int] {
        order.filter { other in other != step } + [step]
    }

    // MARK: The decisions of a running model

    /// Whether a running model takes a new input now. One `send` is one run: the input, then the inside steps `pick`
    /// takes, and the application's handler gets each step's outputs as the step ends. A send made while a run is
    /// still going on, from inside a handler, is refused and changes nothing: it would start a run inside a run. The
    /// application sends it after `send` returns.
    static func takesInput(running: Bool) -> Bool {
        !running
    }

    /// The most inside steps one run takes after its input. A model whose inside steps never stop (a process that
    /// loops forever, two members that answer each other forever) never becomes quiet; that is a modelling error, which
    /// the built-in idle claim is to report in a check. Until then a run that has taken this many inside steps and
    /// could take another stops with an error instead of hanging the application.
    static func maximumInsideSteps() -> Int {
        100_000
    }

    /// Whether a run that has taken `taken` inside steps may take one more.
    static func continuesRun(taken: Int) -> Bool {
        taken < maximumInsideSteps()
    }

    // MARK: The model's own arithmetic on queue lengths

    /// One message on `wire` and none on another, for `count` wires. No message at all for wire zero.
    static func one(on wire: Int, wires count: Int) -> [Int] {
        (1..<count + 1).map { other in other == wire ? 1 : 0 }
    }

    static func plus(_ left: [Int], _ right: [Int]) -> [Int] {
        (0..<left.count).map { wire in left[wire] + right[wire] }
    }

    static func minus(_ left: [Int], _ right: [Int]) -> [Int] {
        (0..<left.count).map { wire in left[wire] - right[wire] }
    }

    /// Each wire's counter advanced by `change`, modulo the wire's capacity plus one.
    static func counted(_ counters: [Int], _ change: [Int], capacities: [Int]) -> [Int] {
        (0..<counters.count).map { wire in (counters[wire] + change[wire]) % (capacities[wire] + 1) }
    }

    /// Whether the delivery on `wire` is a step: it drops the front message, or the receiver takes it and the reply
    /// on wire `reply` (zero: none) is admitted after the front message left.
    static func deliveryRuns(_ wire: Int, length: [Int], accepted: Bool, reply: Int, discards: Bool,
                             capacities: [Int]) -> Bool {
        let decision = delivery(queued: length[wire - 1], accepted: accepted, discards: discards)
        let rest = minus(length, one(on: wire, wires: length.count))
        return decision == Delivery.discard
            || (decision == Delivery.deliver
                && admits(before: rest, after: plus(rest, one(on: reply, wires: length.count)), capacities: capacities))
    }

    /// Whether a process step that can run is a step: the message it sends on wire `reply` (zero: none) is admitted.
    static func processRuns(length: [Int], reply: Int, capacities: [Int]) -> Bool {
        admits(before: length, after: plus(length, one(on: reply, wires: length.count)), capacities: capacities)
    }

    /// The inside steps that are enabled, in order of number. `replies` holds the wire each inside step sends on.
    static func enabledSteps(length: [Int], accepting: Set<Int>, replies: [Int], discarding: Set<Int>,
                             ready: Set<Int>, processes: Int, capacities: [Int]) -> [Int] {
        (1..<length.count + processes + 1).map { step in step }.filter { step in
            step > length.count
                ? ready.contains(step) && processRuns(length: length, reply: replies[step - 1], capacities: capacities)
                : deliveryRuns(step, length: length, accepted: accepting.contains(step), reply: replies[step - 1],
                               discards: discarding.contains(step), capacities: capacities)
        }
    }

    /// The inside steps enabled now.
    var enabledNow: [Int] {
        Self.enabledSteps(length: length, accepting: accepting, replies: replies, discarding: discarding,
                          ready: ready, processes: processes, capacities: capacities)
    }

    /// The step a running system takes next, or zero when it is quiet.
    var nextStep: Int { Self.nextToRun(order: order, enabled: enabledNow, oldestFirst: oldestFirst) }

    @Assumption var wellFormed: Bool {
        boxes > 0 && processes >= 0 && senders.count + processes > 0
            && receivers.count == senders.count && capacities.count == senders.count
            && capacities.allSatisfy { capacity in capacity > 0 }
            && senders.allSatisfy { box in box >= 1 && box <= boxes }
            && receivers.allSatisfy { box in box >= 1 && box <= boxes }
            && discarding.allSatisfy { wire in wireNumbers.contains(wire) && !failing.contains(wire) }
            && failing.allSatisfy { wire in wireNumbers.contains(wire) }
    }

    // MARK: The environment: what the boxes answer

    /// An outside input of `box`. Its step requests a message on wire `first`, then on wire `second` (zero: none).
    @Action mutating func input(@In(\Self.boxNumbers) box: Int, @In(\Self.wireOrNothing) first: Int,
                                @In(\Self.wireOrNothing) second: Int) throws {
        try #when(first == 0 || senders[first - 1] == box)
        try #when(second == 0 || senders[second - 1] == box)
        let added = Self.plus(Self.one(on: first, wires: senders.count), Self.one(on: second, wires: senders.count))
        try #when(Self.admits(before: length, after: Self.plus(length, added), capacities: capacities))
        length = Self.plus(length, added)
        sent = Self.counted(sent, added, capacities: capacities)
    }

    @Action mutating func accept(@In(\Self.wireNumbers) wire: Int) throws {
        try #when(!accepting.contains(wire))
        accepting.insert(wire)
    }

    @Action mutating func refuse(@In(\Self.wireNumbers) wire: Int) throws {
        try #when(accepting.contains(wire))
        accepting.remove(wire)
    }

    /// Inside step `step` sends on wire `sending` (zero: on none). For a delivery, that is the receiver's step when it
    /// takes the front message, and it sends only on a wire of the receiver. A process step may send on any wire.
    @Action mutating func answer(@In(\Self.insideSteps) step: Int, @In(\Self.wireOrNothing) sending: Int) throws {
        try #when(replies[step - 1] != sending)
        try #when(sending == 0 || step > senders.count || senders[sending - 1] == receivers[step - 1])
        replies[step - 1] = sending
    }

    @Action mutating func enable(@In(\Self.insideSteps) step: Int) throws {
        try #when(step > senders.count)
        try #when(!ready.contains(step))
        ready.insert(step)
    }

    @Action mutating func disable(@In(\Self.insideSteps) step: Int) throws {
        try #when(step > senders.count)
        try #when(ready.contains(step))
        ready.remove(step)
    }

    // MARK: The running system's step

    /// The inside step a running system takes: the one `nextToRun` chooses, carried out as `delivery` decides.
    @Fair @Action mutating func pick() throws {
        let enabled = enabledNow
        let chosen = nextStep
        try #when(chosen != 0)
        let wires = senders.count
        let decision = chosen > wires ? Delivery.wait
            : Self.delivery(queued: length[chosen - 1], accepted: accepting.contains(chosen),
                            discards: discarding.contains(chosen))
        let taken = Self.one(on: decision == Delivery.wait ? 0 : chosen, wires: wires)
        // A delivery the receiver takes and a process step send what the step answers; a discard sends nothing.
        let sending = (chosen > wires || decision == Delivery.deliver) ? replies[chosen - 1] : 0
        let added = Self.one(on: sending, wires: wires)
        length = Self.plus(Self.minus(length, taken), added)
        sent = Self.counted(sent, added, capacities: capacities)
        removed = Self.counted(removed, taken, capacities: capacities)
        overtaken = oldestFirst
            ? (1..<wires + processes + 1).map { step in
                step == chosen ? 0
                    : (enabled.contains(step) && overtaken[step - 1] < wires + processes
                        ? overtaken[step - 1] + 1 : overtaken[step - 1])
            }
            : overtaken
        order = Self.afterRunning(chosen, in: order)
        ran = chosen
        ranAccepted = accepting.contains(chosen)
        ranSent = sending
        outcome = chosen > wires ? Outcome.processTurn
            : (decision == Delivery.deliver ? Outcome.delivered : Outcome.discarded)
    }

    // MARK: Claims

    @Invariant var orderIsPermutation: Bool {
        order.count == senders.count + processes && insideSteps.allSatisfy { step in order.contains(step) }
    }

    // `pick` runs the step `nextStep` names in the same state, so this holds of every pick: every run of the system
    // is one of the orders a check explores.
    @Invariant var onlyAnEnabledStepIsPicked: Bool {
        nextStep == 0 || enabledNow.contains(nextStep)
    }

    @Invariant var quietExactlyWhenNothingIsEnabled: Bool {
        (nextStep == 0) == enabledNow.isEmpty
    }

    @Invariant var lastToRunEndsTheOrder: Bool {
        ran == 0 || order[order.count - 1] == ran
    }

    @Invariant var boundedOvertaking: Bool {
        !oldestFirst || overtaken.allSatisfy { times in times < senders.count + processes }
    }

    // Every overtaking spends an earlier position of the order. The position is zero-based, so at most
    // count-1 overtakes can happen without that step running, even if it is disabled between picks.
    // This is the strong-fairness argument at actual pick opportunities, without assuming the environment
    // cannot disable a step just before a pick.
    @Invariant var overtakingUsesEarlierPositions: Bool {
        !oldestFirst || (0..<order.count).allSatisfy { position in
            overtaken[order[position] - 1] + position < order.count
        }
    }

    // Every oldest-first choice is the earliest enabled entry in the order.
    @Invariant var oldestFirstChoosesEarliest: Bool {
        !oldestFirst || nextStep == 0 || (0..<order.count).allSatisfy { position in
            !enabledNow.contains(order[position]) || (0..<position + 1).contains { earlier in order[earlier] == nextStep }
        }
    }

    // The route depends only on the matches, never on a queue or on an unrelated box. Exercise every environment's
    // match masks as route candidates: the wires' acceptance marks and the step readiness marks.
    @Invariant var routingChoosesFirstMatch: Bool {
        let wireMatches = (1..<senders.count + 1).map { wire in accepting.contains(wire) }
        let outputMatches = (senders.count + 1..<senders.count + processes + 1).map { step in ready.contains(step) }
        let destination = Self.requestRoute(wireMatches: wireMatches, passthroughMatches: outputMatches)
        let wireCorrect = destination > 0 && destination <= wireMatches.count && wireMatches[destination - 1]
            && (0..<destination - 1).allSatisfy { earlier in !wireMatches[earlier] }
        let outputCorrect = destination < 0 && -destination <= outputMatches.count && outputMatches[-destination - 1]
            && (0..<(-destination - 1)).allSatisfy { earlier in !outputMatches[earlier] }
        return wireCorrect || (!wireMatches.contains(true)
            && (outputCorrect || (destination == 0 && !outputMatches.contains(true))))
    }

    // With or without unfinished work, the stop rule is the same at every state of the scheduler. No process
    // is an ordinary deadlock check; a finished process is allowed to be quiet.
    @Invariant var stoppingIsTheRule: Bool {
        let hasSuccessor = nextStep != 0
        let ordinary = Self.isStopped(hasSuccessor: hasSuccessor, hasProcess: false, unfinishedProcess: false)
        let unfinished = Self.isStopped(hasSuccessor: hasSuccessor, hasProcess: true, unfinishedProcess: true)
        let finished = Self.isStopped(hasSuccessor: hasSuccessor, hasProcess: true, unfinishedProcess: false)
        return ordinary == !hasSuccessor && unfinished == !hasSuccessor && !finished
            && Self.checksStopping(hasProcess: true) && !Self.checksStopping(hasProcess: false)
    }

    // An idle system takes no inside step: a running system stops when it is idle, and may stop before, when a
    // message waits that its receiver refuses.
    @Invariant var idleSystemIsQuiet: Bool {
        !Self.isIdle(length: length, enabled: enabledNow, membersIdle: true) || nextStep == 0
    }

    // Holds while no single step sends more than a wire's capacity on it; an outside input here sends two.
    @Invariant var queueWithinCapacity: Bool {
        Self.withinCapacity(length, capacities: capacities)
    }

    // The messages waiting on a wire are those sent and not removed, and a pop takes the oldest.
    @Invariant var firstInFirstOut: Bool {
        (0..<senders.count).allSatisfy { wire in
            (removed[wire] + length[wire]) % (capacities[wire] + 1) == sent[wire]
        }
    }

    // A message leaves its queue only when its receiver takes it, or when its receiver refuses it on a discarding wire.
    @Invariant var removedOnlyByAcceptanceOrDiscard: Bool {
        (outcome != Outcome.delivered || ranAccepted)
            && (outcome != Outcome.discarded || (!ranAccepted && discarding.contains(ran)))
    }

    // An inside step sends only when its receiver takes the message or it is a process step, and only what the
    // capacity admits: a delivery's reply and a process step's message obey the rule an outside input obeys. Like
    // `queueWithinCapacity`, it holds while no outside input sends more than a wire's capacity on it.
    @Invariant var insideSendsAreAdmitted: Bool {
        ranSent == 0
            || ((outcome == Outcome.delivered || outcome == Outcome.processTurn)
                && length[ranSent - 1] <= capacities[ranSent - 1])
    }

    // Weak fairness of each wire and process: a step that stays enabled runs. Needs weak fairness of `pick`.
    @Temporal func enabledStepRuns(@In(\Self.insideSteps) step: Int) -> TemporalProperty {
        .leadsTo(enabledNow.contains(step), ran == step || !enabledNow.contains(step))
    }
}
