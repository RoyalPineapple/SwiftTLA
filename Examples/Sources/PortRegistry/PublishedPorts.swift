import Foundation
import SwiftTLA
import UpstreamParity
import UpstreamPorts

package func publishedPorts() -> PortCatalog {
    let source = "Sources/UpstreamPorts"
    let directory = FileManager.default.fileExists(atPath: source) ? source : "Examples/" + source
    func messages(_ fields: [String]) -> [String: PortCatalog.TupleRecord] {
        ["sent": .init(in: [.set], fields: fields), "rcvd": .init(in: [.sequence, .set], fields: fields)]
    }
    let raynal = messages(["process", "vote"])
    let votes = messages(["sender", "echo"])
    let broadcasts = messages(["sender", "kind"])
    let hunger = PortCatalog.IndexedRecord(field: "hungry", record: "philosopher")
    let request: [String: PortCatalog.TupleRecord] = ["waiting": .init(in: [.sequence], fields: ["kind", "actor"])]
    let message: [String: PortCatalog.TupleRecord] = ["msg": .init(in: [.set], fields: ["sender", "receiver"])]
    let interface: [String: PortCatalog.TupleRecord] = ["memInt": .init(fields: ["process", "message"])]
    let memoryQueue = interface.merging(["memQ": .init(in: [.sequence], fields: ["process", "request"])]) { $1 }
    let reply: [PortCatalog.UntaggedVariant.Kind: String] = [.record: "request", .modelValue: "reply"]
    let buffers: [String: PortCatalog.UntaggedVariant] = ["buf": .init(at: [.values], cases: reply),
                                                          "memInt": .init(at: [.field("message")], cases: reply)]
    let finished: [String: [TLAValue: TLAValue]] = ["pc": [.string("done"): .string("Done")]]
    let nanoView: [String: PortCatalog.TupleRecord] = ["View": .init(fields: ["ledgers", "received"])]
    let nanoLedgers: [String: PortCatalog.UntaggedVariant] = [
        "View": .init(at: [.field("ledgers"), .values, .values], cases: [.record: "signed", .named("NoBlockVal"): "absent"])]
    // Upstream's board squares are <<x, y>> tuples; the port's are Position records.
    let board: [String: PortCatalog.TupleRecord] = ["board": .init(in: [.set, .set], fields: ["x", "y"])]
    let slush = PortCatalog.ProcessCounter(ids: ["ClientRequest": "ClientRequest"])
    // Upstream's writers and readers share the labels Advance and Access; the port waits at its next step's name.
    // Upstream leaves an unwritten slot NULL and a written one its bare sequence number.
    let slots: [String: PortCatalog.UntaggedVariant] = [
        "ringbuffer": .init(at: [.field("slots"), .values], cases: [.named("NULL"): "empty", .integer: "written"])]
    // Upstream's votes are Acceptor -> SUBSET (Ballot \X Value); the port keeps a set of vote records per acceptor.
    let ballotVotes: [String: PortCatalog.TupleRecord] = ["votes": .init(in: [.values, .set], fields: ["ballot", "value"])]
    // Upstream's temp is the model value defaultInitValue, the process read as owner, or the set of peers to check.
    let dijkstraTemp: [String: PortCatalog.UntaggedVariant] = [
        "temp": .init(at: [.values], cases: [.named("defaultInitValue"): "defaultInitValue", .modelValue: "owner",
                                             .set: "peersToCheck"])]
    let disruptor = PortCatalog.ProcessCounter(labels: ["Writer": ["Advance": "BeginWrite", "Access": "EndWrite"],
                                                        "Reader": ["Advance": "BeginRead", "Access": "EndRead"]])
    return PortCatalog(modelDirectory: directory, models: models, assumptions: assumptions,
        refinements: ["RandomAccessFileModel": "braf/RandomAccessFile.swift"],
        sources: .init(module: "UpstreamPorts", digests: SwiftTLAGateRecord()._inputs_UpstreamPorts, shared: ["PortModel.swift"],
            libraries: ["GermanProtocolTypes": ["../GermanProtocolTypes/GermanProtocolTypes.swift"],
                        "UpstreamModelPlugin": ["../../Plugins/UpstreamModelPlugin/UpstreamModelPlugin.swift"]]),
        referenceRecords: ["dining-philosophers": hunger, "ap-dining-philosophers": hunger],
        referenceTuples: ["ap-readers-writers": request, "readers-writers": request,
                          "spanning": message, "ap-spanning": message,
                          "bcastfolklore": broadcasts, "ap-bcastfolklore": broadcasts,
                          "bosco-bosco": votes, "bosco-apbosco": votes,
                          "nbacc-ray97-nbacc-ray97": raynal,
                          "ewd840-anim-0": ["history": .init(fields: ["lastSender", "lastRecipient", "action"])],
                          "game-of-life-0": ["grid": .init(in: [.domain], fields: ["column", "row"])],
                          "mc-internal-memory": interface, "mc-live-internal-memory": interface,
                          "mc-write-through-cache": memoryQueue,
                          "sliding-puzzles": board, "sliding-puzzles-animation": board,
                          "nano-small": nanoView, "nano-medium": nanoView, "nano-large": nanoView,
                          "paxos-mcvoting": ballotVotes, "turing-paxos-voting": ballotVotes,
                          "byzpaxos-voteproof": ballotVotes],
        referenceConstants: ["ap-acp-sb": ["yes", "no", "undecided", "commit", "abort", "waiting", "notsent"]],
        referenceVariants: ["disruptor-spmc": slots, "disruptor-mpmc": slots, "disruptor-mpmc-liveliness": slots,
                            "mc-internal-memory": buffers, "mc-live-internal-memory": buffers,
                            "mc-write-through-cache": buffers,
                            "nano-small": nanoLedgers, "nano-medium": nanoLedgers, "nano-large": nanoLedgers,
                            "dijkstra-mutex-0": dijkstraTemp, "dijkstra-mutex-1": dijkstraTemp],
        // Upstream's Stuttering module defines `top == [top |-> "top"]`; the port's idle case is tagged by `id`.
        // The counter specs move a finished thread to "done"; a finished process is at PlusCal's "Done".
        referenceValues: ["auxiliary-lockhs": ["s": [.record(["top": .string("top")]): .record(["id": .string("top")])]],
                          "specification-refinement-abstract": finished, "specification-refinement-bad": finished,
                          "specification-refinement-good": finished],
        referenceCounters: ["two-phase-btm": .init(ids: ["TManager": 0, "BTManager": 10]),
                            "slush-small": slush, "slush-medium": slush, "slush-large": slush,
                            "disruptor-spmc": disruptor, "disruptor-mpmc": disruptor, "disruptor-mpmc-liveliness": disruptor],
        // Upstream prints tuples; the ports print records of the same values, in the same order.
        referencePrintedTuples: ["car-talk-puzzle-1": [["marker", "weights"]], "car-talk-puzzle-2": [["marker", "solutions"]],
                                 "print-values-0": [["label", "count"], ["label", "record"]]],
        unnamedReferenceActions: ["bcastfolklore", "aba-asyn-byz", "specification-refinement-good", "specification-refinement-bad",
                                  "specification-refinement-abstract"])
}

