import Foundation
import SwiftTLA
import SwiftTLANativeCompiler

private struct ModelRegistration: Sendable {
    let id: String
    let file: String
    let declaration: String
    let scenarios: @Sendable () throws -> [any ModelValidationScenario]

    init<Scenario: ModelValidationScenario>(id: String, file: String, scenarios: @escaping @Sendable () throws -> [Scenario]) {
        self.id = id
        self.file = file
        declaration = String(describing: Scenario.Machine.self)
        self.scenarios = { try scenarios() }
    }
}

private let fixtureModelRegistrations: [ModelRegistration] = [
    .init(id: "checking-postcondition", file: "ValidationModels/CheckingPostcondition.swift", scenarios: { try CheckingPostconditionModel.validationScenarios() }),
    .init(id: "counter", file: "ValidationModels/ConfiguredCounter.swift", scenarios: { try ConfiguredCounter.validationScenarios() }),
    .init(id: "configured-processes", file: "ValidationModels/ConfiguredProcesses.swift", scenarios: { try ConfiguredProcessMachine.validationScenarios() }),
    .init(id: "weakly-fair-processes", file: "ValidationModels/ConfiguredProcesses.swift", scenarios: { try WeaklyFairConfiguredProcessMachine.validationScenarios() }),
    .init(id: "strongly-fair-processes", file: "ValidationModels/ConfiguredProcesses.swift", scenarios: { try StronglyFairConfiguredProcessMachine.validationScenarios() }),
    .init(id: "recurring-population", file: "ValidationModels/RecurringPopulation.swift", scenarios: { try RecurringPopulation.validationScenarios() }),
    .init(id: "scoped-temporal-claims", file: "ValidationModels/ScopedTemporalClaims.swift", scenarios: { try ScopedTemporalClaims.validationScenarios() }),
    .init(id: "conditional-temporal-claims", file: "ValidationModels/ConditionalTemporalClaims.swift", scenarios: { try ConditionalTemporalClaims.validationScenarios() }),
    .init(id: "transition-property-claims", file: "ValidationModels/TransitionPropertyClaims.swift", scenarios: { try TransitionPropertyClaims.validationScenarios() }),
    .init(id: "independent-atomic-steps", file: "ValidationModels/IndependentAtomicSteps.swift", scenarios: { try IndependentAtomicSteps.validationScenarios() }),
    .init(id: "mixed-step-composition", file: "ValidationModels/MixedStepComposition.swift", scenarios: { try MixedStepComposition.validationScenarios() }),
    .init(id: "ordered-procedure-call", file: "ValidationModels/OrderedCallModel.swift", scenarios: { try OrderedCallModel.validationScenarios() }),
    .init(id: "recursive-step", file: "ValidationModels/RecursiveStep.swift", scenarios: { try RecursiveStep.validationScenarios() }),
    .init(id: "parameterized-atomic-steps", file: "ValidationModels/ParameterizedAtomicSteps.swift", scenarios: { try ParameterizedAtomicSteps.validationScenarios() }),
    .init(id: "configured-dictionary-values", file: "ValidationModels/ConfiguredDictionaryValues.swift", scenarios: { try ConfiguredDictionaryValues.validationScenarios() }),
    .init(id: "nonempty-subset-selection", file: "ValidationModels/NonEmptySubsetSelection.swift", scenarios: { try NonEmptySubsetSelectionModel.validationScenarios() }),
    .init(id: "record-union-ordering", file: "ValidationModels/RecordUnionValues.swift", scenarios: { try RecordUnionOrderingModel.validationScenarios() }),
    .init(id: "record-union-field-domains", file: "ValidationModels/RecordUnionValues.swift", scenarios: { try RecordUnionFieldDomainModel.validationScenarios() }),
    .init(id: "record-union-sentinel", file: "ValidationModels/RecordUnionValues.swift", scenarios: { try RecordUnionSentinelModel.validationScenarios() }),
    .init(id: "scoped-reachability-claims", file: "ValidationModels/ScopedReachabilityClaims.swift", scenarios: { try ScopedReachabilityClaims.validationScenarios() }),
    .init(id: "constant-state-claims", file: "ValidationModels/ConstantStateClaims.swift", scenarios: { try ConstantStateClaims.validationScenarios() }),
    .init(id: "labelled-property-claims", file: "ValidationModels/LabelledPropertyClaims.swift", scenarios: { try LabelledPropertyClaims.validationScenarios() }),
    .init(id: "refinement-counter", file: "ValidationModels/RefinementScenarioCounter.swift", scenarios: { try RefinementScenarioCounter.validationScenarios() }),
    .init(id: "parameterized-refinement-counter", file: "ValidationModels/ParameterizedRefinementCounter.swift", scenarios: { try ParameterizedRefinementCounter.validationScenarios() }),
    .init(id: "selected-checks", file: "ValidationModels/CheckSelectionModels.swift", scenarios: { try SelectedChecksModel.validationScenarios() }),
    .init(id: "unselected-predicates", file: "ValidationModels/CheckSelectionModels.swift", scenarios: { try UnselectedPredicateModel.validationScenarios() })
]

