import SwiftTLA
import SwiftTLAMacros

/// Decide which inside steps of a wired system can run, how delivery and capacity affect queues, and which enabled step a live system runs next.
///
/// ## The system described by the model
///
/// `SystemMachine` connects typed Swift machines through wires. One machine might send a request and another might handle it later. The wire holds the request in its queue until delivery occurs.
///
/// This model works with numeric IDs. Boxes (members of the system) have IDs from 1 through `boxes`. Wires have IDs from 1 through `senders.count`. `SystemMachine` keeps each member's actual state and the actual messages waiting on each wire. It calls generated functions from this model for decisions. The customer's state graph therefore needs the member states and message queues; the model's counting and scheduling evidence belongs to the engine model.
///
/// An inside step is a step the system can take without receiving an outside input. IDs 1 through the number of wires are deliveries on those wires. The remaining consecutive step IDs identify process turns, in member order. A member's turn can itself be a delivery within a nested wired system. The inside step IDs therefore span 1 through `wires + processes`.
///
/// ## The environment in the finite model
///
/// The model abstracts what each member can do as a set of answers from an environment. This lets a check exercise all allowed changes to those answers without needing a concrete customer machine.
///
/// - `accepting` lists the wires whose receiver will accept the message at the front of the queue.
/// - `ready` lists the process steps whose member can run a turn. A ready process is enabled if its requests also meet the capacity rule.
/// - `replies` records which wire receives a message from each inside step. Zero means no message. A delivery can send through a wire owned by its receiver. A process step may send on any wire in this abstraction, covering the possible members.
/// - `input` represents an outside input to a box and can request up to two messages through that box's wires. One inside step can send at most one message in this model. This allows a small instance to exercise both sides of the capacity rule.
///
/// Actions allow the environment to change responses at any time. The member machines in production calculate those responses from their own typed state.
///
/// ## The routing, delivery and capacity decisions
///
/// `requestRoute(wireMatches:passthroughMatches:)` selects the first matching wire. If no wire matches, it selects the first matching passthrough to the outside of the system. The caller supplies comparisons of box and effect identity. A positive result is a one-based wire number. A negative result is the negated one-based passthrough number. Zero means ignore the request.
///
/// `delivery(queued:accepted:)` waits if the queue is empty. If a message waits and the receiver accepts it, the step delivers the first message. A receiver that refuses the message at the front is a defect of the model: the message would wait for good and hold back every message behind it. The system's built-in claim `NoUnacceptedMessage` fails there, through the generated `isUnaccepted(queued:accepted:)`. A step held back by the capacity rule is not a refusal: it waits until the queue it sends on has room.
///
/// `admits(before:after:capacities:)` checks the queue lengths before and after a proposed step. Every wire has a capacity, which defaults to 1. A step is refused if it increases the length of a nonempty queue and the resulting length exceeds capacity. An update to an empty queue is admitted even when it fills the queue past capacity. The built-in claim `NoQueueOverfill` then reports this condition through `withinCapacity(_:capacities:)`. For example, an empty capacity-one wire can receive two messages from the same input. A later step that increases the length of that nonempty, overfilled wire is refused. A step that leaves the length unchanged or reduces it is admitted by this rule. This rule applies equally to outside inputs, replies made by receivers, and process turns.
///
/// ## Queue order
///
/// The actual typed queues use the generated `frontIndex(queued:)` and `appendIndex(queued:)` decisions in `SystemMachine` and `SystemMembers`. The positions start at 1. The front is position 1 if a message exists and zero if the queue is empty. The next append position is the current length plus one.
///
/// The finite model records a row of message IDs in `queueIDs` for every wire, ordered oldest to newest. Each wire has its own sequence numbers which wrap modulo its capacity plus one. `sent` is the next sequence ID to assign. `removed` is the ID of the oldest queued message. A send appends the next ID, and a delivery removes the front ID, advancing the corresponding counter. `lastRemoved` records the ID selected by the last removing pick and uses -1 when that pick removed nothing.
///
/// This bounded sequence number representation lets the model check perpetual queue activity using finitely many distinct states. Even a capacity-one wire can hold two distinguishable IDs, 0 and 1, when a single input overfills it. `queueWithinCapacity` reports that overfill separately. `firstInFirstOut` checks the complete ordered sequence of IDs in each queue. Every position must equal the removal counter plus its offset, modulo capacity plus one. The send counter must be at the end of that sequence and the last removal must have selected the preceding front ID. `removedOnlyByAcceptance` checks when a removal may occur.
///
/// ## Stopping and idleness
///
/// `isStopped(hasSuccessor:hasProcess:unfinishedProcess:)` decides whether a state with no successor is a stop. A model whose processes have all finished may end normally. A check of an action-only model may explicitly ask to detect deadlock. `checksStopping(hasProcess:)` decides when process-based stopping checks apply.
///
/// `isIdle(length:enabled:membersIdle:)` requires no waiting messages, no enabled inside steps, and idle members. A system can be quiet (no step can run) before it is idle: a receiver refuses the message at the front, which `NoUnacceptedMessage` reports.
///
/// `continuesRun(taken:guarded:)` checks the guard on the number of inside steps in a single run of an application. Reaching it stops the run with an error. The library's own runs of its engine models have no guard: each model's check proves that its runs end. A lone process model follows the same running rule as a system with one box.
///
/// ## Checking all orders and running one order
///
/// A check explores every enabled outside input and every enabled inside step from every state. A running system receives an outside input and then repeatedly selects an enabled inside step until none is enabled. `pick` uses the generated `nextToRun` and `afterRunning` rules to make these selections. Its invariants require that every selected step is enabled and that the system is quiet exactly when none is enabled. Thus the concrete run follows allowed checked steps.
///
/// `order` is the list of every inside step, oldest run first and most recent run last. It begins in numeric order. After selecting a step, `afterRunning` moves that step to the end of the list. There are two selection rules.
///
/// - Round robin (`oldestFirst == false`) starts after the step that ran most recently and searches cyclically in numeric order for the next enabled step. A running system uses this rule for its weakly fair wires.
/// - Oldest first (`oldestFirst == true`) selects the earliest enabled step in `order`, which is the one that has waited longest since its last run.
///
/// ## What the fairness checks establish
///
/// `@Fair` on `pick` expresses weak fairness of the scheduler's step. If a pick stays possible, one eventually occurs. A running system fulfills this assumption by continuing its inside loop while inside steps are enabled.
///
/// For either selection rule, an inside step that stays enabled runs within the number of inside steps worth of picks. Each pick that skips it moves closer to it, either cyclically under round robin or through the preceding steps under oldest first. `enabledStepRuns` checks that an enabled step eventually runs or becomes disabled. This is the weak fairness behavior of the system's individual wires and processes.
///
/// With oldest first, an enabled step that is passed over moves closer to the front of `order`. No pick moves it farther back before it runs. The invariants `boundedOvertaking` and `overtakingUsesEarlierPositions` check that each step can be passed over at most `wires + processes - 1` times between runs. This gives strong fairness when each state in which a step is enabled is followed by a pick. The running inside loop has that scheduling boundary. The formal environment can also change the enabled set between picks, so strong fairness across arbitrary environment steps requires the stated assumption.
///
/// Round robin guarantees weak fairness. With three or more steps, the environment can disable one step at precisely the picks that would reach it, allowing repeated overtaking.
///
/// Each process pick toggles its phase. Each wire delivery advances the existing removal counter.
/// Both phases carry the same progress obligation, so a historical pick cannot satisfy a later obligation.
/// `ran`, `outcome`, `ranAccepted`, `ranSent`, `overtaken`, and the numeric queue evidence support the claims in the engine model. The live scheduler retains `order` and operates on the actual typed queues and member states.
@TLAModel
struct SystemScheduling {
    /// What a delivery on a wire does now.
    enum Delivery: String, CaseIterable, Sendable {
        /// The receiver takes the message at the front.
        case deliver
        /// Nothing: the queue is empty, or the receiver refuses the message (`NoUnacceptedMessage` fails).
        case wait
    }