private let models: [PortModel] = [
    .init(id: "bounded-btree", file: "btree/BoundedBTree.swift", checks: { [BoundedBTreeChecks.upstream] }),
    .init(id: "test-graphs-workers", file: "TLC/OrderedGraphChecker.swift", checks: { try OrderedGraphCheckerChecks.scenarios }),
    .init(id: "sailfish", file: "dag-consensus/SailfishConsensus.swift", checks: { try SailfishConsensusChecks.scenarios }),
    .init(id: "specification-refinement-abstract", file: "SpecificationRefinement/AtomicCounter.swift", checks: { [AtomicCounterChecks.upstream] }),
    .init(id: "specification-refinement-bad", file: "SpecificationRefinement/SplitCounter.swift", checks: { [SplitCounterChecks.upstream] }),
    .init(id: "specification-refinement-good", file: "SpecificationRefinement/LockedCounter.swift", checks: { [LockedCounterChecks.upstream] }),
    .init(id: "stale-shrink", file: "StaleViewShrink/StaleShrink.swift", checks: { StaleShrinkChecks.scenarios }),
    .init(id: "test-mc-reachability", file: "TLC/AbstractGraphChecker.swift", checks: { AbstractGraphCheckerChecks.scenarios }),
    .init(id: "yoyo", file: "YoYo/YoYoAllGraphs.swift", checks: { YoYoAllGraphsChecks.scenarios }),
    .init(id: "folklore-broadcast", file: "bcastFolklore/FolkloreBroadcast.swift", checks: { FolkloreBroadcastChecks.scenarios }),
    .init(id: "checkpoint-coordination", file: "CheckpointCoordination/CheckpointCoordination.swift", checks: { try CheckpointCoordinationChecks.scenarios }),
    .init(id: "raynal-atomic-commit", file: "nbacc_ray97/RaynalAtomicCommit.swift", checks: { [RaynalAtomicCommitChecks.upstream, RaynalAtomicCommitChecks.oneProcess] }),
    .init(id: "simplifiedfastpaxos-paxos", file: "SimplifiedFastPaxos/SimplifiedPaxos.swift", checks: { try SimplifiedPaxosChecks.scenarios }),
    .init(id: "c1cs", file: "c1cs/ConsensusInOneStep.swift", checks: { ConsensusInOneStepChecks.scenarios }),
    .init(id: "simplifiedfastpaxos-fastpaxos", file: "SimplifiedFastPaxos/FastPaxos.swift", checks: { try FastPaxosChecks.scenarios }),
    .init(id: "aba-asyn-byz", file: "aba-asyn-byz/AsynchronousByzantineAgreement.swift", checks: { AsynchronousByzantineAgreementChecks.scenarios }),
    .init(id: "transaction-commit-paxoscommit", file: "transaction_commit/PaxosCommit.swift", checks: { try [PaxosCommitChecks.published] }),
    .init(id: "byzantine-broadcast", file: "bcastByz/ByzantineBroadcast.swift", checks: { ByzantineBroadcastChecks.scenarios }),
    .init(id: "yoyo-no-pruning", file: "YoYo/YoYoNoPruning.swift", checks: { YoYoNoPruningChecks.scenarios }),
    .init(id: "yoyo-pruning", file: "YoYo/YoYoPruning.swift", checks: { YoYoPruningChecks.scenarios }),
    .init(id: "guerraoui-atomic-commit", file: "nbacg_guer01/GuerraouiAtomicCommit.swift", checks: { GuerraouiAtomicCommitChecks.scenarios }),
    .init(id: "lamport-distributed-mutex", file: "lamport_mutex/LamportDistributedMutex.swift", checks: { [LamportDistributedMutexChecks.upstream, LamportDistributedMutexChecks.twoProcesses] }),
    .init(id: "safra-termination", file: "ewd998/SafraTerminationDetection.swift", checks: { try [SafraTerminationDetectionChecks.small] }),
    .init(id: "ewd998-sequence-channel", file: "ewd998/EWD998SequenceChannel.swift", checks: { try [EWD998SequenceChannelChecks.upstream] }),
    .init(id: "ewd998-bags", file: "ewd998/EWD998Bags.swift", checks: { try [EWD998BagsChecks.upstream] }),
    .init(id: "one-step-byzantine-consensus", file: "cf1s-folklore/OneStepByzantineConsensus.swift", checks: { try [OneStepByzantineConsensusChecks.upstream] }),
    .init(id: "transactional-key-value-store", file: "KeyValueStore/TransactionalKeyValueStore.swift", checks: { try TransactionalKeyValueStoreChecks.scenarios }),
    .init(id: "fork-ordering", file: "DiningPhilosophers/ForkOrdering.swift", checks: { ForkOrderingChecks.scenarios }),
    .init(id: "dining-philosophers", file: "DiningPhilosophers/DiningPhilosophers.swift", checks: { [DiningPhilosophersChecks.fiveSeats, DiningPhilosophersChecks.safety, DiningPhilosophersChecks.oneSeat, DiningPhilosophersChecks.sixSeats, DiningPhilosophersChecks.unfairTwoSeats] }),
    .init(id: "dijkstra-scholten", file: "ewd687a/DijkstraScholten.swift", checks: { try [DijkstraScholtenChecks.counters, DijkstraScholtenChecks.twoProcesses, DijkstraScholtenChecks.unfairTwoProcesses] }),
    .init(id: "dijkstra-mutex", file: "dijkstra-mutex/DijkstraMutex.swift", checks: { DijkstraMutexChecks.scenarios }),
    .init(id: "ewd840", file: "ewd840/EWD840.swift", checks: { EWD840Checks.scenarios }),
    .init(id: "ewd840-anim", file: "ewd840/EWD840Animation.swift", checks: { [EWD840AnimationChecks.ewd840_anim] }),
    .init(id: "echo", file: "echo/Echo.swift", checks: { try [EchoChecks.mcEcho] }),
    .init(id: "ewd998", file: "ewd998/EWD998Termination.swift", checks: { [EWD998TerminationChecks.asyncTerminationDetection] }),
    .init(id: "sync-termination-detection", file: "ewd840/SyncTerminationDetection.swift", checks: { SyncTerminationDetectionChecks.scenarios }),
    .init(id: "bakery", file: "Bakery/Bakery.swift", checks: { [BakeryChecks.mcBakery, BakeryChecks.oneProcess] }),
    .init(id: "boulanger", file: "Bakery/Boulanger.swift", checks: { [BoulangerChecks.mcBoulanger, BoulangerChecks.oneProcess] }),
    .init(id: "multicar-elevator", file: "MultiCarElevator/MultiCarElevator.swift", checks: { try MultiCarElevatorChecks.scenarios }),
    .init(id: "kvsnap", file: "KeyValueStore/KVsnap.swift", checks: { KVsnapChecks.scenarios }),
    .init(id: "die-hard", file: "DieHard/DieHard.swift", checks: { DieHardChecks.scenarios }),
    .init(id: "die-harder", file: "DieHard/DieHarder.swift", checks: { try DieHarderChecks.scenarios }),
    .init(id: "die-hardest", file: "DieHard/DieHardest.swift", checks: { try [DieHardestChecks.mcDieHardest] }),
    .init(id: "die-hardest-global-freeze", file: "DieHard/DieHardestParallel.swift", checks: { try [DieHardestParallelChecks.nextParallelGlobalFreeze] }),
    .init(id: "die-hardest-parallel", file: "DieHard/DieHardestParallel.swift", checks: { try DieHardestParallelChecks.scenarios }),
    .init(id: "channel", file: "SpecifyingSystems/Composing/Channel.swift", checks: { ChannelChecks.scenarios }),
    .init(id: "moving-cat", file: "Moving_Cat_Puzzle/Cat.swift", checks: { CatChecks.scenarios }),
    .init(id: "asynch-interface", file: "SpecifyingSystems/AsynchronousInterface/AsynchInterface.swift", checks: { AsynchInterfaceChecks.scenarios }),
    .init(id: "majority", file: "Majority/Majority.swift", checks: { MajorityChecks.scenarios }),
    .init(id: "missionaries-and-cannibals", file: "MissionariesAndCannibals/MissionariesAndCannibals.swift", checks: { MissionariesAndCannibalsChecks.scenarios }),
    .init(id: "n-queens", file: "N-Queens/NQueens.swift", checks: { [NQueensChecks.fourQueens, NQueensChecks.oneQueen] }),
    .init(id: "queens", file: "N-Queens/Queens.swift", checks: { [QueensChecks.fourQueens, QueensChecks.oneQueen] }),
    .init(id: "acp-nb", file: "acp/NonBlockingAtomicCommit.swift", checks: { NonBlockingAtomicCommitChecks.scenarios }),
    .init(id: "acp-sb", file: "acp/AtomicCommitProtocol.swift", checks: { try AtomicCommitProtocolChecks.scenarios }),
    .init(id: "two-phase-btm", file: "transaction_commit/BackupTransactionManager.swift", checks: { BackupTransactionManagerChecks.scenarios }),
    .init(id: "transaction-two-phase", file: "transaction_commit/TwoPhaseCommit.swift", checks: { [TwoPhaseCommitChecks.threeManagers, TwoPhaseCommitChecks.singleManager] }),
    .init(id: "tcommit", file: "transaction_commit/TransactionCommit.swift", checks: { TransactionCommitChecks.scenarios }),
    .init(id: "byzpaxos-consensus", file: "byzpaxos/Consensus.swift", checks: { ConsensusChecks.scenarios }),
    .init(id: "byzpaxos-voteproof", file: "byzpaxos/PublishedVoteProof.swift", checks: { try [PublishedVoteProofChecks.published] }),
    .init(id: "byzpaxos-pconproof", file: "byzpaxos/PConProof.swift", checks: { try [PConProofChecks.published] }),
    .init(id: "span-tree", file: "SpanningTree/PublishedSpanTree.swift", checks: { PublishedSpanTreeChecks.scenarios }),
    .init(id: "span-tree-test", file: "SpanningTree/AllGraphSpanTrees.swift", checks: { AllGraphSpanTreesChecks.scenarios }),
    .init(id: "sliding-puzzles", file: "SlidingPuzzles/SlidingPuzzles.swift", checks: { SlidingPuzzlesChecks.scenarios }),
    .init(id: "misra-parallel-reachable", file: "MisraReachability/ParallelReachable.swift", checks: { [ParallelReachableChecks.upstream, ParallelReachableChecks.twoNodes] }),
    .init(id: "misra-reachable", file: "MisraReachability/Reachable.swift", checks: { [ReachableChecks.upstream, ReachableChecks.twoNodes] }),
    .init(id: "bosco", file: "bosco/Bosco.swift", checks: { [BoscoChecks.fourProcesses, BoscoChecks.twoCorrectProcesses] }),
    .init(id: "ap-par-reach", file: "MisraReachability/APParallelReachability.swift", checks: { try APParallelReachabilityChecks.scenarios }),
    .init(id: "multipaxos-smr", file: "MultiPaxos-SMR/MultiPaxosSMR.swift", checks: { try [MultiPaxosSMRChecks.small] }),
    .init(id: "buffered-random-access-file", file: "braf/BufferedRandomAccessFile.swift", checks: { try [BufferedRandomAccessFileChecks.bufferedFile] }),
    .init(id: "tcp", file: "tcp/TCP.swift", checks: { [TCPChecks.upstream, TCPChecks.clientServer] }),
    .init(id: "nano-blockchain", file: "NanoBlockchain/NanoBlockchain.swift", checks: { try [NanoBlockchainChecks.small, NanoBlockchainChecks.medium, NanoBlockchainChecks.large] }),
    .init(id: "slush", file: "SlushProtocol/Slush.swift", checks: { try SlushChecks.scenarios }),
    .init(id: "tower-of-hanoi", file: "tower_of_hanoi/TowerOfHanoi.swift", checks: { TowerOfHanoiChecks.scenarios }),
    .init(id: "disruptor-spmc", file: "Disruptor/DisruptorSPMC.swift", checks: { [DisruptorSPMCChecks.upstream, DisruptorSPMCChecks.small] }),
    .init(id: "disruptor-mpmc", file: "Disruptor/DisruptorMPMC.swift", checks: { [DisruptorMPMCChecks.upstream, DisruptorMPMCChecks.livelinessCheck, DisruptorMPMCChecks.smallSafety, DisruptorMPMCChecks.smallLiveness] }),
    .init(id: "ap-german-control", file: "GermanProtocol/APGermanControl.swift", checks: { try APGermanControlChecks.scenarios }),
    .init(id: "ap-german-mutex", file: "GermanProtocol/GermanCMPWithMutex.swift", checks: { try GermanCMPWithMutexChecks.scenarios }),
    .init(id: "flash-with-mutex", file: "FlashProtocol/FlashWithMutex.swift", checks: { try FlashWithMutexChecks.scenarios }),
    .init(id: "ap-german-data", file: "GermanProtocol/APGermanData.swift", checks: { try APGermanDataChecks.scenarios }),
    .init(id: "ap-span-tree", file: "SpanningTree/APSpanTree.swift", checks: { APSpanTreeChecks.scenarios }),
    .init(id: "mc-alternating-bit", file: "SpecifyingSystems/TLC/AlternatingBit.swift", checks: { [AlternatingBitChecks.upstream, AlternatingBitChecks.singleValue] }),
    .init(id: "mc-inner-serial", file: "SpecifyingSystems/AdvancedExamples/InnerSerial.swift", checks: { try [InnerSerialChecks.upstream] }),
    .init(id: "mc-internal-memory", file: "SpecifyingSystems/CachingMemory/InternalMemory.swift", checks: { try InternalMemoryChecks.scenarios }),
    .init(id: "mc-write-through-cache", file: "SpecifyingSystems/CachingMemory/WriteThroughCache.swift", checks: { try [WriteThroughCacheChecks.upstream] }),
    .init(id: "ab-correctness", file: "SpecifyingSystems/TLC/ABCorrectness.swift", checks: { [ABCorrectnessChecks.upstream, ABCorrectnessChecks.singleValue] }),
    .init(id: "mc-inner-fifo", file: "SpecifyingSystems/FIFO/BoundedFIFO.swift", checks: { BoundedFIFOChecks.scenarios }),
    .init(id: "voucher-issue", file: "byihive/VoucherIssue.swift", checks: { [VoucherIssueChecks.published, VoucherIssueChecks.singleVoucher] }),
    .init(id: "voucher-cancel", file: "byihive/VoucherCancel.swift", checks: { [VoucherCancelChecks.published, VoucherCancelChecks.singleVoucher] }),
    .init(id: "voucher-redeem", file: "byihive/VoucherRedeem.swift", checks: { [VoucherRedeemChecks.published, VoucherRedeemChecks.singleVoucher] }),
    .init(id: "voucher-transfer", file: "byihive/VoucherTransfer.swift", checks: { [VoucherTransferChecks.published, VoucherTransferChecks.singleVoucher] }),
    .init(id: "barriers", file: "barriers/Barriers.swift", checks: { [BarriersChecks.twoProcesses, BarriersChecks.published] }),
    .init(id: "scheduling-allocator", file: "allocator/SchedulingAllocator.swift", checks: { try SchedulingAllocatorChecks.scenarios }),
    .init(id: "voucher-life-cycle", file: "byihive/VoucherLifeCycle.swift", checks: { VoucherLifeCycleChecks.scenarios }),
    .init(id: "btree-kvstore", file: "btree/KeyValueStore.swift", checks: { [KeyValueStoreChecks.published, KeyValueStoreChecks.singleKey] }),
    .init(id: "turing-paxos-consensus", file: "PaxosHowToWinATuringAward/TuringConsensus.swift", checks: { TuringConsensusChecks.scenarios }),
    .init(id: "turing-paxos-voting", file: "Paxos/TuringVoting.swift", checks: { try TuringVotingChecks.scenarios }),
    .init(id: "turing-paxos-tiny", file: "Paxos/TuringPaxos.swift", checks: { try TuringPaxosChecks.scenarios }),
    .init(id: "paxos-mc-consensus", file: "Paxos/PaxosInductiveConsensus.swift", checks: { [PaxosInductiveConsensusChecks.published, PaxosInductiveConsensusChecks.newValues] }),
    .init(id: "simple-allocator", file: "allocator/SimpleAllocator.swift", checks: { try [SimpleAllocatorChecks.published] }),
    .init(id: "spanning", file: "spanning/Spanning.swift", checks: { try SpanningChecks.scenarios }),
    .init(id: "ap-spanning", file: "spanning/APSpanning.swift", checks: { try APSpanningChecks.scenarios }),
    .init(id: "glowing-clean", file: "glowingRaccoon/GlowingClean.swift", checks: { GlowingCleanChecks.scenarios }),
    .init(id: "glowing-stages", file: "glowingRaccoon/GlowingStages.swift", checks: { GlowingStagesChecks.scenarios }),
    .init(id: "glowing-product", file: "glowingRaccoon/GlowingProduct.swift", checks: { GlowingProductChecks.scenarios }),
    .init(id: "token-ring", file: "ewd426/TokenRing.swift", checks: { TokenRingChecks.scenarios }),
    .init(id: "peterson-safety", file: "locks_auxiliary_vars/Peterson.swift", checks: { PetersonChecks.scenarios }),
    .init(id: "auxiliary-lockhs", file: "locks_auxiliary_vars/LockHS.swift", checks: { LockHSChecks.scenarios }),
    .init(id: "auxiliary-lock", file: "locks_auxiliary_vars/Lock.swift", checks: { LockChecks.scenarios }),
    .init(id: "coffee-can", file: "CoffeeCan/CoffeeCan.swift", checks: { CoffeeCanChecks.scenarios }),
    .init(id: "cigarette-smokers", file: "CigaretteSmokers/CigaretteSmokers.swift", checks: { CigaretteSmokersChecks.scenarios }),
    .init(id: "chameneos", file: "Chameneos/Chameneos.swift", checks: { [ChameneosChecks.chameneos, ChameneosChecks.oneMeeting] }),
    .init(id: "prisoners", file: "Prisoners/Prisoners.swift", checks: { [PrisonersChecks.prisoners, PrisonersChecks.twoPrisoners] }),
    .init(id: "prisoners-single-switch", file: "Prisoners_Single_Switch/PrisonerSingleSwitch.swift", checks: { PrisonerSingleSwitchChecks.scenarios }),
    .init(id: "barrier", file: "barriers/Barrier.swift", checks: { [BarrierChecks.safety, BarrierChecks.twoProcessSafety, BarrierChecks.twoProcessRelease, BarrierChecks.release] }),
    .init(id: "readers-writers", file: "ReadersWriters/ReadersWriters.swift", checks: { ReadersWritersChecks.scenarios }),
    .init(id: "huang", file: "Huang/Huang.swift", checks: { [HuangChecks.published] }),
    .init(id: "single-lane-bridge", file: "SingleLaneBridge/SingleLaneBridge.swift", checks: { [SingleLaneBridgeChecks.mc, SingleLaneBridgeChecks.adjacentLanes, SingleLaneBridgeChecks.swappedLanes, SingleLaneBridgeChecks.rightApproach, SingleLaneBridgeChecks.gappedPositions] }),
    .init(id: "game-of-life", file: "GameOfLife/GameOfLife.swift", checks: { [GameOfLifeChecks.gameOfLife] }),
    .init(id: "two-phase", file: "TwoPhase/TwoPhase.swift", checks: { TwoPhaseChecks.scenarios }),
    .init(id: "teaching-simple", file: "TeachingConcurrency/TeachingConcurrency_Simple.swift", checks: { [TeachingSimpleChecks.published, TeachingSimpleChecks.threeProcesses] }),
    .init(id: "teaching-simple-regular", file: "TeachingConcurrency/TeachingConcurrency_SimpleRegular.swift", checks: { [TeachingSimpleRegularChecks.published, TeachingSimpleRegularChecks.fourProcesses] }),
    .init(id: "hour-clock", file: "SpecifyingSystems/HourClock/HourClock.swift", checks: { HourClockChecks.scenarios }),
    .init(id: "published-hour-clock-2", file: "SpecifyingSystems/HourClock/PublishedHourClock2.swift", checks: { PublishedHourClock2Checks.scenarios }),
    .init(id: "hour-clock-2", file: "SpecifyingSystems/HourClock/HourClock2.swift", checks: { HourClock2Checks.scenarios }),
    .init(id: "least-circular-substring", file: "LeastCircularSubstring/LeastCircularSubstring.swift", checks: { LeastCircularSubstringChecks.scenarios }),
    .init(id: "find-highest", file: "LearnProofs/FindHighest.swift", checks: { FindHighestChecks.scenarios }),
    .init(id: "binary-search", file: "LoopInvariance/BinarySearch.swift", checks: { BinarySearchChecks.scenarios }),
    .init(id: "quicksort", file: "LoopInvariance/Quicksort.swift", checks: { QuicksortChecks.scenarios }),
    .init(id: "chang-roberts", file: "chang_roberts/ChangRoberts.swift", checks: { ChangRobertsChecks.scenarios })
]


