// Crash-tolerant consensus in one communication step: decide at once when enough proposals agree, else fall back.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/c1cs/c1cs.tla
import SwiftTLA
import SwiftTLAMacros

@TLAName("c1cs") @TLAModel
package struct ConsensusInOneStepModel {
    package enum Value: CaseIterable, Sendable {
        case v1, v2
        @TLAName("Bottom") case bottom
    }

    package enum Location: String, CaseIterable, Sendable {
        case propose = "PROPOSE", decide = "DECIDE", call = "CALL", crash = "CRASH", done = "DONE"
    }

    @TLATag("type")
    package enum Message: Hashable, Sendable {
        @TLAName("Proposed") case proposed(value: Value, sndr: Int)
        @TLAName("Decision") case decision(value: Value, sndr: Int)
    }

    @TLAName("N") package let processCount: Int
    @TLAName("T") package let tolerance: Int
    @TLAName("F") package let crashLimit: Int
    package let values: Set<Value>

    @TLAName("pc") private(set) package var location: TotalMap<Int, Location>
    /// Each process's preferred value, upstream `v`.
    @TLAName("v") private(set) package var preference: TotalMap<Int, Value>
    @TLAName("dValue") private(set) package var decided: TotalMap<Int, Value>
    @TLAName("bcastMsg") private(set) package var broadcast: Set<Message> = []
    @TLAName("rcvdMsg") private(set) package var received: TotalMap<Int, Set<Message>>

    init(processCount: Int, tolerance: Int, crashLimit: Int, values: Set<Value>) {
        self.processCount = processCount
        self.tolerance = tolerance
        self.crashLimit = crashLimit
        self.values = values
        location = TotalMap(keys: 1...processCount, repeating: Location.propose)
        preference = #anyOf(TotalMap.all(from: 1...processCount, to: values))
        decided = TotalMap(keys: 1...processCount, repeating: Value.bottom)
        received = TotalMap(keys: 1...processCount, repeating: Set<Message>())
    }

    @Assumption var validBounds: Bool {
        3 * tolerance < processCount && 0 <= crashLimit && crashLimit <= tolerance && 0 < processCount
    }

    var processes: Set<Int> { Set(1...processCount) }

    /// Upstream `msg \in Msg`: a proposal or decision of a configured value from some process.
    func isMessage(_ message: Message) -> Bool {
        values.contains(payload(of: message)) && processes.contains(sender(of: message))
    }

    func proposalsReceived(at process: Int) -> Int {
        received[process].filter { message in !isDecision(message) }.count
    }

    func proposalCount(at process: Int, for value: Value) -> Int {
        received[process].filter { message in !isDecision(message) && payload(of: message) == value }.count
    }

    /// The values of the decisions `process` has received.
    func receivedDecisions(at process: Int) -> Set<Value> {
        Set(received[process].filter { message in isDecision(message) }.map { message in payload(of: message) })
    }

    /// Upstream's guard on `Crash(i)`: fewer than `F` processes have not crashed.
    @TLAName("Crash") @Action mutating func crash(@In(\Self.processes) process: Int) throws {
        try #when(processes.filter { other in location[other] != .crash }.count < crashLimit)
        try #when(location[process] != .crash)
        location[process] = .crash
    }

    @TLAName("Receive") @Action mutating func receive(@In(\Self.processes) process: Int) throws {
        try #when(location[process] != .crash)
        let message = try #oneOf(broadcast.subtracting(received[process]))
        received[process].insert(message)
    }

    @TLAName("Propose") @Action mutating func propose(@In(\Self.processes) process: Int) throws {
        try #when(location[process] == .propose)
        location[process] = .decide
        broadcast.insert(Message.proposed(value: preference[process], sndr: process))
    }

    /// With proposals from `N - T` processes: decide if they all agree, otherwise adopt a value that
    /// `N - 2T` of them share, if there is one, and call the underlying consensus.
    @TLAName("Core_T1") @Action mutating func decideOrCall(@In(\Self.processes) process: Int) throws {
        try #when(location[process] == .decide)
        try #when(proposalsReceived(at: process) >= processCount - tolerance)
        if values.contains(where: { value in
            received[process].allSatisfy { message in isDecision(message) || payload(of: message) == value }
        }) {
            let value = #choose(from: values) { value in proposalCount(at: process, for: value) >= processCount - tolerance }
            decided[process] = value
            broadcast.insert(Message.decision(value: value, sndr: process))
            location[process] = .done
        } else {
            if values.contains(where: { value in proposalCount(at: process, for: value) >= processCount - 2 * tolerance }) {
                preference[process] = #choose(from: values) { value in
                    proposalCount(at: process, for: value) >= processCount - 2 * tolerance
                }
            }
            location[process] = .call
        }
    }

    /// A process that receives a decision adopts it and relays it.
    @TLAName("T2") @Action mutating func adoptDecision(@In(\Self.processes) process: Int) throws {
        try #when(location[process] != .done && location[process] != .crash)
        let value = try #oneOf(receivedDecisions(at: process))
        decided[process] = value
        broadcast.insert(Message.decision(value: value, sndr: process))
        location[process] = .done
    }

    /// Upstream's self-loop for a process that has finished this algorithm.
    @TLAName("DoNothing") @Action mutating func doNothing(@In(\Self.processes) process: Int) throws {
        try #when(location[process] == .call || location[process] == .done)
    }

    @Fairness var progress: FairnessRule<Action> { .weak(anyOf: [.receive, .propose, .decideOrCall, .adoptDecision]) }

    @TLAName("TypeOK") @Invariant var typeOK: Bool { wellTyped }

    var wellTyped: Bool {
        Set(preference.keys) == processes && preference.values.allSatisfy { value in values.contains(value) }
            && Set(location.keys) == processes
            && broadcast.allSatisfy { message in isMessage(message) }
            && Set(received.keys) == processes && received.values.allSatisfy { inbox in inbox.allSatisfy { message in isMessage(message) } }
            && Set(decided.keys) == processes && decided.values.allSatisfy { value in value == .bottom || values.contains(value) }
    }

    /// A decided value was proposed by some process.
    @TLAName("Validity") @Invariant var validity: Bool {
        processes.allSatisfy { process in
            decided[process] == .bottom || processes.contains { other in decided[process] == preference[other] }
        }
    }

    var decisionsAgree: Bool {
        processes.allSatisfy { first in
            processes.allSatisfy { second in
                decided[first] == .bottom || decided[second] == .bottom || decided[first] == decided[second]
            }
        }
    }

    @TLAName("Agreement") @Invariant var agreement: Bool {
        decisionsAgree && processes.allSatisfy { caller in
            location[caller] != .call || processes.allSatisfy { other in
                location[other] != .done || preference[caller] == decided[other]
            }
        }
    }

    @TLAName("WeakAgreement") @Invariant var weakAgreement: Bool { decisionsAgree }

    @TLAName("Termination") @Temporal var termination: TemporalProperty {
        .eventually(processes.allSatisfy { process in location[process] == .crash || location[process] == .done || location[process] == .call })
    }

    @TLAName("IndStrengthens") @Invariant var inductiveStrengthening: Bool {
        wellTyped
            // A correct process proposes only its preferred value.
            && broadcast.allSatisfy { message in
                isDecision(message) || (location[sender(of: message)] != .propose && location[sender(of: message)] != .decide)
                    || payload(of: message) == preference[sender(of: message)]
            }
            // A process sends at most one message of each kind, and all decisions carry one value.
            && broadcast.allSatisfy { first in
                broadcast.allSatisfy { second in
                    (sender(of: first) != sender(of: second) || isDecision(first) != isDecision(second)
                        || payload(of: first) == payload(of: second))
                        && (!isDecision(first) || !isDecision(second) || payload(of: first) == payload(of: second))
                }
            }
            // Every decision is backed by `N - T` proposals of its value.
            && broadcast.allSatisfy { message in
                !isDecision(message) || broadcast.filter { other in
                    !isDecision(other) && payload(of: other) == payload(of: message)
                }.count >= processCount - tolerance
            }
            && processes.allSatisfy { process in
                // Nothing is sent before proposing.
                (location[process] != .propose || broadcast.allSatisfy { message in sender(of: message) != process })
                    // Decisions and decision messages agree.
                    && (decided[process] != .bottom
                        || !broadcast.contains { message in isDecision(message) && sender(of: message) == process })
                    && (location[process] != .done || decided[process] != .bottom)
                    && (decided[process] == .bottom
                        || broadcast.contains(Message.decision(value: decided[process], sndr: process)))
                    && (decided[process] == .bottom || (location[process] != .propose && location[process] != .decide))
                    && ((location[process] != .propose && location[process] != .decide)
                        || broadcast.allSatisfy { _ in decided[process] == .bottom })
                    && received[process].isSubset(of: broadcast)
            }
    }

    func sender(of message: Message) -> Int {
        switch message {
        case .proposed(_, let id): id
        case .decision(_, let id): id
        }
    }

    func payload(of message: Message) -> Value {
        switch message {
        case .proposed(let carried, _): carried
        case .decision(let carried, _): carried
        }
    }

    func isDecision(_ message: Message) -> Bool {
        switch message {
        case .proposed: false
        case .decision: true
        }
    }
}
