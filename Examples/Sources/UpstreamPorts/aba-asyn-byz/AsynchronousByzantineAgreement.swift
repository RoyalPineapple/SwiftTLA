// Bracha and Toueg's asynchronous Byzantine broadcast, as a threshold automaton over ECHO and READY message counts.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/aba-asyn-byz/aba_asyn_byz.tla
import SwiftTLA
import SwiftTLAMacros

@TLAName("aba_asyn_byz") @TLAModel
package struct AsynchronousByzantineAgreementModel {
    package enum Location: String, CaseIterable, Sendable {
        case v0 = "V0", v1 = "V1", ec = "EC", rd = "RD", ac = "AC", byz = "BYZ"
    }

    /// Upstream's `Receive` delivers one ECHO, one READY, or nothing.
    package enum Delivery: CaseIterable, Sendable { case echo, ready, nothing }

    @TLAName("N") package let processCount: Int
    @TLAName("T") package let tolerance: Int
    @TLAName("F") package let faultLimit: Int

    @TLAName("nSntE") private(set) package var echoesSent = 0
    @TLAName("nSntR") private(set) package var readiesSent = 0
    @TLAName("nRcvdE") private(set) package var echoesReceived: TotalMap<Int, Int>
    @TLAName("nRcvdR") private(set) package var readiesReceived: TotalMap<Int, Int>
    @TLAName("nByz") private(set) package var byzantineCount = 0
    @TLAName("pc") private(set) package var location: TotalMap<Int, Location>

    init(processCount: Int, tolerance: Int, faultLimit: Int) {
        self.processCount = processCount
        self.tolerance = tolerance
        self.faultLimit = faultLimit
        echoesReceived = TotalMap(keys: 1...processCount, repeating: 0)
        readiesReceived = TotalMap(keys: 1...processCount, repeating: 0)
        location = #anyOf(TotalMap.all(from: 1...processCount, to: [Location.v0, Location.v1]))
    }

    @TLAName("NTF") @Assumption var validBounds: Bool {
        processCount >= 0 && tolerance >= 0 && faultLimit >= 0
            && processCount > 3 * tolerance && tolerance >= faultLimit
    }

    var processes: Set<Int> { Set(1...processCount) }
    var echoThreshold: Int { (processCount + tolerance + 2) / 2 }
    var readyRelayThreshold: Int { tolerance + 1 }
    var acceptThreshold: Int { 2 * tolerance + 1 }

    func heardEnough(_ process: Int) -> Bool {
        echoesReceived[process] >= echoThreshold || readiesReceived[process] >= readyRelayThreshold
    }

    /// A process that has not started yet may become Byzantine, while fewer than `F` have.
    @TLAName("BecomeByzantine") @Action mutating func becomeByzantine(@In(\Self.processes) process: Int) throws {
        try #when(byzantineCount < faultLimit)
        try #when(location[process] == .v0 || location[process] == .v1)
        byzantineCount += 1
        location[process] = .byz
    }

    /// Upstream's `Receive(i, TRUE)`: one more ECHO or READY, from a correct or a Byzantine sender, or nothing.
    @TLAName("Receive") @Action mutating func receive(@In(\Self.processes) process: Int) throws {
        let delivery = try #oneOf(Delivery.allCases)
        switch delivery {
        case .echo:
            try #when(echoesReceived[process] < echoesSent + byzantineCount)
            echoesReceived[process] += 1
        case .ready:
            try #when(readiesReceived[process] < readiesSent + byzantineCount)
            readiesReceived[process] += 1
        case .nothing:
            break
        }
    }

    /// A process that proposed 1, or proposed 0 and heard enough, echoes.
    @TLAName("SendEcho") @Action mutating func sendEcho(@In(\Self.processes) process: Int) throws {
        try #when(location[process] == .v1 || (location[process] == .v0 && heardEnough(process)))
        location[process] = .ec
        echoesSent += 1
    }

    @TLAName("SendReady") @Action mutating func sendReady(@In(\Self.processes) process: Int) throws {
        try #when(location[process] == .ec && heardEnough(process))
        location[process] = .rd
        readiesSent += 1
    }

    @TLAName("Decide") @Action mutating func decide(@In(\Self.processes) process: Int) throws {
        try #when(location[process] == .rd && readiesReceived[process] >= acceptThreshold)
        location[process] = .ac
    }

    /// Upstream's `UNCHANGED vars` disjunct of `Next`.
    @TLAName("Next") @Action mutating func stutter() throws {}

    /// A process's location and how many of the correct senders' ECHO and READY messages it has counted.
    package struct CorrectProgress: Hashable, Sendable {
        let location: Location
        let echoes: Int
        let readies: Int
    }

    /// Only a step of `Receive(i, FALSE)`, `SendEcho`, `SendReady` or `Decide` changes this without changing
    /// `nByz`: `BecomeByzantine` changes `nByz`, and a delivery beyond what correct processes sent changes neither.
    var correctProgress: TotalMap<Int, CorrectProgress> {
        TotalMap(keys: processes) { process in progressFromCorrect(of: process) }
    }

    func progressFromCorrect(of process: Int) -> CorrectProgress {
        CorrectProgress(location: location[process], echoes: fromCorrect(echoesReceived[process], of: echoesSent),
                        readies: fromCorrect(readiesReceived[process], of: readiesSent))
    }

    /// How many of `received` messages can have come from the `sent` messages of correct processes.
    func fromCorrect(_ received: Int, of sent: Int) -> Int { received < sent ? received : sent }

    /// Upstream's `WF_vars(\E self : Receive(self, FALSE) \/ SendEcho(self) \/ SendReady(self) \/ Decide(self))`.
    @Fairness var progress: FairnessRule<Action> { .weak(.next, on: correctProgress, preserving: byzantineCount) }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        Set(location.keys) == processes
            && (0...processCount).contains(echoesSent) && (0...processCount).contains(readiesSent)
            && (0...faultLimit).contains(byzantineCount)
            && Set(echoesReceived.keys) == processes
            && echoesReceived.values.allSatisfy { count in (0...(echoesSent + byzantineCount)).contains(count) }
            && Set(readiesReceived.keys) == processes
            && readiesReceived.values.allSatisfy { count in (0...(readiesSent + byzantineCount)).contains(count) }
    }

    var someAccept: Bool { processes.contains { process in location[process] == .ac } }

    @TLAName("Unforg_Ltl") @Temporal var unforgeability: TemporalProperty {
        .conditional(processes.allSatisfy { process in location[process] == .v0 },
                     then: .always(!someAccept), else: .always(true))
    }

    @TLAName("Corr_Ltl") @Temporal var correctness: TemporalProperty {
        .conditional(processes.allSatisfy { process in location[process] == .v1 },
                     then: .eventually(someAccept), else: .always(true))
    }

    @TLAName("Agreement_Ltl") @Temporal var agreement: TemporalProperty {
        .leadsTo(someAccept, processes.allSatisfy { process in location[process] == .ac || location[process] == .byz })
    }
}