private let assumptions: [PortAssumptions] = [
    .init(id: "block-dag-test", file: "dag-consensus/BlockDAGAssumptions.swift", declaration: BlockDAGAssumptions._modelDeclarationName,
        compilationIdentity: BlockDAGAssumptions._compilationIdentity, checks: { [BlockDAGAssumptionsChecks.published] }),
    .init(id: "reachability-assumptions", file: "MisraReachability/ReachabilityAssumptions.swift", declaration: ReachabilityAssumptions._modelDeclarationName,
        compilationIdentity: ReachabilityAssumptions._compilationIdentity, checks: { [ReachabilityAssumptionsChecks.allGraphs, ReachabilityAssumptionsChecks.randomGraphs, ReachabilityAssumptionsChecks.twoNodes] }),
    .init(id: "car-talk-puzzle", file: "CarTalkPuzzle/CarTalkPuzzle.swift", declaration: CarTalkPuzzleModel._modelDeclarationName,
        compilationIdentity: CarTalkPuzzleModel._compilationIdentity, checks: { [CarTalkPuzzleChecks.arithmetic, CarTalkPuzzleChecks.allSolutions, CarTalkPuzzleChecks.fivePieceSolutions] }),
    .init(id: "print-values", file: "SpecifyingSystems/AsynchronousInterface/PrintValues.swift", declaration: PrintValuesModel._modelDeclarationName,
        compilationIdentity: PrintValuesModel._compilationIdentity, checks: { [PrintValuesChecks.published] }),
    .init(id: "simple-math", file: "SpecifyingSystems/SimpleMath/SimpleMath.swift", declaration: SimpleMathModel._modelDeclarationName,
        compilationIdentity: SimpleMathModel._compilationIdentity, checks: { [SimpleMathChecks.published, SimpleMathChecks.repeatedAtom] }),
    .init(id: "transitive-closure", file: "TransitiveClosure/TransitiveClosure.swift", declaration: TransitiveClosureModel._modelDeclarationName,
        compilationIdentity: TransitiveClosureModel._compilationIdentity, checks: { [TransitiveClosureChecks.published] }),
    .init(id: "sums-even", file: "sums_even/SumsEven.swift", declaration: SumsEvenModel._modelDeclarationName,
        compilationIdentity: SumsEvenModel._compilationIdentity, checks: { [SumsEvenChecks.published, SumsEvenChecks.small] }),
    .init(id: "stones", file: "Stones/Stones.swift", declaration: StonesModel._modelDeclarationName,
        compilationIdentity: StonesModel._compilationIdentity, checks: { [StonesChecks.published, StonesChecks.small] })
]