    /// A caller may disappear while its service still has a request in flight.
    /// Retirement consumes the result without waking a replacement at the same ID.
    enum ReturnRoute: String, CaseIterable, Sendable {
        case resume, retire, invalid
    }

    static func returnRoute(retired: Bool, operationMatches: Bool, recipientMatches: Bool) -> ReturnRoute {
        AdmissionRules.acceptsReply(operationMatches: operationMatches, recipientMatches: recipientMatches)
            ? (retired ? .retire : .resume) : .invalid
    }

    /// A sequential call slot may issue another request only after its old live address is gone.
    /// The caller supplies one collision comparison for each queued or waiting address.
    static func admitsCaller(collisions: [Bool]) -> Bool {
        !collisions.contains(true)
    }

    /// What the last pick did.
    enum Outcome: String, CaseIterable, Sendable { case nothing, delivered, processTurn }

    /// The number of boxes. A check instance binds small values; `SystemMachine` binds the system's.
    let boxes: Int
    /// For each wire, the box whose requests it carries.
    let senders: [Int]
    /// For each wire, the box whose action takes its messages.
    let receivers: [Int]
    /// The number of process steps, numbered after the wires.
    let processes: Int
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
    /// Sequence IDs of each queued message, from oldest to newest. IDs wrap at capacity plus one.
    private(set) var queueIDs: [[Int]]
    /// The sequence ID of the message removed by the last pick, or -1 when it removed none.
    private(set) var lastRemoved: Int = -1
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
    /// Whether the last inside step admitted its actual queue edge.
    private(set) var ranAdmitted = true
    /// Each process changes phase exactly when it runs. Wires already have a counter.
    private(set) var progress: [Bool]
    /// For each step, with oldest first, the picks since it last ran at which it was enabled and another step ran,
    /// counted up to the number of steps.
    private(set) var overtaken: [Int]