private let upstreamModelRegistrations: [ModelRegistration] = [
    .init(id: "bounded-btree", file: "Examples/btree/BoundedBTree.swift", scenarios: { try BoundedBTree.validationScenarios() }),
    .init(id: "test-graphs-workers", file: "Examples/TLC/OrderedGraphChecker.swift", scenarios: { try OrderedGraphChecker.validationScenarios() }),
    .init(id: "sailfish", file: "Examples/dag-consensus/SailfishConsensus.swift", scenarios: { try SailfishConsensus.validationScenarios() }),
    .init(id: "test-mc-reachability", file: "Examples/TLC/AbstractGraphChecker.swift", scenarios: { try AbstractGraphChecker.validationScenarios() }),
    .init(id: "yoyo", file: "Examples/YoYo/YoYoAllGraphs.swift", scenarios: { try YoYoAllGraphsModel.validationScenarios() }),
    .init(id: "folklore-broadcast", file: "Examples/bcastFolklore/FolkloreBroadcast.swift", scenarios: { try FolkloreBroadcastModel.validationScenarios() }),
    .init(id: "checkpoint-coordination", file: "Examples/CheckpointCoordination/CheckpointCoordination.swift", scenarios: { try CheckpointCoordinationModel.validationScenarios() }),
    .init(id: "raynal-atomic-commit", file: "Examples/nbacc_ray97/RaynalAtomicCommit.swift", scenarios: { try RaynalAtomicCommitModel.validationScenarios() }),
    .init(id: "simplifiedfastpaxos-paxos", file: "Examples/SimplifiedFastPaxos/SimplifiedPaxos.swift", scenarios: { try SimplifiedPaxosModel.validationScenarios() }),
    .init(id: "transaction-commit-paxoscommit", file: "Examples/transaction_commit/PaxosCommit.swift", scenarios: { try PaxosCommitModel.validationScenarios() }),
    .init(id: "byzantine-broadcast", file: "Examples/bcastByz/ByzantineBroadcast.swift", scenarios: { try ByzantineBroadcastModel.validationScenarios() }),
    .init(id: "yoyo-no-pruning", file: "Examples/YoYo/YoYoNoPruning.swift", scenarios: { try YoYoNoPruningModel.validationScenarios() }),
    .init(id: "yoyo-pruning", file: "Examples/YoYo/YoYoPruning.swift", scenarios: { try YoYoPruningModel.validationScenarios() }),
    .init(id: "guerraoui-atomic-commit", file: "Examples/nbacg_guer01/GuerraouiAtomicCommit.swift", scenarios: { try GuerraouiAtomicCommitModel.validationScenarios() }),
    .init(id: "lamport-distributed-mutex", file: "Examples/lamport_mutex/LamportDistributedMutex.swift", scenarios: { try LamportDistributedMutexModel.validationScenarios() }),
    .init(id: "safra-termination", file: "Examples/ewd998/SafraTerminationDetection.swift", scenarios: { try SafraTerminationDetectionModel.validationScenarios() }),
    .init(id: "ewd998-sequence-channel", file: "Examples/ewd998/EWD998SequenceChannel.swift", scenarios: { try EWD998SequenceChannel.validationScenarios() }),
    .init(id: "one-step-byzantine-consensus", file: "Examples/cf1s-folklore/OneStepByzantineConsensus.swift", scenarios: { try OneStepByzantineConsensusModel.validationScenarios() }),
    .init(id: "transactional-key-value-store", file: "Examples/KeyValueStore/TransactionalKeyValueStore.swift", scenarios: { try TransactionalKeyValueStoreModel.validationScenarios() }),
    .init(id: "dining-philosophers", file: "Examples/DiningPhilosophers/DiningPhilosophers.swift", scenarios: { try DiningPhilosophersModel.validationScenarios() }),
    .init(id: "dijkstra-scholten", file: "Examples/ewd687a/DijkstraScholten.swift", scenarios: { try DijkstraScholtenModel.validationScenarios() }),
    .init(id: "dijkstra-mutex", file: "Examples/dijkstra-mutex/DijkstraMutex.swift", scenarios: { try DijkstraMutexModel.validationScenarios() }),
    .init(id: "ewd840", file: "Examples/ewd840/EWD840.swift", scenarios: { try EWD840Model.validationScenarios() }),
    .init(id: "ewd840-anim", file: "Examples/ewd840/EWD840Animation.swift", scenarios: { try EWD840AnimationModel.validationScenarios() }),
    .init(id: "echo", file: "Examples/echo/Echo.swift", scenarios: { try EchoModel.validationScenarios() }),
    .init(id: "ewd998", file: "Examples/ewd998/EWD998Termination.swift", scenarios: { try EWD998TerminationModel.validationScenarios() }),
    .init(id: "sync-termination-detection", file: "Examples/ewd840/SyncTerminationDetection.swift", scenarios: { try SyncTerminationDetectionModel.validationScenarios() }),
    .init(id: "bakery", file: "CanonicalCorpus/Bakery.swift", scenarios: { try BakeryModel.validationScenarios() }),
    .init(id: "boulanger", file: "CanonicalCorpus/Boulanger.swift", scenarios: { try BoulangerModel.validationScenarios() }),
    .init(id: "multicar-elevator", file: "Examples/MultiCarElevator/MultiCarElevator.swift", scenarios: { try MultiCarElevator.validationScenarios() }),
    .init(id: "kvsnap", file: "CanonicalCorpus/KVsnap.swift", scenarios: { try KVsnapModel.validationScenarios() }),
    .init(id: "string-literals", file: "Conformance/StringLiteralModel.swift", scenarios: { try StringLiteralModel.validationScenarios() }),
    .init(id: "action-references", file: "Conformance/ActionReferencesModel.swift", scenarios: { try ActionReferencesModel.validationScenarios() }),
    .init(id: "die-hard", file: "Examples/DieHard/DieHard.swift", scenarios: { try DieHardModel.validationScenarios() }),
    .init(id: "die-harder", file: "Examples/DieHard/DieHarder.swift", scenarios: { try DieHarderModel.validationScenarios() }),
    .init(id: "die-hardest", file: "Examples/DieHard/DieHardest.swift", scenarios: { try DieHardestModel.validationScenarios() }),
    .init(id: "die-hardest-global-freeze", file: "Examples/DieHard/DieHardestGlobalFreeze.swift", scenarios: { try DieHardestGlobalFreezeModel.validationScenarios() }),
    .init(id: "die-hardest-parallel", file: "Examples/DieHard/DieHardestParallel.swift", scenarios: { try DieHardestParallelModel.validationScenarios() }),
    .init(id: "channel", file: "Examples/SpecifyingSystems/Composing/Channel.swift", scenarios: { try ChannelModel.validationScenarios() }),
    .init(id: "moving-cat", file: "Examples/Moving_Cat_Puzzle/Cat.swift", scenarios: { try CatModel.validationScenarios() }),
    .init(id: "asynch-interface", file: "Examples/SpecifyingSystems/AsynchronousInterface/AsynchInterface.swift", scenarios: { try AsynchInterfaceModel.validationScenarios() }),
    .init(id: "majority", file: "Examples/Majority/Majority.swift", scenarios: { try MajorityModel.validationScenarios() }),
    .init(id: "missionaries-and-cannibals", file: "Examples/MissionariesAndCannibals/MissionariesAndCannibals.swift", scenarios: { try MissionariesAndCannibalsModel.validationScenarios() }),
    .init(id: "n-queens", file: "Examples/N-Queens/NQueens.swift", scenarios: { try NQueensModel.validationScenarios() }),
    .init(id: "queens", file: "Examples/N-Queens/Queens.swift", scenarios: { try QueensModel.validationScenarios() }),
    .init(id: "acp-nb", file: "Examples/acp/NonBlockingAtomicCommit.swift", scenarios: { try NonBlockingAtomicCommitModel.validationScenarios() }),
    .init(id: "acp-sb", file: "Examples/acp/AtomicCommitProtocol.swift", scenarios: { try AtomicCommitProtocolModel.validationScenarios() }),
    .init(id: "two-phase-btm", file: "Examples/transaction_commit/BackupTransactionManager.swift", scenarios: { try BackupTransactionManagerModel.validationScenarios() }),
    .init(id: "transaction-two-phase", file: "Examples/transaction_commit/TwoPhaseCommit.swift", scenarios: { try TwoPhaseCommitModel.validationScenarios() }),
    .init(id: "tcommit", file: "Examples/transaction_commit/TransactionCommit.swift", scenarios: { try TransactionCommitModel.validationScenarios() }),
    .init(id: "byzpaxos-consensus", file: "Examples/byzpaxos/Consensus.swift", scenarios: { try ConsensusModel.validationScenarios() }),
    .init(id: "byzpaxos-voteproof", file: "Examples/byzpaxos/PublishedVoteProof.swift", scenarios: { try PublishedVoteProofModel.validationScenarios() }),
    .init(id: "span-tree", file: "Examples/SpanningTree/PublishedSpanTree.swift", scenarios: { try PublishedSpanTreeModel.validationScenarios() }),
    .init(id: "span-tree-test", file: "Examples/SpanningTree/AllGraphSpanTrees.swift", scenarios: { try AllGraphSpanTreesModel.validationScenarios() }),
    .init(id: "sliding-puzzles", file: "Examples/SlidingPuzzles/SlidingPuzzles.swift", scenarios: { try SlidingPuzzlesModel.validationScenarios() }),
    .init(id: "misra-parallel-reachable", file: "Examples/MisraReachability/ParallelReachable.swift", scenarios: { try ParallelReachableModel.validationScenarios() }),
    .init(id: "misra-reachable", file: "Examples/MisraReachability/Reachable.swift", scenarios: { try ReachableModel.validationScenarios() }),
    .init(id: "bosco", file: "Examples/bosco/Bosco.swift", scenarios: { try BoscoModel.validationScenarios() }),
    .init(id: "ap-par-reach", file: "Examples/MisraReachability/APParallelReachability.swift", scenarios: { try APParallelReachabilityModel.validationScenarios() }),
    .init(id: "multipaxos-smr", file: "Examples/MultiPaxos-SMR/MultiPaxosSMR.swift", scenarios: { try MultiPaxosSMRModel.validationScenarios() }),
    .init(id: "buffered-random-access-file", file: "Examples/braf/BufferedRandomAccessFile.swift", scenarios: { try BufferedRandomAccessFileModel.validationScenarios() }),
    .init(id: "tcp", file: "Examples/tcp/TCP.swift", scenarios: { try TCPModel.validationScenarios() }),
    .init(id: "nano-blockchain", file: "Examples/NanoBlockchain/NanoBlockchain.swift", scenarios: { try NanoBlockchainModel.validationScenarios() }),
    .init(id: "slush", file: "Examples/SlushProtocol/Slush.swift", scenarios: { try SlushModel.validationScenarios() }),
    .init(id: "tower-of-hanoi", file: "Examples/tower_of_hanoi/TowerOfHanoi.swift", scenarios: { try TowerOfHanoiModel.validationScenarios() }),
    .init(id: "disruptor-spmc", file: "Examples/Disruptor/DisruptorSPMC.swift", scenarios: { try DisruptorSPMCModel.validationScenarios() }),
    .init(id: "disruptor-mpmc", file: "Examples/Disruptor/DisruptorMPMC.swift", scenarios: { try DisruptorMPMCModel.validationScenarios() }),
    .init(id: "ap-german-control", file: "Examples/GermanProtocol/APGermanControl.swift", scenarios: { try APGermanControlModel.validationScenarios() }),
    .init(id: "ap-german-mutex", file: "Examples/GermanProtocol/GermanCMPWithMutex.swift", scenarios: { try GermanCMPWithMutexModel.validationScenarios() }),
    .init(id: "flash-with-mutex", file: "Examples/FlashProtocol/FlashWithMutex.swift", scenarios: { try FlashWithMutexModel.validationScenarios() }),
    .init(id: "ap-german-data", file: "Examples/GermanProtocol/APGermanData.swift", scenarios: { try APGermanDataModel.validationScenarios() }),
    .init(id: "ap-span-tree", file: "Examples/SpanningTree/APSpanTree.swift", scenarios: { try APSpanTreeModel.validationScenarios() }),
    .init(id: "mc-alternating-bit", file: "Examples/SpecifyingSystems/TLC/AlternatingBit.swift", scenarios: { try AlternatingBitModel.validationScenarios() }),
    .init(id: "mc-inner-serial", file: "Examples/SpecifyingSystems/AdvancedExamples/InnerSerial.swift", scenarios: { try InnerSerialModel.validationScenarios() }),
    .init(id: "mc-internal-memory", file: "Examples/SpecifyingSystems/CachingMemory/InternalMemory.swift", scenarios: { try InternalMemoryModel.validationScenarios() }),
    .init(id: "mc-write-through-cache", file: "Examples/SpecifyingSystems/CachingMemory/WriteThroughCache.swift", scenarios: { try WriteThroughCacheModel.validationScenarios() }),
    .init(id: "ab-correctness", file: "Examples/SpecifyingSystems/TLC/ABCorrectness.swift", scenarios: { try ABCorrectnessModel.validationScenarios() }),
    .init(id: "mc-inner-fifo", file: "Examples/SpecifyingSystems/FIFO/BoundedFIFO.swift", scenarios: { try BoundedFIFOModel.validationScenarios() }),
    .init(id: "voucher-issue", file: "Examples/byihive/VoucherIssue.swift", scenarios: { try VoucherIssueModel.validationScenarios() }),
    .init(id: "voucher-cancel", file: "Examples/byihive/VoucherCancel.swift", scenarios: { try VoucherCancelModel.validationScenarios() }),
    .init(id: "voucher-redeem", file: "Examples/byihive/VoucherRedeem.swift", scenarios: { try VoucherRedeemModel.validationScenarios() }),
    .init(id: "voucher-transfer", file: "Examples/byihive/VoucherTransfer.swift", scenarios: { try VoucherTransferModel.validationScenarios() }),
    .init(id: "barriers", file: "Examples/barriers/Barriers.swift", scenarios: { try BarriersModel.validationScenarios() }),
    .init(id: "scheduling-allocator", file: "Examples/allocator/SchedulingAllocator.swift", scenarios: { try SchedulingAllocatorModel.validationScenarios() }),
    .init(id: "voucher-life-cycle", file: "Examples/byihive/VoucherLifeCycle.swift", scenarios: { try VoucherLifeCycleModel.validationScenarios() }),
    .init(id: "btree-kvstore", file: "Examples/btree/KeyValueStore.swift", scenarios: { try KeyValueStoreModel.validationScenarios() }),
    .init(id: "turing-paxos-consensus", file: "Examples/PaxosHowToWinATuringAward/TuringConsensus.swift", scenarios: { try TuringConsensusModel.validationScenarios() }),
    .init(id: "turing-paxos-voting", file: "Examples/Paxos/TuringVoting.swift", scenarios: { try TuringVotingModel.validationScenarios() }),
    .init(id: "turing-paxos-tiny", file: "Examples/Paxos/TuringPaxos.swift", scenarios: { try TuringPaxosModel.validationScenarios() }),
    .init(id: "paxos-mc-consensus", file: "Examples/Paxos/PaxosInductiveConsensus.swift", scenarios: { try PaxosInductiveConsensusModel.validationScenarios() }),
    .init(id: "simple-allocator", file: "Examples/allocator/SimpleAllocator.swift", scenarios: { try SimpleAllocatorModel.validationScenarios() }),
    .init(id: "spanning", file: "Examples/spanning/Spanning.swift", scenarios: { try SpanningModel.validationScenarios() }),
    .init(id: "ap-spanning", file: "Examples/spanning/APSpanning.swift", scenarios: { try APSpanningModel.validationScenarios() }),
    .init(id: "glowing-clean", file: "Examples/glowingRaccoon/GlowingClean.swift", scenarios: { try GlowingCleanModel.validationScenarios() }),
    .init(id: "glowing-stages", file: "Examples/glowingRaccoon/GlowingStages.swift", scenarios: { try GlowingStagesModel.validationScenarios() }),
    .init(id: "glowing-product", file: "Examples/glowingRaccoon/GlowingProduct.swift", scenarios: { try GlowingProductModel.validationScenarios() }),
    .init(id: "token-ring", file: "Examples/ewd426/TokenRing.swift", scenarios: { try TokenRingModel.validationScenarios() }),
    .init(id: "peterson-safety", file: "Examples/locks_auxiliary_vars/Peterson.swift", scenarios: { try PetersonModel.validationScenarios() }),
    .init(id: "auxiliary-lockhs", file: "Examples/locks_auxiliary_vars/LockHS.swift", scenarios: { try LockHSModel.validationScenarios() }),
    .init(id: "auxiliary-lock", file: "Examples/locks_auxiliary_vars/Lock.swift", scenarios: { try LockModel.validationScenarios() }),
    .init(id: "coffee-can", file: "Examples/CoffeeCan/CoffeeCan.swift", scenarios: { try CoffeeCanModel.validationScenarios() }),
    .init(id: "cigarette-smokers", file: "Examples/CigaretteSmokers/CigaretteSmokers.swift", scenarios: { try CigaretteSmokersModel.validationScenarios() }),
    .init(id: "chameneos", file: "Examples/Chameneos/Chameneos.swift", scenarios: { try ChameneosModel.validationScenarios() }),
    .init(id: "prisoners", file: "Examples/Prisoners/Prisoners.swift", scenarios: { try PrisonersModel.validationScenarios() }),
    .init(id: "prisoners-single-switch", file: "Examples/Prisoners_Single_Switch/PrisonerSingleSwitch.swift", scenarios: { try PrisonerSingleSwitchModel.validationScenarios() }),
    .init(id: "barrier", file: "Examples/barriers/Barrier.swift", scenarios: { try BarrierModel.validationScenarios() }),
    .init(id: "readers-writers", file: "Examples/ReadersWriters/ReadersWriters.swift", scenarios: { try ReadersWritersModel.validationScenarios() }),
    .init(id: "single-lane-bridge", file: "Examples/SingleLaneBridge/SingleLaneBridge.swift", scenarios: { try SingleLaneBridgeModel.validationScenarios() }),
    .init(id: "game-of-life", file: "Examples/GameOfLife/GameOfLife.swift", scenarios: { try GameOfLifeModel.validationScenarios() }),
    .init(id: "two-phase", file: "Examples/TwoPhase/TwoPhase.swift", scenarios: { try TwoPhaseModel.validationScenarios() }),
    .init(id: "teaching-simple", file: "Examples/TeachingConcurrency/TeachingConcurrency_Simple.swift", scenarios: { try TeachingSimpleN5Model.validationScenarios() }),
    .init(id: "teaching-simple-regular", file: "Examples/TeachingConcurrency/TeachingConcurrency_SimpleRegular.swift", scenarios: { try TeachingSimpleRegularN8Model.validationScenarios() }),
    .init(id: "hour-clock", file: "Examples/SpecifyingSystems/HourClock/HourClock.swift", scenarios: { try HourClockModel.validationScenarios() }),
    .init(id: "published-hour-clock-2", file: "Examples/SpecifyingSystems/HourClock/PublishedHourClock2.swift", scenarios: { try PublishedHourClock2Model.validationScenarios() }),
    .init(id: "hour-clock-2", file: "Examples/SpecifyingSystems/HourClock/HourClock2.swift", scenarios: { try HourClock2Model.validationScenarios() }),
    .init(id: "least-circular-substring", file: "Examples/LeastCircularSubstring/LeastCircularSubstring.swift", scenarios: { try LeastCircularSubstringModel.validationScenarios() }),
    .init(id: "find-highest", file: "Examples/LearnProofs/FindHighest.swift", scenarios: { try FindHighestModel.validationScenarios() }),
    .init(id: "binary-search", file: "Examples/LoopInvariance/BinarySearch.swift", scenarios: { try BinarySearchModel.validationScenarios() }),
    .init(id: "quicksort", file: "Examples/LoopInvariance/Quicksort.swift", scenarios: { try QuicksortModel.validationScenarios() }),
    .init(id: "chang-roberts", file: "Examples/chang_roberts/ChangRoberts.swift", scenarios: { try ChangRobertsModel.validationScenarios() })
]

