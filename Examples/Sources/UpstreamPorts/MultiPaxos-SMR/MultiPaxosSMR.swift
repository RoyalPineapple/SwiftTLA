// Replicas elect a leader, recover earlier votes and agree on a log of client commands.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/MultiPaxos-SMR/MultiPaxos.tla
import SwiftTLA
import SwiftTLAMacros

@TLAName("MultiPaxos_MC") @TLAModel
package struct MultiPaxosSMRModel {
    package enum Atom: CaseIterable {
        case s1, s2, s3, w1, r1
    }
    /// A leader, command or stored value: a replica or command atom, or the published sentinel strings.
    package enum Value: Hashable {
        @TLAName("none") case noLeader
        @TLAName("nil") case noValue
        case atom(Atom)
    }
    package struct Vote: Hashable, Sendable { package let bal: Int; package let cmd: Value }
    package enum SlotStatus: String, CaseIterable, Sendable {
        case empty = "Empty", preparing = "Preparing", accepting = "Accepting", committed = "Committed"
    }
    package struct Slot: Hashable, Sendable {
        package let status: SlotStatus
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
    @TLATag("type")
    package enum Message: Hashable {
        @TLAName("Prepare") case prepare(src: Atom, bal: Int)
        @TLAName("PrepareReply") case prepareReply(src: Atom, bal: Int, votes: [Vote])
        @TLAName("Accept") case accept(src: Atom, bal: Int, slot: Int, cmd: Value)
        @TLAName("AcceptReply") case acceptReply(src: Atom, bal: Int, slot: Int)
        @TLAName("CommitNotice") case commitNotice(upto: Int)
    }
    /// The payload of a received `PrepareReply` message.
    package struct PrepareReply: Hashable, Sendable {
        package let src: Atom
        package let bal: Int
        package let votes: [Vote]
    }
    /// The payload of a received `Accept` message.
    package struct Accept: Hashable, Sendable {
        package let src: Atom
        package let bal: Int
        package let slot: Int
        package let cmd: Value
    }
    @TLATag("type")
    package enum Event: Hashable {
        @TLAName("Req") case request(cmd: Atom)
        @TLAName("Ack") case ack(cmd: Atom, val: Value)
    }

    enum Turn: String, CaseIterable {
        case becomeLeader, handlePrepare, handlePrepareReplies, takeRequest, handleAccept, commitNextSlot
    }

    @TLAName("Replicas") package let replicas: Set<Atom>
    @TLAName("Writes") package let writes: Set<Atom>
    @TLAName("Reads") package let reads: Set<Atom>
    @TLAName("MaxBallot") package let maxBallot: Int

    @TLAName("msgs") private(set) package var messages: Set<Message> = Set<Message>()
    private(set) package var node: TotalMap<Atom, Node>
    private(set) package var pending: [Atom]
    private(set) package var observed: [Event] = [Event]()

    init(replicas: Set<Atom>, writes: Set<Atom>, reads: Set<Atom>, maxBallot: Int) {
        self.replicas = replicas
        self.writes = writes
        self.reads = reads
        self.maxBallot = maxBallot
        pending = Self.listing(writes) + Self.listing(reads)
        node = TotalMap(keys: replicas, repeating: Node(leader: Value.noLeader, kvalue: Value.noValue, commitUpTo: 0,
            balPrepared: 0, balMaxKnown: 0,
            insts: Array(repeating: Slot(status: .empty, cmd: Value.noValue, voted: Vote(bal: 0, cmd: Value.noValue)),
                count: writes.union(reads).count)))
    }

    // Upstream's InitPending is the writes in some order followed by the reads in some order, each chosen by
    // `CHOOSE s \in [1..Cardinality(S) -> S] : Range(s) = S`; its comment says any order serves (W.L.O.G.).
    // The published configuration has one write and one read, so the only answer is <<w1, r1>>. For larger sets
    // the port lists each set in `Atom` declaration order.
    private static func listing(_ commands: Set<Atom>) -> [Atom] {
        Atom.allCases.filter { command in commands.contains(command) }
    }

    private var commands: Set<Atom> { writes.union(reads) }
    private var slotCount: Int { commands.count }
    private var slots: ClosedRange<Int> { 1...slotCount }
    private var ballots: ClosedRange<Int> { 1...maxBallot }
    private var majority: Int { replicas.count / 2 + 1 }
    private var validCommands: Set<Value> { Set(commands.map { command in Value.atom(command) }).union([Value.noValue]) }
    private var validValues: Set<Value> { Set(writes.map { write in Value.atom(write) }).union([Value.noValue]) }
    private var validLeaders: Set<Value> { Set(replicas.map { replica in Value.atom(replica) }).union([Value.noLeader]) }
    private var events: Set<Event> { Set(observed) }
    private var requested: Set<Atom> {
        Set(events.compactMap { event -> Atom? in
            if case let .request(cmd) = event { return cmd }
            return nil
        })
    }
    private var acknowledged: Set<Atom> {
        Set(events.compactMap { event -> Atom? in
            if case let .ack(cmd, _) = event { return cmd }
            return nil
        })
    }
    private var terminated: Bool { pending.isEmpty && requested.count == slotCount && acknowledged.count == slotCount }

    @Assumption var validParameters: Bool { replicas.count >= 1 && writes.count >= 1 && maxBallot >= 2 }

    // Writes and Reads are singletons in Small, so their conditional permutation sets are empty.
    @Symmetry var replicaSymmetry: Set<Atom> { replicas }

    // Upstream's Spec has no fairness, so every step may wait forever.
    @TLAName("MultiPaxos") @Process
    private static func replicaLoop(@In(\Self.replicas) replica: Atom) async throws {
        try await rloop(replica)
    }

    @TLAName("rloop")
    @Unfair @Step private mutating func rloop(_ replica: Atom) throws -> Progress<Void> {
        if terminated {
            return .completed()
        } else {
            let current = node[replica]
            let turn = try #oneOf(Turn.allCases)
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
        try #when(current.leader != Value.atom(replica))
        let ballot = try #oneOf(ballots)
        try #when(ballot > current.balMaxKnown)
        try #when(!replicas.contains { source in messages.contains(Self.prepare(source, ballot: ballot)) })
        let reset = Self.resetSlots(current.insts)
        node[replica] = Node(leader: Value.atom(replica), kvalue: current.kvalue, commitUpTo: current.commitUpTo,
            balPrepared: 0, balMaxKnown: ballot, insts: reset)
        messages.formUnion([Self.prepare(replica, ballot: ballot),
            Self.prepareReply(replica, ballot: ballot, votes: Self.votes(current.insts))])
    }

    private mutating func handlePrepare(_ replica: Atom, current: Node) throws {
        let source = try #oneOf(replicas)
        let ballot = try #oneOf(ballots)
        try #when(messages.contains(Self.prepare(source, ballot: ballot)))
        try #when(ballot > current.balMaxKnown)
        let reset = Self.resetSlots(current.insts)
        node[replica] = Node(leader: Value.atom(source), kvalue: current.kvalue, commitUpTo: current.commitUpTo,
            balPrepared: current.balPrepared, balMaxKnown: ballot, insts: reset)
        messages.insert(Self.prepareReply(replica, ballot: ballot, votes: Self.votes(current.insts)))
    }

    private mutating func handlePrepareReplies(_ replica: Atom, current: Node) throws {
        try #when(current.leader == Value.atom(replica) && current.balPrepared == 0)
        let received = Set(messages.compactMap { message -> PrepareReply? in
            guard case let .prepareReply(src, bal, votes) = message else { return nil }
            return PrepareReply(src: src, bal: bal, votes: votes)
        })
        let replies = received.filter { reply in reply.bal == current.balMaxKnown }
        try #when(replies.count >= majority)
        let recovered = Self.recover(replies, count: slotCount)
        let prepared = Self.preparedSlots(current.insts, recovered: recovered, count: slotCount)
        node[replica] = Node(leader: current.leader, kvalue: current.kvalue, commitUpTo: current.commitUpTo,
            balPrepared: current.balMaxKnown, balMaxKnown: current.balMaxKnown, insts: prepared)
        let accepting = Set(slots).filter { index in prepared[index - 1].status == .accepting }
        messages.formUnion(Set(accepting.map { index in
            Self.accept(replica, ballot: current.balMaxKnown, slot: index, command: prepared[index - 1].cmd)
        }))
    }

    private mutating func takeRequest(_ replica: Atom, current: Node) throws {
        try #when(current.leader == Value.atom(replica) && current.balPrepared == current.balMaxKnown)
        let emptySlots = Set(slots).filter { index in current.insts[index - 1].status == .empty }
        let unseen = Set(0..<pending.count).filter { index in
            current.insts.allSatisfy { slot in slot.cmd != Value.atom(pending[index]) }
        }
        try #when(!emptySlots.isEmpty && !unseen.isEmpty)
        let index = #choose(from: emptySlots) { slot in emptySlots.allSatisfy { slot <= $0 } }
        let first = #choose(from: unseen) { position in unseen.allSatisfy { position <= $0 } }
        let command = pending[first]
        let value = Value.atom(command)
        let updated = Slot(status: .accepting, cmd: value, voted: Vote(bal: current.balPrepared, cmd: value))
        let insts = Self.replaceSlot(current.insts, slot: index, with: updated, count: slotCount)
        node[replica] = Node(leader: current.leader, kvalue: current.kvalue, commitUpTo: current.commitUpTo,
            balPrepared: current.balPrepared, balMaxKnown: current.balMaxKnown, insts: insts)
        messages.formUnion([Self.accept(replica, ballot: current.balPrepared, slot: index, command: value),
            Self.acceptReply(replica, ballot: current.balPrepared, slot: index)])
        let request = Event.request(cmd: command)
        if !observed.contains(request) { observed.append(request) }
    }

    private mutating func handleAccept(_ replica: Atom, current: Node) throws {
        let accepts = Set(messages.compactMap { message -> Accept? in
            guard case let .accept(src, bal, slot, cmd) = message else { return nil }
            return Accept(src: src, bal: bal, slot: slot, cmd: cmd)
        })
        let accept = try #oneOf(accepts)
        try #when(accept.bal >= current.balMaxKnown && accept.bal > current.insts[accept.slot - 1].voted.bal)
        let updated = Slot(status: .accepting, cmd: accept.cmd, voted: Vote(bal: accept.bal, cmd: accept.cmd))
        let insts = Self.replaceSlot(current.insts, slot: accept.slot, with: updated, count: slotCount)
        node[replica] = Node(leader: Value.atom(accept.src), kvalue: current.kvalue, commitUpTo: current.commitUpTo,
            balPrepared: current.balPrepared, balMaxKnown: accept.bal, insts: insts)
        messages.insert(Self.acceptReply(replica, ballot: accept.bal, slot: accept.slot))
    }

    private mutating func commitNextSlot(_ replica: Atom, current: Node) throws {
        try #when(current.commitUpTo < slotCount)
        let index = current.commitUpTo + 1
        let slot = current.insts[index - 1]
        try #when(slot.status == .accepting)
        let notice = Self.commitNotice(index)
        if current.leader == Value.atom(replica) {
            try #when(current.balPrepared == current.balMaxKnown)
            let replies = replicas.filter { source in messages.contains(Self.acceptReply(source, ballot: current.balPrepared, slot: index)) }
            try #when(replies.count >= majority)
            // An accepting slot holds a command, never a sentinel.
            switch slot.cmd {
            case .atom(let command):
                let ack = Event.ack(cmd: command, val: current.kvalue)
                if !observed.contains(ack) { observed.append(ack) }
            default:
                break
            }
            pending = pending.filter { command in Value.atom(command) != slot.cmd }
            messages.insert(notice)
        } else {
            try #when(messages.contains(notice))
        }
        let committed = Slot(status: .committed, cmd: slot.cmd, voted: slot.voted)
        let insts = Self.replaceSlot(current.insts, slot: index, with: committed, count: slotCount)
        let value = writes.contains { write in Value.atom(write) == slot.cmd } ? slot.cmd : current.kvalue
        node[replica] = Node(leader: current.leader, kvalue: value, commitUpTo: index,
            balPrepared: current.balPrepared, balMaxKnown: current.balMaxKnown, insts: insts)
    }

    private static func prepare(_ source: Atom, ballot: Int) -> Message {
        Message.prepare(src: source, bal: ballot)
    }

    private static func prepareReply(_ source: Atom, ballot: Int, votes: [Vote]) -> Message {
        Message.prepareReply(src: source, bal: ballot, votes: votes)
    }

    private static func accept(_ source: Atom, ballot: Int, slot: Int, command: Value) -> Message {
        Message.accept(src: source, bal: ballot, slot: slot, cmd: command)
    }

    private static func acceptReply(_ source: Atom, ballot: Int, slot: Int) -> Message {
        Message.acceptReply(src: source, bal: ballot, slot: slot)
    }

    private static func commitNotice(_ index: Int) -> Message {
        Message.commitNotice(upto: index)
    }

    private static func votes(_ insts: [Slot]) -> [Vote] { insts.map { slot in slot.voted } }

    private static func resetSlots(_ insts: [Slot]) -> [Slot] {
        insts.map { slot in
            Slot(status: slot.status == .accepting ? SlotStatus.preparing : slot.status, cmd: slot.cmd, voted: slot.voted)
        }
    }

    private static func recover(_ replies: Set<PrepareReply>, count: Int) -> [Value] {
        (1...count).map { index in Self.recoveredCommand(replies, slot: index) }
    }

    private static func recoveredCommand(_ replies: Set<PrepareReply>, slot: Int) -> Value {
        replies.allSatisfy { reply in reply.votes[slot - 1].bal == 0 } ? Value.noValue :
            #choose(from: replies) { candidate in replies.allSatisfy { other in other.votes[slot - 1].bal <= candidate.votes[slot - 1].bal } }
                .votes[slot - 1].cmd
    }

    private static func preparedSlots(_ insts: [Slot], recovered: [Value], count: Int) -> [Slot] {
        (1...count).map { index in Self.preparedSlot(insts[index - 1], recovered: recovered[index - 1]) }
    }

    private static func preparedSlot(_ slot: Slot, recovered: Value) -> Slot {
        let accepting = slot.status == .preparing || (slot.status == .empty && recovered != Value.noValue)
        return Slot(status: accepting ? SlotStatus.accepting : slot.status, cmd: recovered, voted: slot.voted)
    }

    private static func replaceSlot(_ insts: [Slot], slot: Int, with replacement: Slot, count: Int) -> [Slot] {
        (1...count).map { index in index == slot ? replacement : insts[index - 1] }
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        let goodNodes = replicas.allSatisfy { replica in
            Self.validNode(node[replica], leaders: validLeaders, values: validValues, commands: validCommands,
                slotCount: slotCount, maxBallot: maxBallot)
        }
        let goodMessages = messages.allSatisfy { message in
            Self.validMessage(message, replicas: replicas, commands: commands, slotCount: slotCount, maxBallot: maxBallot)
        }
        let goodEvents = events.allSatisfy { event in
            switch event {
            case .request(let cmd): commands.contains(cmd)
            case .ack(let cmd, let val): commands.contains(cmd) && validValues.contains(val)
            }
        }
        let pendingValues = Set(pending)
        return goodMessages && goodNodes && pending.count <= slotCount && pendingValues.count == pending.count
            && pendingValues.isSubset(of: commands) && observed.count <= 2 * slotCount && events.count == observed.count
            && requested.count >= acknowledged.count && goodEvents
    }

    private static func validNode(_ node: Node, leaders: Set<Value>, values: Set<Value>, commands: Set<Value>,
                                  slotCount: Int, maxBallot: Int) -> Bool {
        leaders.contains(node.leader) && values.contains(node.kvalue) && (0...slotCount).contains(node.commitUpTo)
            && (0...maxBallot).contains(node.balPrepared) && (0...maxBallot).contains(node.balMaxKnown)
            && node.insts.count == slotCount && node.insts.allSatisfy { slot in
                commands.contains(slot.cmd)
                    && (0...maxBallot).contains(slot.voted.bal) && commands.contains(slot.voted.cmd)
            }
    }

    private static func validMessage(_ message: Message, replicas: Set<Atom>, commands: Set<Atom>, slotCount: Int, maxBallot: Int) -> Bool {
        switch message {
        case .prepare(let src, let bal):
            replicas.contains(src) && (1...maxBallot).contains(bal)
        case .prepareReply(let src, let bal, let votes):
            replicas.contains(src) && (1...maxBallot).contains(bal) && votes.count == slotCount && votes.allSatisfy { vote in
                (0...maxBallot).contains(vote.bal) && (vote.cmd == Value.noValue || commands.contains { command in
                    Value.atom(command) == vote.cmd
                })
            }
        case .accept(let src, let bal, let slot, let cmd):
            replicas.contains(src) && (1...maxBallot).contains(bal) && (1...slotCount).contains(slot)
                && commands.contains { command in Value.atom(command) == cmd }
        case .acceptReply(let src, let bal, let slot):
            replicas.contains(src) && (1...maxBallot).contains(bal) && (1...slotCount).contains(slot)
        case .commitNotice(let upto):
            (1...slotCount).contains(upto)
        }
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
        let previous = #choose(from: Set(0..<position)) { candidate in
            (candidate == 0 || writes.contains(order[candidate - 1]))
                && ((candidate + 1)..<position).allSatisfy { subsequent in reads.contains(order[subsequent - 1]) }
        }
        let ack = Self.ackPosition(order[position - 1], in: observed)
        let result = Self.acknowledgedValue(observed[ack - 1])
        return previous == 0 ? result == Value.noValue : result == Value.atom(order[previous - 1])
    }

    /// The value an `Ack` event reports. `ackPosition` only names `Ack` events.
    private static func acknowledgedValue(_ event: Event) -> Value {
        switch event {
        case .ack(_, let val): val
        default: Value.noValue
        }
    }

    private static func ackPosition(_ command: Atom, in observed: [Event]) -> Int {
        #choose(from: Set(1...observed.count)) { index in
            if case .ack(command, _) = observed[index - 1] { return true }
            return false
        }
    }

    private static func requestPosition(_ command: Atom, in observed: [Event]) -> Int {
        #choose(from: Set(1...observed.count)) { index in observed[index - 1] == Event.request(cmd: command) }
    }
}
