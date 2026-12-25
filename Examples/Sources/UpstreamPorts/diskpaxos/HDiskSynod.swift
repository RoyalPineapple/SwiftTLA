// Disk Paxos: processes agree on one input by writing ballots to their own block on a majority of shared disks and
// reading the other processes' blocks, with history variables for the chosen value and all inputs.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/diskpaxos/MC_HDiskSynod.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("MC_HDiskSynod") @TLAModel
package struct HDiskSynodModel {
    package enum Value: CaseIterable, Sendable {
        case in1, in2
        @TLAName("NotAnInput") case notAnInput
    }

    /// One process's block on a disk: the ballot it joined, the ballot of its value and the value.
    package struct DiskBlock: Hashable, Sendable {
        package var mbal: Int
        package var bal: Int
        package var inp: Value
    }

    /// A block that a process read, and whose block it was.
    package struct BlockRead: Hashable, Sendable {
        package let block: DiskBlock
        package let proc: Int
    }

    @TLAName("N") package let processCount: Int
    @TLAName("Inputs") package let inputs: Set<Value>
    @TLAName("BallotCountPerProcess") package let ballotCountPerProcess: Int
    @TLAName("Disk") package let disks: Set<Int>

    private(set) package var input: TotalMap<Int, Value>
    private(set) package var output: TotalMap<Int, Value>
    private(set) package var disk: TotalMap<Int, TotalMap<Int, DiskBlock>>
    private(set) package var dblock: TotalMap<Int, DiskBlock>
    private(set) package var phase: TotalMap<Int, Int>
    private(set) package var disksWritten: TotalMap<Int, Set<Int>>
    private(set) package var blocksRead: TotalMap<Int, TotalMap<Int, Set<BlockRead>>>
    private(set) package var allInput: Set<Value>
    private(set) package var chosen: Value = Value.notAnInput

    static let initialBlock = DiskBlock(mbal: 0, bal: 0, inp: Value.notAnInput)

    init(processCount: Int, inputs: Set<Value>, ballotCountPerProcess: Int, disks: Set<Int>) {
        self.processCount = processCount
        self.inputs = inputs
        self.ballotCountPerProcess = ballotCountPerProcess
        self.disks = disks
        input = #anyOf(TotalMap.all(from: 1...processCount, to: inputs))
        output = TotalMap(keys: 1...processCount, repeating: Value.notAnInput)
        disk = TotalMap(keys: disks, repeating: TotalMap(keys: 1...processCount, repeating: Self.initialBlock))
        dblock = TotalMap(keys: 1...processCount, repeating: Self.initialBlock)
        phase = TotalMap(keys: 1...processCount, repeating: 0)
        disksWritten = TotalMap(keys: 1...processCount, repeating: Set<Int>())
        blocksRead = TotalMap(keys: 1...processCount, repeating: TotalMap(keys: disks, repeating: Set<BlockRead>()))
        allInput = Set(input.values)
    }

    var processes: ClosedRange<Int> { 1...processCount }

    /// The published `BallotImpl(p)`: process `p` owns `BallotCountPerProcess` ballots starting at
    /// `p * BallotCountPerProcess`.
    func ballots(_ process: Int) -> Set<Int> {
        Set((process * ballotCountPerProcess)..<(process * ballotCountPerProcess + ballotCountPerProcess))
    }

    /// The published `IsMajorityImpl(s)`, which counts against `N`.
    func isMajority(_ chosenDisks: Set<Int>) -> Bool { chosenDisks.count * 2 > processCount }

    var allBallots: Set<Int> { Set(processes.flatMap { process in ballots(process) }) }

    @Assumption var positiveProcessCount: Bool { processCount > 0 }
    @Assumption var notAnInputIsNoInput: Bool { !inputs.contains(Value.notAnInput) }
    @Assumption var disjointPositiveBallots: Bool {
        processes.allSatisfy { p in
            ballots(p).allSatisfy { b in b > 0 }
                && processes.allSatisfy { q in q == p || ballots(p).isDisjoint(with: ballots(q)) }
        }
    }
    @Assumption var majorityOfDisks: Bool { isMajority(disks) }
    @Assumption var majoritiesIntersect: Bool {
        Set.all(subsetsOf: disks).allSatisfy { s in
            Set.all(subsetsOf: disks).allSatisfy { t in !(isMajority(s) && isMajority(t)) || !s.union(t).isEmpty }
        }
    }

    func hasRead(_ p: Int, _ d: Int, _ q: Int) -> Bool { blocksRead[p][d].contains { read in read.proc == q } }

    func allBlocksRead(_ p: Int) -> Set<DiskBlock> {
        Set(disks.flatMap { d in Set(blocksRead[p][d].map { read in read.block }) })
    }

    private mutating func initializePhase(_ p: Int) {
        disksWritten[p] = []
        blocksRead[p] = TotalMap(keys: disks, repeating: Set<BlockRead>())
    }

    /// HNext's history: the first output becomes `chosen`, and every input joins `allInput`.
    private mutating func recordHistory() {
        let decided = processes.contains { p in output[p] != Value.notAnInput }
        if chosen == Value.notAnInput && decided {
            chosen = output[#choose(from: processes) { p in output[p] != Value.notAnInput }]
        }
        allInput.formUnion(Set(processes.map { p in input[p] }))
    }

    private mutating func beginBallot(_ p: Int) throws {
        try #when(phase[p] == 1 || phase[p] == 2)
        let ballot = try #oneOf(ballots(p))
        try #when(ballot > dblock[p].mbal)
        phase[p] = 1
        dblock[p].mbal = ballot
        initializePhase(p)
    }

    @TLAName("StartBallot") @Action mutating func startBallot(@In(\Self.processes) p: Int) throws {
        try beginBallot(p)
        recordHistory()
    }

    @TLAName("Phase0Read") @Action
    mutating func phase0Read(@In(\Self.processes) p: Int, @In(\Self.disks) d: Int) throws {
        try #when(phase[p] == 0)
        blocksRead[p][d].insert(BlockRead(block: disk[d][p], proc: p))
        recordHistory()
    }

    @TLAName("Phase1or2Write") @Action
    mutating func phase1or2Write(@In(\Self.processes) p: Int, @In(\Self.disks) d: Int) throws {
        try #when(phase[p] == 1 || phase[p] == 2)
        disk[d][p] = dblock[p]
        disksWritten[p].insert(d)
        recordHistory()
    }

    @TLAName("Phase1or2Read") @Action
    mutating func phase1or2Read(@In(\Self.processes) p: Int, @In(\Self.disks) d: Int,
                                @In(\Self.processes) q: Int) throws {
        try #when(q != p)
        try #when(disksWritten[p].contains(d))
        if disk[d][q].mbal < dblock[p].mbal {
            blocksRead[p][d].insert(BlockRead(block: disk[d][q], proc: q))
        } else {
            try beginBallot(p)
        }
        recordHistory()
    }

    @TLAName("EndPhase1or2") @Action mutating func endPhase1or2(@In(\Self.processes) p: Int) throws {
        let others = processes.filter { q in q != p }
        try #when(isMajority(disksWritten[p].filter { d in others.allSatisfy { q in hasRead(p, d, q) } }))
        if phase[p] == 1 {
            let blocksSeen = allBlocksRead(p).union([dblock[p]])
            let nonInitBlocks = blocksSeen.filter { block in block.inp != Value.notAnInput }
            // Upstream takes `.inp` of any highest-ballot block. Blocks tie on `bal` with different `mbal`, so choose
            // the input itself: SwiftTLA's `#choose` needs one answer, and the highest ballot carries one input.
            let value = nonInitBlocks.isEmpty ? input[p]
                : #choose(from: Set(nonInitBlocks.map { block in block.inp })) { candidate in
                    nonInitBlocks.contains { block in
                        block.inp == candidate && nonInitBlocks.allSatisfy { other in block.bal >= other.bal }
                    }
                }
            dblock[p].bal = dblock[p].mbal
            dblock[p].inp = value
        } else {
            try #when(phase[p] == 2)
            output[p] = dblock[p].inp
        }
        phase[p] += 1
        initializePhase(p)
        recordHistory()
    }

    @TLAName("Fail") @Action mutating func fail(@In(\Self.processes) p: Int) throws {
        let newInput = try #oneOf(inputs)
        input[p] = newInput
        phase[p] = 0
        dblock[p] = Self.initialBlock
        output[p] = Value.notAnInput
        initializePhase(p)
        recordHistory()
    }

    @TLAName("EndPhase0") @Action mutating func endPhase0(@In(\Self.processes) p: Int) throws {
        try #when(phase[p] == 0)
        try #when(isMajority(disks.filter { d in hasRead(p, d, p) }))
        let read = allBlocksRead(p)
        let ballot = try #oneOf(ballots(p))
        try #when(read.allSatisfy { block in ballot > block.mbal })
        // Upstream chooses any highest-ballot block and replaces its `mbal`, so only `bal` and `inp` survive.
        let restarts = Set(read.map { block in DiskBlock(mbal: ballot, bal: block.bal, inp: block.inp) })
        dblock[p] = #choose(from: restarts) { block in restarts.allSatisfy { other in block.bal >= other.bal } }
        initializePhase(p)
        phase[p] = 1
        recordHistory()
    }

    // MARK: Claims

    var ballotsOrZero: Set<Int> { allBallots.union([0]) }
    var inputsOrNone: Set<Value> { inputs.union([Value.notAnInput]) }

    func isDiskBlock(_ block: DiskBlock) -> Bool {
        ballotsOrZero.contains(block.mbal) && ballotsOrZero.contains(block.bal) && inputsOrNone.contains(block.inp)
    }

    var majoritySets: Set<Set<Int>> { Set.all(subsetsOf: disks).filter { d in isMajority(d) } }

    /// The blocks of `p` that process `q` read from any disk.
    func readBlocks(by q: Int, of p: Int) -> Set<DiskBlock> {
        Set(disks.flatMap { d in Set(blocksRead[q][d].filter { entry in entry.proc == p }.map { entry in entry.block }) })
    }

    func blocksOf(_ p: Int) -> Set<DiskBlock> {
        let read = Set(processes.flatMap { q in readBlocks(by: q, of: p) })
        return Set(disks.map { d in disk[d][p] }).union([dblock[p]]).union(read)
    }

    var allBlocks: Set<DiskBlock> { Set(processes.flatMap { p in blocksOf(p) }) }

    @TLAName("HInv1") @Invariant var typeInvariant: Bool {
        let processSet = Set(processes)
        return Set(input.keys) == processSet && Set(input.values).isSubset(of: inputs)
            && Set(output.keys) == processSet && Set(output.values).isSubset(of: inputsOrNone)
            && Set(disk.keys) == disks
            && disks.allSatisfy { d in Set(disk[d].keys) == processSet && disk[d].values.allSatisfy { b in isDiskBlock(b) } }
            && Set(phase.keys) == processSet && phase.values.allSatisfy { value in (0...3).contains(value) }
            && Set(dblock.keys) == processSet && dblock.values.allSatisfy { b in isDiskBlock(b) }
            && Set(disksWritten.keys) == processSet && disksWritten.values.allSatisfy { written in written.isSubset(of: disks) }
            && Set(blocksRead.keys) == processSet
            && processes.allSatisfy { p in
                Set(blocksRead[p].keys) == disks && blocksRead[p].values.allSatisfy { reads in
                    reads.allSatisfy { read in isDiskBlock(read.block) && processSet.contains(read.proc) }
                }
            }
            && allInput.isSubset(of: inputs)
            && inputsOrNone.contains(chosen)
    }

    @TLAName("HInv2") @Invariant var blockInvariant: Bool {
        processes.allSatisfy { p in
            blocksOf(p).allSatisfy { bk in
                (ballots(p).contains(bk.mbal) || bk.mbal == 0)
                    && (ballots(p).contains(bk.bal) || bk.bal == 0)
                    && ((bk.bal == 0) == (bk.inp == Value.notAnInput))
                    && bk.mbal >= bk.bal
                    && (allInput.contains(bk.inp) || bk.inp == Value.notAnInput)
            }
        }
            && processes.allSatisfy { p in
                disks.allSatisfy { d in
                    (!disksWritten[p].contains(d) || ((phase[p] == 1 || phase[p] == 2) && disk[d][p] == dblock[p]))
                        && (!(phase[p] == 1 || phase[p] == 2)
                            || ((blocksRead[p][d].isEmpty || disksWritten[p].contains(d)) && !hasRead(p, d, p)))
                }
            }
            && processes.allSatisfy { p in
                (phase[p] != 0
                    || (dblock[p] == Self.initialBlock && disksWritten[p].isEmpty
                        && disks.allSatisfy { d in
                            blocksRead[p][d].allSatisfy { br in br.proc == p && br.block == disk[d][p] }
                        }))
                    && (phase[p] == 0
                        || (ballots(p).contains(dblock[p].mbal)
                            && (ballots(p).contains(dblock[p].bal) || dblock[p].bal == 0)
                            && disks.allSatisfy { d in blocksRead[p][d].allSatisfy { br in br.block.mbal < dblock[p].mbal } }))
                    && (!(phase[p] == 2 || phase[p] == 3) || dblock[p].bal == dblock[p].mbal)
                    && output[p] == (phase[p] == 3 ? dblock[p].inp : Value.notAnInput)
            }
            && (allInput.contains(chosen) || chosen == Value.notAnInput)
            && processes.allSatisfy { p in
                allInput.contains(input[p]) && (chosen != Value.notAnInput || output[p] == Value.notAnInput)
            }
    }

    @TLAName("HInv3") @Invariant var readInvariant: Bool {
        processes.allSatisfy { p in
            processes.allSatisfy { q in
                disks.allSatisfy { d in
                    !((phase[p] == 1 || phase[p] == 2) && (phase[q] == 1 || phase[q] == 2)
                        && hasRead(p, d, q) && hasRead(q, d, p))
                        || blocksRead[p][d].contains(BlockRead(block: dblock[q], proc: q))
                        || blocksRead[q][d].contains(BlockRead(block: dblock[p], proc: p))
                }
            }
        }
    }

    @TLAName("HInv4") @Invariant var ballotInvariant: Bool {
        processes.allSatisfy { p in
            (phase[p] == 0
                || (blocksOf(p).allSatisfy { bk in dblock[p].mbal >= bk.bal }
                    && majoritySets.allSatisfy { majority in
                        majority.contains { d in dblock[p].mbal >= disk[d][p].mbal && dblock[p].bal >= disk[d][p].bal }
                    }))
                && (phase[p] != 1 || blocksOf(p).allSatisfy { bk in dblock[p].mbal > bk.bal })
                && (!(phase[p] == 2 || phase[p] == 3)
                    || majoritySets.contains { majority in majority.allSatisfy { d in disk[d][p].mbal == dblock[p].bal } })
                && blocksOf(p).allSatisfy { bk in
                    majoritySets.contains { majority in majority.allSatisfy { d in disk[d][p].mbal >= bk.bal } }
                }
        }
    }

    func maxBalInp(_ ballot: Int, _ value: Value) -> Bool {
        allBlocks.allSatisfy { bk in bk.bal < ballot || bk.inp == value }
    }

    func valueChosen(_ value: Value) -> Bool {
        allBallots.contains { b in
            maxBalInp(b, value)
                && processes.contains { p in
                    majoritySets.contains { majority in
                        majority.allSatisfy { d in
                            disk[d][p].bal >= b
                                && processes.allSatisfy { q in
                                    !(phase[q] == 1 && dblock[q].mbal >= b && hasRead(q, d, p))
                                        || blocksRead[q][d].contains { br in br.block.bal >= b }
                                }
                        }
                    }
                }
        }
    }

    @TLAName("HInv6") @Invariant var chosenInvariant: Bool {
        (chosen == Value.notAnInput || valueChosen(chosen))
            && processes.allSatisfy { p in output[p] == chosen || output[p] == Value.notAnInput }
    }
}