private let modelRegistrations = fixtureModelRegistrations + upstreamModelRegistrations

/// The native registration and the source file select the same declaration independently.
package func renderCorpusValidation<Scenario: ModelValidationScenario>(_ scenario: Scenario,
    rendered: RenderedSpecification? = nil, root: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)) throws -> RenderedSpecification {
    if let rendered {
        guard rendered.compiledValidationName == scenario.name,
              case .compiled(let identity, _, _) = rendered.tlaBundle.provenance,
              identity.value == scenario.compilationIdentity else {
            throw EvidenceFormatError.invalidField(record: scenario.name, field: "compiled validation identity")
        }
        return rendered
    }
    let owner = String(describing: Scenario.Machine.self)
    let directory = root.appendingPathComponent("Sources/UpstreamParity")
    func load(_ name: String) throws -> CompiledModel {
        // The random-access file is an abstract refinement target with no independently registered validation.
        let file = modelRegistrations.first { $0.declaration == name }?.file
            ?? (name == "RandomAccessFileModel" ? "Examples/braf/RandomAccessFile.swift" : nil)
        guard let file else { throw EvidenceFormatError.invalidField(record: name, field: "authored model source") }
        return try CompiledModel(contentsOf: directory.appendingPathComponent(file), declarationNamed: name)
    }
    let compiled = try load(owner)
    var pending = compiled.refinementTargetNames
    var targets: [String: CompiledModel] = [:]
    while let name = pending.popLast() {
        guard targets[name] == nil else { continue }
        let target = try load(name)
        targets[name] = target
        pending.append(contentsOf: target.refinementTargetNames)
    }
    return try compiled.render(validation: scenario, linking: Array(targets.values))
}

