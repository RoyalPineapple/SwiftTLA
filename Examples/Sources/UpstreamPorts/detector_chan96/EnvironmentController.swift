// An eventually perfect failure detector (Chandra and Toueg 1996) under partial synchrony: correct processes send
// "alive" messages and suspect peers they have not heard from, while an environment ages messages in transit,
// ticks a global clock and crashes at most T processes.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/detector_chan96/EnvironmentController.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("EnvironmentController") @TLAModel
package struct EnvironmentControllerModel {
    package enum MessageType: String, CaseIterable, Sendable {
        case alive
    }

    package struct Message: Hashable, Sendable {
        package let from: Int
        package let to: Int
        package let type: MessageType
    }

    /// A message in transit with how many global ticks it has waited.
    package struct Box: Hashable, Sendable {
        package let content: Message
        package let age: Int
    }

    /// The last transition a process took in the current global tick.
    package enum Move: String, CaseIterable, Sendable {
        case no = "NO", initial = "INIT", send = "SEND", receive = "RECEIVE", predict = "PREDICT", crash = "CRASH"
    }

    @TLAName("N") package let processCount: Int
    @TLAName("T") package let maximumFailures: Int
    package let d0: Int
    @TLAName("SendPoint") package let sendPoint: Int
    @TLAName("PredictPoint") package let predictPoint: Int
    @TLAName("DELTA") package let messageDelay: Int
    @TLAName("PHI") package let relativeSpeed: Int

    private(set) package var inTransit: Set<Box> = []
    private(set) package var inDelivery: Set<Message> = []
    private(set) package var suspected: TotalMap<Int, Set<Int>>
    private(set) package var delta: TotalMap<Int, TotalMap<Int, Int>>
    private(set) package var fromLastHeard: TotalMap<Int, TotalMap<Int, Int>>
    private(set) package var localClock: TotalMap<Int, Int>
    private(set) package var outgoingMessages: TotalMap<Int, Set<Message>>
    private(set) package var procPause: TotalMap<Int, Int>
    private(set) package var moved: TotalMap<Int, Move>
    private(set) package var failed: TotalMap<Int, Bool>
    @TLAName("F") private(set) package var failures = 0

    init(processCount: Int, maximumFailures: Int, d0: Int, sendPoint: Int, predictPoint: Int,
         messageDelay: Int, relativeSpeed: Int) {
        self.processCount = processCount
        self.maximumFailures = maximumFailures
        self.d0 = d0
        self.sendPoint = sendPoint
        self.predictPoint = predictPoint
        self.messageDelay = messageDelay
        self.relativeSpeed = relativeSpeed
        suspected = TotalMap(keys: 1...processCount, repeating: Set<Int>())
        delta = TotalMap(keys: 1...processCount, repeating: TotalMap(keys: 1...processCount, repeating: d0))
        fromLastHeard = TotalMap(keys: 1...processCount, repeating: TotalMap(keys: 1...processCount, repeating: 0))
        localClock = TotalMap(keys: 1...processCount, repeating: 0)
        outgoingMessages = TotalMap(keys: 1...processCount, repeating: Set<Message>())
        procPause = TotalMap(keys: 1...processCount, repeating: 0)
        moved = TotalMap(keys: 1...processCount, repeating: Move.initial)
        failed = TotalMap(keys: 1...processCount, repeating: false)
    }

    var processes: ClosedRange<Int> { 1...processCount }

    var cycle: Int { sendPoint * predictPoint * relativeSpeed }
    /// The published `K`, `maxAge` and `maxDelta`: estimated bounds on message age and time-out intervals.
    var maxAge: Int { (cycle / messageDelay + 1) * cycle }
    var maxDelta: Int { maxAge }

    @Assumption var distinctOperationPoints: Bool {
        0 < predictPoint && 0 < sendPoint && predictPoint % sendPoint != 0 && sendPoint % predictPoint != 0
    }

    // MARK: The environment

    @TLAName("Crash") @Action mutating func crash(@In(\Self.processes) i: Int) throws {
        try #when(!failed[i])
        try #when(failures < maximumFailures)
        try #when(partiallySynchronous(failed: failing(i), moved: moving(i, Move.crash), inTransit: inTransit,
                                       pause: pausing(i, -1)))
        failed[i] = true
        failures += 1
        moved[i] = Move.crash
        procPause[i] = -1
    }

    /// A tick of the global clock: every message in transit ages and every correct process starts a new pause.
    @TLAName("EnvTick") @Action mutating func envTick() throws {
        try #when(processes.contains { p in moved[p] != Move.crash && moved[p] != Move.no })
        try #when(partiallySynchronous(failed: failed, moved: stillMoves, inTransit: aged, pause: ticked))
        inTransit = aged
        inDelivery = []
        moved = stillMoves
        procPause = ticked
    }

    /// Messages to a crashed process still leave the channel, so their ages stay bounded.
    @TLAName("DeliverToCrashed") @Action mutating func deliverToCrashed(@In(\Self.processes) i: Int) throws {
        try #when(failed[i])
        let boxes = try #oneOf(Set.all(subsetsOf: addressed(to: i)))
        let remaining = inTransit.filter { box in !boxes.contains(box) }
        try #when(partiallySynchronous(failed: failed, moved: moved, inTransit: remaining, pause: procPause))
        deliver(boxes)
    }

    @TLAName("Predict") @Action mutating func predict(@In(\Self.processes) i: Int) throws {
        try #when(isIdle(i))
        try #when(localClock[i] % predictPoint == 0 && localClock[i] % sendPoint != 0)
        try #when(partiallySynchronous(failed: failed, moved: moving(i, Move.predict), inTransit: inTransit,
                                       pause: pausing(i, 0)))
        beginTurn(i, Move.predict)
        tickLocally(i)
        suspected[i].formUnion(Set(processes.filter { j in fromLastHeard[i][j] > delta[i][j] }))
        advanceSilence(i)
    }

    @TLAName("SendAlive") @Action mutating func sendAlive(@In(\Self.processes) i: Int) throws {
        try #when(isIdle(i))
        try #when(localClock[i] % predictPoint != 0 && localClock[i] % sendPoint == 0)
        let alive = Set(processes.map { receiver in Message(from: i, to: receiver, type: MessageType.alive) })
        let sent = Set(alive.filter { message in !failed[message.to] }.map { message in Box(content: message, age: 0) })
        let transitAfter = inTransit.union(sent)
        try #when(partiallySynchronous(failed: failed, moved: moving(i, Move.send), inTransit: transitAfter,
                                       pause: pausing(i, 0)))
        beginTurn(i, Move.send)
        tickLocally(i)
        outgoingMessages[i] = alive
        advanceSilence(i)
        inTransit = transitAfter
        inDelivery = []
    }

    @TLAName("Receive") @Action mutating func receive(@In(\Self.processes) i: Int) throws {
        try #when(isIdle(i))
        let clock = localClock[i]
        try #when((clock % predictPoint == 0) == (clock % sendPoint == 0))
        let boxes = try #oneOf(Set.all(subsetsOf: addressed(to: i)))
        let remaining = inTransit.filter { box in !boxes.contains(box) }
        try #when(partiallySynchronous(failed: failed, moved: moving(i, Move.receive), inTransit: remaining,
                                       pause: pausing(i, 0)))
        beginTurn(i, Move.receive)
        deliver(boxes)
        tickLocally(i)
        let heard = Set(inDelivery.map { message in message.from })
        let silence = fromLastHeard[i]
        let timeouts = delta[i]
        let suspects = suspected[i]
        fromLastHeard[i] = TotalMap(keys: processes) { j in
            heard.contains(j) ? 0 : (!suspects.contains(j) && silence[j] <= timeouts[j] ? silence[j] + 1 : silence[j])
        }
        delta[i] = TotalMap(keys: processes) { j in suspects.contains(j) && heard.contains(j) ? timeouts[j] + 1 : timeouts[j] }
        suspected[i].subtract(heard)
    }

    /// A correct process that has not moved in this global tick may take its turn.
    func isIdle(_ i: Int) -> Bool { !failed[i] && moved[i] == Move.no }

    /// Every process's last move once `i` has taken `move`.
    func moving(_ i: Int, _ move: Move) -> TotalMap<Int, Move> { TotalMap(keys: processes) { p in p == i ? move : moved[p] } }

    /// Every process's pause once `i`'s has become `pause`.
    func pausing(_ i: Int, _ pause: Int) -> TotalMap<Int, Int> { TotalMap(keys: processes) { p in p == i ? pause : procPause[p] } }

    /// Who has failed once `i` crashes.
    func failing(_ i: Int) -> TotalMap<Int, Bool> { TotalMap(keys: processes) { p in p == i || failed[p] } }

    /// A global tick ages every message in transit, clears every move and lengthens every correct process's pause.
    var aged: Set<Box> { Set(inTransit.map { box in Box(content: box.content, age: box.age + 1) }) }
    var stillMoves: TotalMap<Int, Move> { TotalMap(keys: processes, repeating: Move.no) }
    var ticked: TotalMap<Int, Int> { TotalMap(keys: processes) { i in failed[i] ? -1 : procPause[i] + 1 } }

    private mutating func beginTurn(_ i: Int, _ move: Move) {
        procPause[i] = 0
        moved[i] = move
    }

    /// `i` has gone one more step without hearing from each peer it has not yet timed out.
    private mutating func advanceSilence(_ i: Int) {
        let silence = fromLastHeard[i]
        let timeouts = delta[i]
        fromLastHeard[i] = TotalMap(keys: processes) { j in silence[j] <= timeouts[j] ? silence[j] + 1 : silence[j] }
    }

    /// The boxes in transit to `receiver`; the channel hands any subset of them over in one transition.
    func addressed(to receiver: Int) -> Set<Box> { inTransit.filter { box in box.content.to == receiver } }

    private mutating func deliver(_ boxes: Set<Box>) {
        inDelivery = Set(boxes.map { box in box.content })
        inTransit.subtract(boxes)
    }

    /// The local clock restarts once it has passed every time-out, the send point and the predict point.
    private mutating func tickLocally(_ i: Int) {
        let clock = localClock[i]
        let passedAll = processes.allSatisfy { j in delta[i][j] < clock } && sendPoint < clock && predictPoint < clock
        localClock[i] = passedAll ? 0 : clock + 1
    }

    /// The published DELTAConstraint and PHIConstraint, on the state a step leaves behind: every step checks them
    /// on its results before it writes any.
    func partiallySynchronous(failed: TotalMap<Int, Bool>, moved: TotalMap<Int, Move>, inTransit: Set<Box>,
                              pause: TotalMap<Int, Int>) -> Bool {
        processes.allSatisfy { i in
            failed[i] || ((moved[i] != Move.receive
                || inTransit.allSatisfy { box in box.content.to != i || box.age <= messageDelay })
                && pause[i] <= relativeSpeed)
        }
    }

    @Fairness var progress: FairnessRule<Action> {
        .weak(anyOf: [.envTick, .deliverToCrashed, .predict, .sendAlive, .receive])
    }

    // MARK: Claims

    func isMessage(_ message: Message) -> Bool { processes.contains(message.from) && processes.contains(message.to) }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        let processSet = Set(processes)
        return inTransit.allSatisfy { box in isMessage(box.content) }
            && inDelivery.allSatisfy { message in isMessage(message) }
            && Set(fromLastHeard.keys) == processSet && fromLastHeard.values.allSatisfy { row in Set(row.keys) == processSet }
            && Set(delta.keys) == processSet && delta.values.allSatisfy { row in Set(row.keys) == processSet }
            && Set(suspected.keys) == processSet && suspected.values.allSatisfy { s in s.isSubset(of: processSet) }
            && Set(outgoingMessages.keys) == processSet
            && outgoingMessages.values.allSatisfy { messages in messages.allSatisfy { message in isMessage(message) } }
            && Set(procPause.keys) == processSet
            && procPause.values.allSatisfy { pause in pause == -1 || (0...relativeSpeed).contains(pause) }
            && processes.allSatisfy { i in failed[i] == (procPause[i] == -1) }
            && Set(failed.keys) == processSet
            && Set(moved.keys) == processSet
            && (0...maximumFailures).contains(failures)
            && processes.allSatisfy { i in processes.allSatisfy { j in 0 <= delta[i][j] && delta[i][j] <= maxDelta } }
            && inTransit.allSatisfy { box in 0 <= box.age && box.age <= maxAge }
            && processes.allSatisfy { i in processes.allSatisfy { j in fromLastHeard[i][j] <= maxAge } }
    }

    /// Eventually every crashed process is permanently suspected by every correct process.
    @TLAName("StrongCompleteness") @EventuallyAlways var strongCompleteness: Bool {
        processes.allSatisfy { j in
            !failed[j] || processes.allSatisfy { i in failed[i] || suspected[i].contains(j) }
        }
    }

    /// Eventually no correct process suspects a correct process.
    @TLAName("EventuallyStrongAccuracy") @EventuallyAlways var eventuallyStrongAccuracy: Bool {
        processes.allSatisfy { i in
            processes.allSatisfy { j in failed[i] || failed[j] || !suspected[i].contains(j) }
        }
    }
}