    init(boxes: Int, senders: [Int], receivers: [Int], processes: Int,
         capacities: [Int], oldestFirst: Bool) {
        self.boxes = boxes
        self.senders = senders
        self.receivers = receivers
        self.processes = processes
        self.capacities = capacities
        self.oldestFirst = oldestFirst
        length = Array(repeating: 0, count: senders.count)
        sent = Array(repeating: 0, count: senders.count)
        removed = Array(repeating: 0, count: senders.count)
        queueIDs = Array(repeating: [], count: senders.count)
        replies = Array(repeating: 0, count: senders.count + processes)
        order = (1..<senders.count + processes + 1).map { step in step }
        overtaken = Array(repeating: 0, count: senders.count + processes)
        progress = Array(repeating: false, count: processes)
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

    /// Position of the oldest queued message, numbered from one, or zero when there is no message.
    static func frontIndex(queued: Int) -> Int { queued > 0 ? 1 : 0 }

    /// Position of a newly appended message, numbered from one, after all messages already present.
    static func appendIndex(queued: Int) -> Int { queued + 1 }

    /// What a delivery does to a queue holding `queued` messages, when the receiver accepts the front message or not.
    static func delivery(queued: Int, accepted: Bool) -> Delivery {
        queued > 0 && accepted ? Delivery.deliver : Delivery.wait
    }

    /// Whether a step that leaves the queue lengths `after`, from `before`, is a step. A queue that held a message
    /// before the step may not hold more than its wire's capacity after it.
    static func admits(before: [Int], after: [Int], capacities: [Int]) -> Bool {
        (0..<before.count).allSatisfy { wire in
            AdmissionRules.admitsBatch(before: before[wire], after: after[wire], capacity: capacities[wire])
        }
    }

    /// Whether a receiver refuses the message at the front of its queue: the built-in claim `NoUnacceptedMessage`
    /// fails.
    static func isUnaccepted(queued: Int, accepted: Bool) -> Bool {
        queued > 0 && !accepted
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
        let queue = tryingOrder(order: order, oldestFirst: oldestFirst)
        let candidates = queue.filter { step in enabled.contains(step) }
        return candidates.isEmpty ? 0 : candidates[0]
    }

    /// Every inside step, in the order `nextToRun` tries them: the step it picks is the first enabled one. A running
    /// system asks each step in this order and stops at the first that can run, without asking the rest.
    static func tryingOrder(order: [Int], oldestFirst: Bool) -> [Int] {
        oldestFirst ? order
            : (0..<order.count).map { offset in roundRobinStep(last: order[order.count - 1], offset: offset, count: order.count) }
    }

    /// The step round robin tries `offset`-th (from 0) of `count` steps, after step `last` ran. Round robin reads only
    /// the step that ran last, so a running model keeps that one number, not the whole order.
    static func roundRobinStep(last: Int, offset: Int, count: Int) -> Int {
        (last + offset) % count + 1
    }

    /// `order` after `step` ran: it moves to the end, and the others keep their order.
    static func afterRunning(_ step: Int, in order: [Int]) -> [Int] {
        order.filter { other in other != step } + [step]
    }

    // MARK: The decisions of a running model

    /// The most inside steps an application's run takes after its input. A model whose inside steps never stop (a
    /// process that loops forever, two members that answer each other forever) never becomes quiet. The check reports
    /// that as a finding ("every input leads to idle"), and also a model whose longest run is longer than this, so a
    /// model that passes its check never reaches the guard in a state the check reached. The guard is for the rest:
    /// a run from a state the check did not reach stops with an error instead of hanging the application.
    static func maximumInsideSteps() -> Int {
        100_000
    }

    /// Whether a run that has taken `taken` inside steps may take one more. A run that is not `guarded` (the
    /// library's own run of an engine model, whose check proves that it ends) always may.
    static func continuesRun(taken: Int, guarded: Bool) -> Bool {
        !guarded || taken < maximumInsideSteps()
    }

    /// Whether a turn that ran is a step of the run: it changed the state or said something. A turn that waits (a step
    /// that returns `.pending`) does neither; like a stuttering step in the check, it is no step, and a run that took
    /// it would take it for ever.
    static func isMove(changed: Bool, said: Bool) -> Bool {
        changed || said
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

    /// Remove the selected front ID, if any, then insert the next sequence IDs at the append position. The host
    /// uses the same position functions to update its typed message arrays.
    func queueAfter(wire: Int, taking: Int, adding: Int) -> [Int] {
        let current = queueIDs[wire]
        let front = taking == 0 ? 0 : Self.frontIndex(queued: current.count)
        let positions = (1..<current.count + 1).map { position in position }.filter { position in position != front }
        let kept = positions.map { position in current[position - 1] }
        let appended = (0..<adding).map { offset in (sent[wire] + offset) % (capacities[wire] + 1) }
        let insertion = Self.appendIndex(queued: kept.count) - 1
        return (0..<insertion).map { position in kept[position] } + appended
            + (insertion..<kept.count).map { position in kept[position] }
    }

    /// Whether the delivery on `wire` is a step: the receiver takes the front message and the reply on wire `reply`
    /// (zero: none) is admitted after the front message left.
    static func deliveryRuns(_ wire: Int, length: [Int], accepted: Bool, reply: Int, capacities: [Int]) -> Bool {
        let rest = minus(length, one(on: wire, wires: length.count))
        return delivery(queued: length[wire - 1], accepted: accepted) == Delivery.deliver
            && admits(before: rest, after: plus(rest, one(on: reply, wires: length.count)), capacities: capacities)
    }

    /// Whether a process step that can run is a step: the message it sends on wire `reply` (zero: none) is admitted.
    static func processRuns(length: [Int], reply: Int, capacities: [Int]) -> Bool {
        admits(before: length, after: plus(length, one(on: reply, wires: length.count)), capacities: capacities)
    }

    /// The inside steps that are enabled, in order of number. `replies` holds the wire each inside step sends on.
    static func enabledSteps(length: [Int], accepting: Set<Int>, replies: [Int], ready: Set<Int>, processes: Int,
                             capacities: [Int]) -> [Int] {
        (1..<length.count + processes + 1).map { step in step }.filter { step in
            step > length.count
                ? ready.contains(step) && processRuns(length: length, reply: replies[step - 1], capacities: capacities)
                : deliveryRuns(step, length: length, accepted: accepting.contains(step), reply: replies[step - 1],
                               capacities: capacities)
        }
    }

    /// The inside steps enabled now.
    var enabledNow: [Int] {
        Self.enabledSteps(length: length, accepting: accepting, replies: replies, ready: ready, processes: processes,
                          capacities: capacities)
    }

    /// The step a running system takes next, or zero when it is quiet.
    var nextStep: Int { Self.nextToRun(order: order, enabled: enabledNow, oldestFirst: oldestFirst) }

    @Assumption var wellFormed: Bool {
        boxes > 0 && processes >= 0 && senders.count + processes > 0
            && receivers.count == senders.count && capacities.count == senders.count
            && capacities.allSatisfy { capacity in capacity > 0 }
            && senders.allSatisfy { box in box >= 1 && box <= boxes }
            && receivers.allSatisfy { box in box >= 1 && box <= boxes }
    }

    // MARK: The environment: what the boxes answer

    /// An outside input of `box`. Its step requests a message on wire `first`, then on wire `second` (zero: none).
    @Action mutating func input(@In(\Self.boxNumbers) box: Int, @In(\Self.wireOrNothing) first: Int,
                                @In(\Self.wireOrNothing) second: Int) throws {
        try #when(first == 0 || senders[first - 1] == box)
        try #when(second == 0 || senders[second - 1] == box)
        let added = Self.plus(Self.one(on: first, wires: senders.count), Self.one(on: second, wires: senders.count))
        try #when(Self.admits(before: length, after: Self.plus(length, added), capacities: capacities))
        queueIDs = (0..<senders.count).map { wire in queueAfter(wire: wire, taking: 0, adding: added[wire]) }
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

    /// The environment determines whether the front return belongs to a removed caller or a live waiting slot.
    /// Valid retirement and resumption both admit the same FIFO delivery; an invalid address leaves it refused.
    @Action mutating func routeReturn(@In(\Self.wireNumbers) wire: Int, retired: Bool,
                                      operationMatches: Bool, recipientMatches: Bool) throws {
        try #when(length[wire - 1] > 0)
        let route = Self.returnRoute(retired: retired, operationMatches: operationMatches, recipientMatches: recipientMatches)
        // The three independent requirements describe exactly which decisions are legal.
        assert((route == ReturnRoute.retire) == (retired && operationMatches && recipientMatches))
        assert((route == ReturnRoute.resume) == (!retired && operationMatches && recipientMatches))
        assert((route == ReturnRoute.invalid) == (!operationMatches || !recipientMatches))
        if route == ReturnRoute.invalid {
            accepting.remove(wire)
        } else {
            accepting.insert(wire)
        }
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
            : Self.delivery(queued: length[chosen - 1], accepted: accepting.contains(chosen))
        let taken = Self.one(on: decision == Delivery.wait ? 0 : chosen, wires: wires)
        // A delivery the receiver takes and a process step send what the step answers.
        let sending = (chosen > wires || decision == Delivery.deliver) ? replies[chosen - 1] : 0
        let added = Self.one(on: sending, wires: wires)
        lastRemoved = decision == Delivery.wait ? -1
            : queueIDs[chosen - 1][Self.frontIndex(queued: queueIDs[chosen - 1].count) - 1]
        queueIDs = (0..<wires).map { wire in queueAfter(wire: wire, taking: taken[wire], adding: added[wire]) }
        let remaining = Self.minus(length, taken)
        let after = Self.plus(remaining, added)
        ranAdmitted = Self.admits(before: remaining, after: after, capacities: capacities)
        length = after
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
        if chosen > wires {
            let process = chosen - wires - 1
            let previousPhase = progress[process]
            progress[process] = !previousPhase
        }
        ranAccepted = accepting.contains(chosen)
        ranSent = sending
        outcome = chosen > wires ? Outcome.processTurn : Outcome.delivered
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
    // message waits that its receiver refuses (`NoUnacceptedMessage` fails there).
    @Invariant var idleSystemIsQuiet: Bool {
        !Self.isIdle(length: length, enabled: enabledNow, membersIdle: true) || nextStep == 0
    }

    // Holds while no single step sends more than a wire's capacity on it; an outside input here sends two.
    @Invariant var queueWithinCapacity: Bool {
        Self.withinCapacity(length, capacities: capacities)
    }

    // The queued messages are precisely the sequence IDs between the removed and sent counters, in order. A
    // delivery removes the preceding ID, not any other element of that queue. Modulo capacity plus one
    // distinguishes all queued IDs even when a capacity-one wire receives two messages in the same input.
    @Invariant var firstInFirstOut: Bool {
        let queuesInOrder = queueIDs.count == senders.count && (0..<senders.count).allSatisfy { wire in
            let modulus = capacities[wire] + 1
            return queueIDs[wire].count == length[wire]
                && (removed[wire] + length[wire]) % modulus == sent[wire]
                && (0..<length[wire]).allSatisfy { position in
                    queueIDs[wire][position] == (removed[wire] + position) % modulus
                }
        }
        let removedFront = outcome == Outcome.delivered
        let correctRemoval = removedFront ? (ran > 0 && ran <= senders.count
            && lastRemoved == (removed[ran - 1] + capacities[ran - 1]) % (capacities[ran - 1] + 1)) : lastRemoved == -1
        return queuesInOrder && correctRemoval
    }

    // A message leaves its queue only when its receiver takes it.
    @Invariant var removedOnlyByAcceptance: Bool {
        outcome != Outcome.delivered || ranAccepted
    }

    // A pick records admission at the edge where it changes the queues. Later
    // environment inputs cannot alter the evidence for that completed edge.
    @Invariant var insideSendsAreAdmitted: Bool {
        ranAdmitted && (ranSent == 0 || outcome == Outcome.delivered || outcome == Outcome.processTurn)
    }

    // A positive capacity gives each removal counter at least two values. Only
    // delivery advances it, by one modulo capacity + 1. It crosses zero infinitely
    // often exactly when the wire delivers infinitely often. This avoids an extra
    // independent bit per wire, including for odd moduli.
    var phases: [Bool] { removed.map { count in count != 0 } + progress }

    // A continuously enabled step must leave either phase. A step that stops
    // running while enabled eventually remains in one phase, violating leadsTo.
    @Temporal func enabledStepRuns(@In(\Self.insideSteps) step: Int, phase: Bool) -> TemporalProperty {
        .leadsTo(enabledNow.contains(step) && phases[step - 1] == phase,
                 phases[step - 1] != phase || !enabledNow.contains(step))
    }
}