func hasUpstreamModelValidationRegistration(_ id: String) -> Bool {
    upstreamModelRegistrations.contains { $0.id == id }
}

package func modelValidationScenarios(for id: String) throws -> [any ModelValidationScenario]? {
    guard let registration = modelRegistrations.first(where: { $0.id == id }) else { return nil }
    return try registration.scenarios()
}

package func modelValidationScenarios() throws -> [(id: String, scenario: any ModelValidationScenario)] {
    let root = try RetainedFiles.projectRoot(URL(fileURLWithPath: FileManager.default.currentDirectoryPath))
    let manifest = try JSONDecoder().decode(FiniteGraphManifest.self,
        from: Data(contentsOf: root.appendingPathComponent("Verification/FiniteGraph/cases.json")))
    let resolved = try modelRegistrations.flatMap { model in
        let scenarios = try model.scenarios()
        guard !scenarios.isEmpty else {
            throw EvidenceFormatError.invalidField(record: model.id, field: "no scenarios")
        }
        return try scenarios.flatMap { scenario in
            let caseIDs = manifest.cases.compactMap { declaration -> String? in
                guard declaration.sourceModel.rawValue == model.id,
                      declaration.scenario == scenario.name else { return nil }
                if case .assumptionsOnly = declaration.comparisonMode { return nil }
                return declaration.id
            }
            if !caseIDs.isEmpty {
                return caseIDs.map { (id: $0, scenario: scenario) }
            }
            let diagnosticID = "diagnostic-\(model.id)-\(scenario.name.lowercased())"
            guard diagnosticID.range(of: "^[a-z0-9_-]+$", options: .regularExpression) != nil else {
                throw EvidenceFormatError.invalidField(record: model.id, field: "scenario ID")
            }
            return [(id: diagnosticID, scenario: scenario)]
        }
    }
    guard Set(resolved.map(\.id)).count == resolved.count else {
        throw EvidenceFormatError.invalidField(record: "model validation scenarios", field: "duplicate case ID")
    }
    return resolved
}
