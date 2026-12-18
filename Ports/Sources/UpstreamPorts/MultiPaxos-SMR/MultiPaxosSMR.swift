// Replicas elect a leader, recover earlier votes and agree on a log of client commands.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/MultiPaxos-SMR/MultiPaxos.tla
import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "MultiPaxos_MC")
package struct MultiPaxosSMRModel {
    package enum Atom: CaseIterable {
        case s1, s2, s3, w1, r1
    }
    package typealias Value = OneOf<String, Atom>
    package struct Vote: Hashable, Sendable { package let bal: Int; package let cmd: Value }
    package struct Slot: Hashable, Sendable {
        package let status: String
        package let cmd: Value
        package let voted: Vote
    }
    package struct Node: Hashable, Sendable {
        package let leader: Value
        package let kvalue: Value
        package let commitUpTo: Int
        package let balPrepared: Int
        package let balMaxKnown: Int
        package let insts: [Slot]
    }
    package struct Prepare: Hashable, Sendable {
        package let type: String
        package let src: Atom
        package let bal: Int
    }
    package struct PrepareReply: Hashable, Sendable {
        package let type: String
        package let src: Atom
        package let bal: Int
        package let votes: [Vote]
    }
    package struct Accept: Hashable, Sendable {
        package let type: String
        package let src: Atom
        package let bal: Int
        package let slot: Int
        package let cmd: Value
    }
    package typealias PhaseOne = OneOf<Prepare, PrepareReply>
    package struct AcceptReply: Hashable, Sendable {
        package let type: String
        package let src: Atom
        package let bal: Int
        package let slot: Int
    }
    package struct CommitNotice: Hashable, Sendable {
        package let type: String
        package let upto: Int
    }
    package typealias Confirmation = OneOf<AcceptReply, CommitNotice>
    package typealias PhaseTwo = OneOf<Accept, Confirmation>
    package typealias Message = OneOf<PhaseOne, PhaseTwo>
    package struct Request: Hashable, Sendable { package let type: String; package let cmd: Atom }
    package struct Ack: Hashable, Sendable { package let type: String; package let cmd: Atom; package let val: Value }
    package typealias Event = OneOf<Request, Ack>

    enum Turn: String, CaseIterable {
        case becomeLeader, handlePrepare, handlePrepareReplies, takeRequest, handleAccept, commitNextSlot
    }

    @TLAName("Replicas") @TLADomain(Set<Set<Atom>>([Set<Atom>([.s1, .s2, .s3])])) package let replicas: Set<Atom>
    @TLAName("Writes") @TLADomain(Set<Set<Atom>>([Set<Atom>([.w1])])) package let writes: Set<Atom>
    @TLAName("Reads") @TLADomain(Set<Set<Atom>>([Set<Atom>([.r1])])) package let reads: Set<Atom>
    @TLAName("MaxBallot") package let maxBallot: Int

    @TLAName("msgs") private(set) package var messages: Set<Message> = Set<Message>()
    private(set) package var node: [Atom: Node]
    private(set) package var pending: [Atom] = [Atom.w1, Atom.r1]
    private(set) package var observed: [Event] = [Event]()

    init(replicas: Set<Atom>, writes: Set<Atom>, reads: Set<Atom>, maxBallot: Int) {
        self.replicas = replicas
        self.writes = writes
        self.reads = reads
        self.maxBallot = maxBallot
        node = Dictionary(uniqueKeysWithValues: replicas.map { replica in
            (replica, Node(leader: Value.first("none"), kvalue: Value.first("nil"), commitUpTo: 0, balPrepared: 0, balMaxKnown: 0,
                insts: Array(repeating: Slot(status: "Empty", cmd: Value.first("nil"), voted: Vote(bal: 0, cmd: Value.first("nil"))),
                    count: writes.union(reads).count)))
        })
    }

    private var commands: Set<Atom> { writes.union(reads) }
    private var slotCount: Int { commands.count }
    private var slots: ClosedRange<Int> { 1...slotCount }
    private var ballots: ClosedRange<Int> { 1...maxBallot }
    private var majority: Int { replicas.count / 2 + 1 }
    private var validCommands: Set<Value> { Set(commands.map { command in Value.second(command) }).union(Set([Value.first("nil")])) }
    private var validValues: Set<Value> { Set(writes.map { write in Value.second(write) }).union(Set([Value.first("nil")])) }
    private var validLeaders: Set<Value> { Set(replicas.map { replica in Value.second(replica) }).union(Set([Value.first("none")])) }
    private var events: Set<Event> { Set(observed) }
    private var requests: Set<Request> { Set(events.filter { event in event.firstValue != nil }.map { event in event.firstValue! }) }
    private var acknowledgments: Set<Ack> { Set(events.filter { event in event.secondValue != nil }.map { event in event.secondValue! }) }
    private var requested: Set<Atom> { Set(requests.filter { request in request.type == "Req" }.map { request in request.cmd }) }
    private var acknowledged: Set<Atom> { Set(acknowledgments.filter { ack in ack.type == "Ack" }.map { ack in ack.cmd }) }
    private var terminated: Bool { pending.isEmpty && requested.count == slotCount && acknowledged.count == slotCount }

    @Assumption var validParameters: Bool { replicas.count >= 1 && writes.count >= 1 && maxBallot >= 2 }

    // Writes and Reads are singletons in Small, so their conditional permutation sets are empty.
    @Symmetry var replicaSymmetry: Set<Atom> { replicas }

    @Process("MultiPaxos")
    private static func replicaLoop(@In(\Self.replicas) replica: Atom) async throws {
        try await rloop(replica)
    }

    @TLAName("rloop")
    private mutating func rloop(_ replica: Atom) throws -> Progress<Void> {
        if terminated {
            return .completed()
        } else {
            let current = node[replica]!
            let turn = try oneOf(Turn.allCases)
            switch turn {
            case .becomeLeader: try becomeLeader(replica, current: current)
            case .handlePrepare: try handlePrepare(replica, current: current)
            case .handlePrepareReplies: try handlePrepareReplies(replica, current: current)
            case .takeRequest: try takeRequest(replica, current: current)
            case .handleAccept: try handleAccept(replica, current: current)
            case .commitNextSlot: try commitNextSlot(replica, current: current)
            }
            return .pending
        }
    }

    private mutating func becomeLeader(_ replica: Atom, current: Node) throws {
        try require(current.leader != Value.second(replica))
        let ballot = try oneOf(ballots)
        try require(ballot > current.balMaxKnown)
        try require(!replicas.contains { source in messages.contains(Self.prepare(source, ballot: ballot)) })
        let reset = Self.resetSlots(current.insts)
        node[replica] = Node(leader: Value.second(replica), kvalue: current.kvalue, commitUpTo: current.commitUpTo,
            balPrepared: 0, balMaxKnown: ballot, insts: reset)
        messages.formUnion(Set([Self.prepare(replica, ballot: ballot),
            Self.prepareReply(replica, ballot: ballot, votes: Self.votes(current.insts))]))
    }

    private mutating func handlePrepare(_ replica: Atom, current: Node) throws {
        let source = try oneOf(replicas)
        let ballot = try oneOf(ballots)
        try require(messages.contains(Self.prepare(source, ballot: ballot)))
        try require(ballot > current.balMaxKnown)
        let reset = Self.resetSlots(current.insts)
        node[replica] = Node(leader: Value.second(source), kvalue: current.kvalue, commitUpTo: current.commitUpTo,
            balPrepared: current.balPrepared, balMaxKnown: ballot, insts: reset)
        messages.insert(Self.prepareReply(replica, ballot: ballot, votes: Self.votes(current.insts)))
    }

    private mutating func handlePrepareReplies(_ replica: Atom, current: Node) throws {
        try require(current.leader == Value.second(replica) && current.balPrepared == 0)
        let received = Set(messages.filter { message in Self.isPrepareReply(message) }.map { message in message.firstValue!.secondValue! })
        let replies = received.filter { reply in reply.bal == current.balMaxKnown }
        try require(replies.count >= majority)
        let recovered = Self.recover(replies, count: slotCount)
        let prepared = Self.preparedSlots(current.insts, recovered: recovered, count: slotCount)
        node[replica] = Node(leader: current.leader, kvalue: current.kvalue, commitUpTo: current.commitUpTo,
            balPrepared: current.balMaxKnown, balMaxKnown: current.balMaxKnown, insts: prepared)
        let accepting = Set(slots).filter { index in prepared[index - 1].status == "Accepting" }
        messages.formUnion(Set(accepting.map { index in
            Self.accept(replica, ballot: current.balMaxKnown, slot: index, command: prepared[index - 1].cmd)
        }))
    }

    private mutating func takeRequest(_ replica: Atom, current: Node) throws {
        try require(current.leader == Value.second(replica) && current.balPrepared == current.balMaxKnown)
        let emptySlots = Set(slots).filter { index in current.insts[index - 1].status == "Empty" }
        let unseen = Set(0..<pending.count).filter { index in
            current.insts.allSatisfy { slot in slot.cmd != Value.second(pending[index]) }
        }
        try require(!emptySlots.isEmpty && !unseen.isEmpty)
        let index = choose(from: emptySlots) { candidate in emptySlots.allSatisfy { other in candidate <= other } }
        let first = choose(from: unseen) { candidate in unseen.allSatisfy { other in candidate <= other } }
        let command = pending[first]
        let value = Value.second(command)
        let updated = Slot(status: "Accepting", cmd: value, voted: Vote(bal: current.balPrepared, cmd: value))
        let insts = Self.replaceSlot(current.insts, slot: index, with: updated, count: slotCount)
        node[replica] = Node(leader: current.leader, kvalue: current.kvalue, commitUpTo: current.commitUpTo,
            balPrepared: current.balPrepared, balMaxKnown: current.balMaxKnown, insts: insts)
        messages.formUnion(Set([Self.accept(replica, ballot: current.balPrepared, slot: index, command: value),
            Self.acceptReply(replica, ballot: current.balPrepared, slot: index)]))
        let request = Event.first(Request(type: "Req", cmd: command))
        if !observed.contains(request) { observed.append(request) }
    }

    private mutating func handleAccept(_ replica: Atom, current: Node) throws {
        let accepts = Set(messages.filter { message in Self.isAccept(message) }.map { message in message.secondValue!.firstValue! })
        let accept = try oneOf(accepts)
        try require(accept.bal >= current.balMaxKnown && accept.bal > current.insts[accept.slot - 1].voted.bal)
        let updated = Slot(status: "Accepting", cmd: accept.cmd, voted: Vote(bal: accept.bal, cmd: accept.cmd))
        let insts = Self.replaceSlot(current.insts, slot: accept.slot, with: updated, count: slotCount)
        node[replica] = Node(leader: Value.second(accept.src), kvalue: current.kvalue, commitUpTo: current.commitUpTo,
            balPrepared: current.balPrepared, balMaxKnown: accept.bal, insts: insts)
        messages.insert(Self.acceptReply(replica, ballot: accept.bal, slot: accept.slot))
    }

    private mutating func commitNextSlot(_ replica: Atom, current: Node) throws {
        try require(current.commitUpTo < slotCount)
        let index = current.commitUpTo + 1
        let slot = current.insts[index - 1]
        try require(slot.status == "Accepting")
        let notice = Self.commitNotice(index)
        if current.leader == Value.second(replica) {
            try require(current.balPrepared == current.balMaxKnown)
            let replies = replicas.filter { source in messages.contains(Self.acceptReply(source, ballot: current.balPrepared, slot: index)) }
            try require(replies.count >= majority)
            let ack = Event.second(Ack(type: "Ack", cmd: slot.cmd.secondValue!, val: current.kvalue))
            if !observed.contains(ack) { observed.append(ack) }
            pending = pending.filter { command in Value.second(command) != slot.cmd }
            messages.insert(notice)
        } else {
            try require(messages.contains(notice))
        }
        let committed = Slot(status: "Committed", cmd: slot.cmd, voted: slot.voted)
        let insts = Self.replaceSlot(current.insts, slot: index, with: committed, count: slotCount)
        let value = writes.contains { write in Value.second(write) == slot.cmd } ? slot.cmd : current.kvalue
        node[replica] = Node(leader: current.leader, kvalue: value, commitUpTo: index,
            balPrepared: current.balPrepared, balMaxKnown: current.balMaxKnown, insts: insts)
    }

    private static func prepare(_ source: Atom, ballot: Int) -> Message {
        Message.first(PhaseOne.first(Prepare(type: "Prepare", src: source, bal: ballot)))
    }

    private static func prepareReply(_ source: Atom, ballot: Int, votes: [Vote]) -> Message {
        Message.first(PhaseOne.second(PrepareReply(type: "PrepareReply", src: source, bal: ballot, votes: votes)))
    }

    private static func accept(_ source: Atom, ballot: Int, slot: Int, command: Value) -> Message {
        Message.second(PhaseTwo.first(Accept(type: "Accept", src: source, bal: ballot, slot: slot, cmd: command)))
    }

    private static func acceptReply(_ source: Atom, ballot: Int, slot: Int) -> Message {
        Message.second(PhaseTwo.second(Confirmation.first(AcceptReply(type: "AcceptReply", src: source, bal: ballot, slot: slot))))
    }

    private static func commitNotice(_ index: Int) -> Message {
        Message.second(PhaseTwo.second(Confirmation.second(CommitNotice(type: "CommitNotice", upto: index))))
    }

    private static func isPrepare(_ message: Message) -> Bool {
        (message.firstValue != nil) && (message.firstValue!.firstValue != nil)
    }

    private static func isPrepareReply(_ message: Message) -> Bool {
        (message.firstValue != nil) && (message.firstValue!.secondValue != nil)
    }

    private static func isAccept(_ message: Message) -> Bool {
        (message.secondValue != nil) && (message.secondValue!.firstValue != nil)
    }

    private static func isAcceptReply(_ message: Message) -> Bool {
        (message.secondValue != nil) && (message.secondValue!.secondValue != nil)
            && (message.secondValue!.secondValue!.firstValue != nil)
    }

    private static func isCommitNotice(_ message: Message) -> Bool {
        (message.secondValue != nil) && (message.secondValue!.secondValue != nil)
            && (message.secondValue!.secondValue!.secondValue != nil)
    }

    private static func votes(_ insts: [Slot]) -> [Vote] { insts.map { slot in slot.voted } }

    private static func resetSlots(_ insts: [Slot]) -> [Slot] {
        insts.map { slot in
            Slot(status: slot.status == "Accepting" ? "Preparing" : slot.status, cmd: slot.cmd, voted: slot.voted)
        }
    }

    private static func recover(_ replies: Set<PrepareReply>, count: Int) -> [Value] {
        (1...count).map { index in Self.recoveredCommand(replies, slot: index) }
    }

    private static func recoveredCommand(_ replies: Set<PrepareReply>, slot: Int) -> Value {
        replies.allSatisfy { reply in reply.votes[slot - 1].bal == 0 } ? Value.first("nil") :
            choose(from: replies) { candidate in replies.allSatisfy { other in other.votes[slot - 1].bal <= candidate.votes[slot - 1].bal } }
                .votes[slot - 1].cmd
    }

    private static func preparedSlots(_ insts: [Slot], recovered: [Value], count: Int) -> [Slot] {
        (1...count).map { index in Self.preparedSlot(insts[index - 1], recovered: recovered[index - 1]) }
    }

    private static func preparedSlot(_ slot: Slot, recovered: Value) -> Slot {
        let accepting = slot.status == "Preparing" || (slot.status == "Empty" && recovered != Value.first("nil"))
        return Slot(status: accepting ? "Accepting" : slot.status, cmd: recovered, voted: slot.voted)
    }

    private static func replaceSlot(_ insts: [Slot], slot: Int, with replacement: Slot, count: Int) -> [Slot] {
        (1...count).map { index in index == slot ? replacement : insts[index - 1] }
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        let goodNodes = replicas.allSatisfy { replica in
            Self.validNode(node[replica]!, leaders: validLeaders, values: validValues, commands: validCommands,
                slotCount: slotCount, maxBallot: maxBallot)
        }
        let goodMessages = messages.allSatisfy { message in
            Self.validMessage(message, replicas: replicas, commands: commands, slotCount: slotCount, maxBallot: maxBallot)
        }
        let goodRequests = requests.allSatisfy { request in request.type == "Req" && commands.contains(request.cmd) }
        let goodAcks = acknowledgments.allSatisfy { ack in
            ack.type == "Ack" && commands.contains(ack.cmd) && validValues.contains(ack.val)
        }
        let pendingValues = Set(pending)
        return goodMessages && goodNodes && pending.count <= slotCount && pendingValues.count == pending.count
            && pendingValues.isSubset(of: commands) && observed.count <= 2 * slotCount && events.count == observed.count
            && requested.count >= acknowledged.count && goodRequests && goodAcks
    }

    private static func validNode(_ node: Node, leaders: Set<Value>, values: Set<Value>, commands: Set<Value>,
                                  slotCount: Int, maxBallot: Int) -> Bool {
        leaders.contains(node.leader) && values.contains(node.kvalue) && (0...slotCount).contains(node.commitUpTo)
            && (0...maxBallot).contains(node.balPrepared) && (0...maxBallot).contains(node.balMaxKnown)
            && node.insts.count == slotCount && node.insts.allSatisfy { slot in
                Set(["Empty", "Preparing", "Accepting", "Committed"]).contains(slot.status) && commands.contains(slot.cmd)
                    && (0...maxBallot).contains(slot.voted.bal) && commands.contains(slot.voted.cmd)
            }
    }

    private static func validMessage(_ message: Message, replicas: Set<Atom>, commands: Set<Atom>, slotCount: Int, maxBallot: Int) -> Bool {
        (Self.isPrepare(message) && Self.validPrepare(message.firstValue!.firstValue!, replicas: replicas, maxBallot: maxBallot))
            || (Self.isPrepareReply(message) && Self.validPrepareReply(message.firstValue!.secondValue!,
                replicas: replicas, commands: commands, slotCount: slotCount, maxBallot: maxBallot))
            || (Self.isAccept(message) && Self.validAccept(message.secondValue!.firstValue!,
                replicas: replicas, commands: commands, slotCount: slotCount, maxBallot: maxBallot))
            || (Self.isAcceptReply(message) && Self.validAcceptReply(message.secondValue!.secondValue!.firstValue!,
                replicas: replicas, slotCount: slotCount, maxBallot: maxBallot))
            || (Self.isCommitNotice(message) && Self.validCommitNotice(message.secondValue!.secondValue!.secondValue!, slotCount: slotCount))
    }

    private static func validPrepare(_ message: Prepare, replicas: Set<Atom>, maxBallot: Int) -> Bool {
        message.type == "Prepare" && replicas.contains(message.src) && (1...maxBallot).contains(message.bal)
    }

    private static func validPrepareReply(_ message: PrepareReply, replicas: Set<Atom>, commands: Set<Atom>,
                                          slotCount: Int, maxBallot: Int) -> Bool {
        message.type == "PrepareReply" && replicas.contains(message.src) && (1...maxBallot).contains(message.bal)
            && message.votes.count == slotCount && message.votes.allSatisfy { vote in
                (0...maxBallot).contains(vote.bal) && (vote.cmd == Value.first("nil") || commands.contains { command in
                    Value.second(command) == vote.cmd
                })
            }
    }

    private static func validAccept(_ message: Accept, replicas: Set<Atom>, commands: Set<Atom>, slotCount: Int, maxBallot: Int) -> Bool {
        message.type == "Accept" && replicas.contains(message.src) && (1...maxBallot).contains(message.bal)
            && (1...slotCount).contains(message.slot) && commands.contains { command in Value.second(command) == message.cmd }
    }

    private static func validAcceptReply(_ message: AcceptReply, replicas: Set<Atom>, slotCount: Int, maxBallot: Int) -> Bool {
        message.type == "AcceptReply" && replicas.contains(message.src) && (1...maxBallot).contains(message.bal)
            && (1...slotCount).contains(message.slot)
    }

    private static func validCommitNotice(_ message: CommitNotice, slotCount: Int) -> Bool {
        message.type == "CommitNotice" && (1...slotCount).contains(message.upto)
    }

    @TLAName("Linearizability") @Invariant var linearizability: Bool {
        !terminated || Array.all(of: commands, counts: slotCount...slotCount).contains { order in
            Set(order) == commands
                && slots.allSatisfy { position in
                    Self.matchesReplay(order, at: position, observed: observed, writes: writes, reads: reads)
                }
                && slots.allSatisfy { later in
                    (1...later).allSatisfy { earlier in
                        Self.ackPosition(order[later - 1], in: observed) >= Self.requestPosition(order[earlier - 1], in: observed)
                    }
                }
        }
    }

    private static func matchesReplay(_ order: [Atom], at position: Int, observed: [Event], writes: Set<Atom>, reads: Set<Atom>) -> Bool {
        let previous = choose(from: Set(0..<position)) { candidate in
            (candidate == 0 || writes.contains(order[candidate - 1]))
                && ((candidate + 1)..<position).allSatisfy { subsequent in reads.contains(order[subsequent - 1]) }
        }
        let ack = Self.ackPosition(order[position - 1], in: observed)
        let result = observed[ack - 1].secondValue!.val
        return previous == 0 ? result == Value.first("nil") : result == Value.second(order[previous - 1])
    }

    private static func ackPosition(_ command: Atom, in observed: [Event]) -> Int {
        choose(from: Set(1...observed.count)) { index in
            (observed[index - 1].secondValue != nil) && observed[index - 1].secondValue!.type == "Ack"
                && observed[index - 1].secondValue!.cmd == command
        }
    }

    private static func requestPosition(_ command: Atom, in observed: [Event]) -> Int {
        choose(from: Set(1...observed.count)) { index in observed[index - 1] == Event.first(Request(type: "Req", cmd: command)) }
    }
}

package enum MultiPaxosSMRChecks {
    package typealias Run = MultiPaxosSMRModel.Machine.ValidationScenario

    package static var small: Run {
        get throws {
            try .run("Small",
                     configuration: .init(replicas: [.s1, .s2, .s3], writes: [.w1], reads: [.r1], maxBallot: 2),
                     checking: [.TypeOK, .Linearizability],
                     symmetry: .replicaSymmetry)
        }
    }
}
