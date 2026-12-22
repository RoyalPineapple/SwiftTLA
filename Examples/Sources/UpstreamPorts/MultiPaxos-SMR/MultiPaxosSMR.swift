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
        package var status: SlotStatus
        package var cmd: Value
        package var voted: Vote
    }
    package struct Node: Hashable, Sendable {
        package var leader: Value
        package var kvalue: Value
        package var commitUpTo: Int
        package var balPrepared: Int
        package var balMaxKnown: Int
        package var insts: [Slot]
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

    /// The branches of upstream's `either` in `rloop`, one for each macro.
    enum Turn: String, CaseIterable {
        case becomeLeader, handlePrepare, handlePrepareReplies, takeNewRequest, handleAccept, handleAcceptReplies,
             handleCommitNotice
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
        node = TotalMap(keys: replicas, repeating: Node(leader: Value.noLeader, kvalue: Value.noValue, commitUpTo: 0,
            balPrepared: 0, balMaxKnown: 0,
            insts: Array(repeating: Slot(status: .empty, cmd: Value.noValue, voted: Vote(bal: 0, cmd: Value.noValue)),
                count: writes.union(reads).count)))
        pending = Self.initialPending(writes, reads)
    }

    /// Upstream `InitPending`: the writes, then the reads. Within each kind the commands are symmetric, so any order
    /// would do; upstream takes the one `CHOOSE` picks.
    @TLAName("InitPending")
    private static func initialPending(_ writes: Set<Atom>, _ reads: Set<Atom>) -> [Atom] {
        ordering(of: writes) + ordering(of: reads)
    }

    /// Upstream `CHOOSE s \in [1..Cardinality(S) -> S] : Range(s) = S`: the members of `commands` in one order.
    private static func ordering(of commands: Set<Atom>) -> [Atom] {
        #choose(from: Array.all(of: commands, counts: [commands.count])) { order in Set(order) == commands }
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

    // Each branch reads the replica's node as it stood when the turn began, as upstream's simultaneous `||`
    // assignments do, and writes the fields upstream assigns.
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
            case .takeNewRequest: try takeNewRequest(replica, current: current)
            case .handleAccept: try handleAccept(replica, current: current)
            case .handleAcceptReplies: try handleAcceptReplies(replica, current: current)
            case .handleCommitNotice: try handleCommitNotice(replica, current: current)
            }
            return .pending
        }
    }

    /// A replica that is not the leader picks a fresh ballot, restarts its accepting slots and asks for votes.
    private mutating func becomeLeader(_ replica: Atom, current: Node) throws {
        try #when(current.leader != .atom(replica))
        let ballot = try #oneOf(ballots)
        try #when(ballot > current.balMaxKnown)
        // No replica has sent a Prepare at this ballot, so each ballot has at most one leader.
        try #when(!replicas.contains { source in messages.contains(.prepare(src: source, bal: ballot)) })
        node[replica].leader = .atom(replica)
        node[replica].balPrepared = 0
        node[replica].balMaxKnown = ballot
        node[replica].insts = Self.resetAccepting(current.insts)
        messages.insert(.prepare(src: replica, bal: ballot))
        messages.insert(.prepareReply(src: replica, bal: ballot, votes: Self.votes(current.insts)))
    }

    /// A replica follows a Prepare at a ballot above any it knows and replies with its votes.
    private mutating func handlePrepare(_ replica: Atom, current: Node) throws {
        let source = try #oneOf(replicas)
        let ballot = try #oneOf(ballots)
        try #when(messages.contains(.prepare(src: source, bal: ballot)))
        try #when(ballot > current.balMaxKnown)
        node[replica].leader = .atom(source)
        node[replica].balMaxKnown = ballot
        node[replica].insts = Self.resetAccepting(current.insts)
        messages.insert(.prepareReply(src: replica, bal: ballot, votes: Self.votes(current.insts)))
    }

    /// A leader with a majority of replies at its ballot adopts the highest voted command of each slot and asks
    /// the replicas to accept every slot that holds one.
    private mutating func handlePrepareReplies(_ replica: Atom, current: Node) throws {
        try #when(current.leader == .atom(replica) && current.balPrepared == 0)
        let received = Set(messages.compactMap { message -> PrepareReply? in
            guard case let .prepareReply(src, bal, votes) = message else { return nil }
            return PrepareReply(src: src, bal: bal, votes: votes)
        })
        let replies = received.filter { reply in reply.bal == current.balMaxKnown }
        try #when(replies.count >= majority)
        let recovered = Self.recover(replies, count: slotCount)
        let prepared = Self.preparedSlots(current.insts, recovered: recovered, count: slotCount)
        node[replica].balPrepared = current.balMaxKnown
        node[replica].insts = prepared
        let accepting = Set(slots).filter { index in prepared[index - 1].status == .accepting }
        messages.formUnion(Set(accepting.map { index in
            Message.accept(src: replica, bal: current.balMaxKnown, slot: index, cmd: prepared[index - 1].cmd)
        }))
    }

    /// A prepared leader puts the first pending command it has not placed into its first empty slot.
    private mutating func takeNewRequest(_ replica: Atom, current: Node) throws {
        try #when(current.leader == .atom(replica) && current.balPrepared == current.balMaxKnown)
        let emptySlots = Set(slots).filter { index in current.insts[index - 1].status == .empty }
        let unseen = Set(0..<pending.count).filter { index in
            current.insts.allSatisfy { slot in slot.cmd != .atom(pending[index]) }
        }
        try #when(!emptySlots.isEmpty && !unseen.isEmpty)
        let index = #choose(from: emptySlots) { slot in emptySlots.allSatisfy { slot <= $0 } }
        let first = #choose(from: unseen) { position in unseen.allSatisfy { position <= $0 } }
        let command = pending[first]
        let value = Value.atom(command)
        node[replica].insts[index - 1] = Slot(status: .accepting, cmd: value,
            voted: Vote(bal: current.balPrepared, cmd: value))
        messages.insert(.accept(src: replica, bal: current.balPrepared, slot: index, cmd: value))
        messages.insert(.acceptReply(src: replica, bal: current.balPrepared, slot: index))
        observe(.request(cmd: command))
    }

    /// A replica votes for an Accept at a ballot no lower than any it knows and above its vote in that slot.
    private mutating func handleAccept(_ replica: Atom, current: Node) throws {
        let accepts = Set(messages.compactMap { message -> Accept? in
            guard case let .accept(src, bal, slot, cmd) = message else { return nil }
            return Accept(src: src, bal: bal, slot: slot, cmd: cmd)
        })
        let accept = try #oneOf(accepts)
        try #when(accept.bal >= current.balMaxKnown && accept.bal > current.insts[accept.slot - 1].voted.bal)
        node[replica].leader = .atom(accept.src)
        node[replica].balMaxKnown = accept.bal
        node[replica].insts[accept.slot - 1] = Slot(status: .accepting, cmd: accept.cmd,
            voted: Vote(bal: accept.bal, cmd: accept.cmd))
        messages.insert(.acceptReply(src: replica, bal: accept.bal, slot: accept.slot))
    }

    /// A prepared leader commits its next slot once a majority accepted it, answers the client and tells the
    /// followers. Upstream also commits only the slot after `commitUpTo`.
    private mutating func handleAcceptReplies(_ replica: Atom, current: Node) throws {
        try #when(current.leader == .atom(replica) && current.balPrepared == current.balMaxKnown)
        try #when(current.commitUpTo < slotCount)
        let index = current.commitUpTo + 1
        let slot = current.insts[index - 1]
        try #when(slot.status == .accepting)
        let replies = replicas.filter { source in
            messages.contains(.acceptReply(src: source, bal: current.balPrepared, slot: index))
        }
        try #when(replies.count >= majority)
        // Upstream's TypeOK holds only if every acknowledged command is a command, so a committed slot never holds
        // the "nil" sentinel.
        let command = #choose(from: commands) { candidate in slot.cmd == .atom(candidate) }
        observe(.ack(cmd: command, val: current.kvalue))
        pending = pending.filter { other in other != command }
        messages.insert(.commitNotice(upto: index))
        commit(replica, slot: index, current: current)
    }

    /// A follower commits its next slot once the leader has announced it.
    private mutating func handleCommitNotice(_ replica: Atom, current: Node) throws {
        try #when(current.leader != .atom(replica))
        try #when(current.commitUpTo < slotCount)
        let index = current.commitUpTo + 1
        try #when(current.insts[index - 1].status == .accepting)
        try #when(messages.contains(.commitNotice(upto: index)))
        commit(replica, slot: index, current: current)
    }

    /// Marks slot `index` committed and applies its command: a write replaces the stored value, a read leaves it.
    private mutating func commit(_ replica: Atom, slot index: Int, current: Node) {
        let command = current.insts[index - 1].cmd
        node[replica].insts[index - 1].status = .committed
        node[replica].commitUpTo = index
        node[replica].kvalue = writes.contains { write in Value.atom(write) == command } ? command : current.kvalue
    }

    /// Upstream `Observe`: appends a client event the first time it happens.
    private mutating func observe(_ event: Event) {
        if !observed.contains(event) { observed.append(event) }
    }

    private static func votes(_ insts: [Slot]) -> [Vote] { insts.map { slot in slot.voted } }

    /// A new ballot reopens every accepting slot for preparing.
    private static func resetAccepting(_ insts: [Slot]) -> [Slot] {
        insts.map { slot in
            Slot(status: slot.status == .accepting ? SlotStatus.preparing : slot.status, cmd: slot.cmd, voted: slot.voted)
        }
    }

    private static func recover(_ replies: Set<PrepareReply>, count: Int) -> [Value] {
        (1...count).map { index in Self.recoveredCommand(replies, slot: index) }
    }

    /// Upstream `PeakVotedCmd`: the command voted at the highest ballot in `slot`, or "nil" if nobody voted.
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

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        let goodNodes = replicas.allSatisfy { replica in isValidNode(node[replica]) }
        let goodMessages = messages.allSatisfy { message in isValidMessage(message) }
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

    /// Upstream `NodeStates`.
    private func isValidNode(_ nodeState: Node) -> Bool {
        validLeaders.contains(nodeState.leader) && validValues.contains(nodeState.kvalue)
            && (0...slotCount).contains(nodeState.commitUpTo)
            && (0...maxBallot).contains(nodeState.balPrepared) && (0...maxBallot).contains(nodeState.balMaxKnown)
            && nodeState.insts.count == slotCount && nodeState.insts.allSatisfy { slot in
                validCommands.contains(slot.cmd)
                    && (0...maxBallot).contains(slot.voted.bal) && validCommands.contains(slot.voted.cmd)
            }
    }

    /// Upstream `Messages`.
    private func isValidMessage(_ message: Message) -> Bool {
        switch message {
        case .prepare(let src, let bal):
            replicas.contains(src) && (1...maxBallot).contains(bal)
        case .prepareReply(let src, let bal, let votes):
            replicas.contains(src) && (1...maxBallot).contains(bal) && votes.count == slotCount && votes.allSatisfy { vote in
                (0...maxBallot).contains(vote.bal) && validCommands.contains(vote.cmd)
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
                && slots.allSatisfy { position in matchesReplay(order, at: position) }
                && slots.allSatisfy { later in
                    (1...later).allSatisfy { earlier in
                        ackPosition(order[later - 1]) >= requestPosition(order[earlier - 1])
                    }
                }
        }
    }

    /// Upstream `ResultOfCmd(c) = LastWriteBefore(order, j)`: the command at `position` returned the value of the
    /// last write before it in `order`, or "nil" if there is none.
    private func matchesReplay(_ order: [Atom], at position: Int) -> Bool {
        let previous = #choose(from: Set(0..<position)) { candidate in
            (candidate == 0 || writes.contains(order[candidate - 1]))
                && ((candidate + 1)..<position).allSatisfy { subsequent in reads.contains(order[subsequent - 1]) }
        }
        let result = Self.acknowledgedValue(observed[ackPosition(order[position - 1]) - 1])
        return previous == 0 ? result == .noValue : result == .atom(order[previous - 1])
    }

    /// The value an `Ack` event reports. `ackPosition` only names `Ack` events.
    private static func acknowledgedValue(_ event: Event) -> Value {
        switch event {
        case .ack(_, let val): val
        default: Value.noValue
        }
    }

    /// Upstream `AckPosOfCmd`.
    private func ackPosition(_ command: Atom) -> Int {
        #choose(from: Set(1...observed.count)) { index in
            if case .ack(command, _) = observed[index - 1] { return true }
            return false
        }
    }

    /// Upstream `ReqPosOfCmd`.
    private func requestPosition(_ command: Atom) -> Int {
        #choose(from: Set(1...observed.count)) { index in observed[index - 1] == .request(cmd: command) }
    }
}
