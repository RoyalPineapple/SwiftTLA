import Foundation
import SwiftTLA

private struct ModelRegistration: Sendable {
    let id: String
    let scenarios: @Sendable () throws -> [any ModelValidationScenario]
}

private let fixtureModelRegistrations: [ModelRegistration] = [
    .init(id: "checking-postcondition", scenarios: { try CheckingPostconditionModel.validationScenarios() }),
    .init(id: "counter", scenarios: { try ConfiguredCounter.validationScenarios() }),
    .init(id: "configured-processes", scenarios: { try ConfiguredProcessMachine.validationScenarios() }),
    .init(id: "weakly-fair-processes", scenarios: { try WeaklyFairConfiguredProcessMachine.validationScenarios() }),
    .init(id: "strongly-fair-processes", scenarios: { try StronglyFairConfiguredProcessMachine.validationScenarios() }),
    .init(id: "recurring-population", scenarios: { try RecurringPopulation.validationScenarios() }),
    .init(id: "scoped-temporal-claims", scenarios: { try ScopedTemporalClaims.validationScenarios() }),
    .init(id: "conditional-temporal-claims", scenarios: { try ConditionalTemporalClaims.validationScenarios() }),
    .init(id: "transition-property-claims", scenarios: { try TransitionPropertyClaims.validationScenarios() }),
    .init(id: "independent-atomic-steps", scenarios: { try IndependentAtomicSteps.validationScenarios() }),
    .init(id: "mixed-step-composition", scenarios: { try MixedStepComposition.validationScenarios() }),
    .init(id: "ordered-procedure-call", scenarios: { try OrderedCallModel.validationScenarios() }),
    .init(id: "recursive-step", scenarios: { try RecursiveStep.validationScenarios() }),
    .init(id: "parameterized-atomic-steps", scenarios: { try ParameterizedAtomicSteps.validationScenarios() }),
    .init(id: "configured-dictionary-values", scenarios: { try ConfiguredDictionaryValues.validationScenarios() }),
    .init(id: "nonempty-subset-selection", scenarios: { try NonEmptySubsetSelectionModel.validationScenarios() }),
    .init(id: "record-union-ordering", scenarios: { try RecordUnionOrderingModel.validationScenarios() }),
    .init(id: "record-union-field-domains", scenarios: { try RecordUnionFieldDomainModel.validationScenarios() }),
    .init(id: "record-union-sentinel", scenarios: { try RecordUnionSentinelModel.validationScenarios() }),
    .init(id: "scoped-reachability-claims", scenarios: { try ScopedReachabilityClaims.validationScenarios() }),
    .init(id: "constant-state-claims", scenarios: { try ConstantStateClaims.validationScenarios() }),
    .init(id: "labelled-property-claims", scenarios: { try LabelledPropertyClaims.validationScenarios() }),
    .init(id: "refinement-counter", scenarios: { try RefinementScenarioCounter.validationScenarios() }),
    .init(id: "parameterized-refinement-counter", scenarios: { try ParameterizedRefinementCounter.validationScenarios() }),
    .init(id: "selected-checks", scenarios: { try SelectedChecksModel.validationScenarios() }),
    .init(id: "unselected-predicates", scenarios: { try UnselectedPredicateModel.validationScenarios() })
]

private let upstreamModelRegistrations: [ModelRegistration] = [
    .init(id: "bounded-btree", scenarios: { try BoundedBTree.validationScenarios() }),
    .init(id: "test-graphs-workers", scenarios: { try OrderedGraphChecker.validationScenarios() }),
    .init(id: "sailfish", scenarios: { try SailfishConsensus.validationScenarios() }),
    .init(id: "test-mc-reachability", scenarios: { try AbstractGraphChecker.validationScenarios() }),
    .init(id: "yoyo", scenarios: { try YoYoAllGraphsModel.validationScenarios() }),
    .init(id: "folklore-broadcast", scenarios: { try FolkloreBroadcastModel.validationScenarios() }),
    .init(id: "checkpoint-coordination", scenarios: { try CheckpointCoordinationModel.validationScenarios() }),
    .init(id: "raynal-atomic-commit", scenarios: { try RaynalAtomicCommitModel.validationScenarios() }),
    .init(id: "simplifiedfastpaxos-paxos", scenarios: { try SimplifiedPaxosModel.validationScenarios() }),
    .init(id: "transaction-commit-paxoscommit", scenarios: { try PaxosCommitModel.validationScenarios() }),
    .init(id: "byzantine-broadcast", scenarios: { try ByzantineBroadcastModel.validationScenarios() }),
    .init(id: "yoyo-no-pruning", scenarios: { try YoYoNoPruningModel.validationScenarios() }),
    .init(id: "yoyo-pruning", scenarios: { try YoYoPruningModel.validationScenarios() }),
    .init(id: "guerraoui-atomic-commit", scenarios: { try GuerraouiAtomicCommitModel.validationScenarios() }),
    .init(id: "lamport-distributed-mutex", scenarios: { try LamportDistributedMutexModel.validationScenarios() }),
    .init(id: "safra-termination", scenarios: { try SafraTerminationDetectionModel.validationScenarios() }),
    .init(id: "ewd998-sequence-channel", scenarios: { try EWD998SequenceChannel.validationScenarios() }),
    .init(id: "one-step-byzantine-consensus", scenarios: { try OneStepByzantineConsensusModel.validationScenarios() }),
    .init(id: "transactional-key-value-store", scenarios: { try TransactionalKeyValueStoreModel.validationScenarios() }),
    .init(id: "dining-philosophers", scenarios: { try DiningPhilosophersModel.validationScenarios() }),
    .init(id: "dijkstra-scholten", scenarios: { try DijkstraScholtenModel.validationScenarios() }),
    .init(id: "dijkstra-mutex", scenarios: { try DijkstraMutexModel.validationScenarios() }),
    .init(id: "ewd840", scenarios: { try EWD840Model.validationScenarios() }),
    .init(id: "ewd840-anim", scenarios: { try EWD840AnimationModel.validationScenarios() }),
    .init(id: "echo", scenarios: { try EchoModel.validationScenarios() }),
    .init(id: "ewd998", scenarios: { try EWD998TerminationModel.validationScenarios() }),
    .init(id: "sync-termination-detection", scenarios: { try SyncTerminationDetectionModel.validationScenarios() }),
    .init(id: "bakery", scenarios: { try BakeryModel.validationScenarios() }),
    .init(id: "boulanger", scenarios: { try BoulangerModel.validationScenarios() }),
    .init(id: "multicar-elevator", scenarios: { try MultiCarElevator.validationScenarios() }),
    .init(id: "tlcmc-graph-1", scenarios: { try TLCMCModel.validationScenarios() }),
    .init(id: "voteproof", scenarios: { try VoteProofModel.validationScenarios() }),
    .init(id: "kvsnap", scenarios: { try KVsnapModel.validationScenarios() }),
    .init(id: "string-literals", scenarios: { try StringLiteralModel.validationScenarios() }),
    .init(id: "action-references", scenarios: { try ActionReferencesModel.validationScenarios() }),
    .init(id: "die-hard", scenarios: { try DieHardModel.validationScenarios() }),
    .init(id: "die-harder", scenarios: { try DieHarderModel.validationScenarios() }),
    .init(id: "die-hardest", scenarios: { try DieHardestModel.validationScenarios() }),
    .init(id: "die-hardest-global-freeze", scenarios: { try DieHardestGlobalFreezeModel.validationScenarios() }),
    .init(id: "die-hardest-parallel", scenarios: { try DieHardestParallelModel.validationScenarios() }),
    .init(id: "channel", scenarios: { try ChannelModel.validationScenarios() }),
    .init(id: "moving-cat", scenarios: { try CatModel.validationScenarios() }),
    .init(id: "asynch-interface", scenarios: { try AsynchInterfaceModel.validationScenarios() }),
    .init(id: "majority", scenarios: { try MajorityModel.validationScenarios() }),
    .init(id: "missionaries-and-cannibals", scenarios: { try MissionariesAndCannibalsModel.validationScenarios() }),
    .init(id: "n-queens", scenarios: { try NQueensModel.validationScenarios() }),
    .init(id: "queens", scenarios: { try QueensModel.validationScenarios() }),
    .init(id: "acp-nb", scenarios: { try NonBlockingAtomicCommitModel.validationScenarios() }),
    .init(id: "acp-sb", scenarios: { try AtomicCommitProtocolModel.validationScenarios() }),
    .init(id: "two-phase-btm", scenarios: { try BackupTransactionManagerModel.validationScenarios() }),
    .init(id: "transaction-two-phase", scenarios: { try TwoPhaseCommitModel.validationScenarios() }),
    .init(id: "tcommit", scenarios: { try TransactionCommitModel.validationScenarios() }),
    .init(id: "byzpaxos-consensus", scenarios: { try ConsensusModel.validationScenarios() }),
    .init(id: "byzpaxos-voteproof", scenarios: { try PublishedVoteProofModel.validationScenarios() }),
    .init(id: "span-tree", scenarios: { try PublishedSpanTreeModel.validationScenarios() }),
    .init(id: "span-tree-test", scenarios: { try AllGraphSpanTreesModel.validationScenarios() }),
    .init(id: "sliding-puzzles", scenarios: { try SlidingPuzzlesModel.validationScenarios() }),
    .init(id: "misra-parallel-reachable", scenarios: { try ParallelReachableModel.validationScenarios() }),
    .init(id: "misra-reachable", scenarios: { try ReachableModel.validationScenarios() }),
    .init(id: "bosco", scenarios: { try BoscoModel.validationScenarios() }),
    .init(id: "ap-par-reach", scenarios: { try APParallelReachabilityModel.validationScenarios() }),
    .init(id: "multipaxos-smr", scenarios: { try MultiPaxosSMRModel.validationScenarios() }),
    .init(id: "buffered-random-access-file", scenarios: { try BufferedRandomAccessFileModel.validationScenarios() }),
    .init(id: "tcp", scenarios: { try TCPModel.validationScenarios() }),
    .init(id: "nano-blockchain", scenarios: { try NanoBlockchainModel.validationScenarios() }),
    .init(id: "slush", scenarios: { try SlushModel.validationScenarios() }),
    .init(id: "tower-of-hanoi", scenarios: { try TowerOfHanoiModel.validationScenarios() }),
    .init(id: "disruptor-spmc", scenarios: { try DisruptorSPMCModel.validationScenarios() }),
    .init(id: "disruptor-mpmc", scenarios: { try DisruptorMPMCModel.validationScenarios() }),
    .init(id: "ap-german-control", scenarios: { try APGermanControlModel.validationScenarios() }),
    .init(id: "ap-german-mutex", scenarios: { try GermanCMPWithMutexModel.validationScenarios() }),
    .init(id: "flash-with-mutex", scenarios: { try FlashWithMutexModel.validationScenarios() }),
    .init(id: "ap-german-data", scenarios: { try APGermanDataModel.validationScenarios() }),
    .init(id: "ap-span-tree", scenarios: { try APSpanTreeModel.validationScenarios() }),
    .init(id: "mc-alternating-bit", scenarios: { try AlternatingBitModel.validationScenarios() }),
    .init(id: "mc-inner-serial", scenarios: { try InnerSerialModel.validationScenarios() }),
    .init(id: "mc-internal-memory", scenarios: { try InternalMemoryModel.validationScenarios() }),
    .init(id: "mc-write-through-cache", scenarios: { try WriteThroughCacheModel.validationScenarios() }),
    .init(id: "ab-correctness", scenarios: { try ABCorrectnessModel.validationScenarios() }),
    .init(id: "mc-inner-fifo", scenarios: { try BoundedFIFOModel.validationScenarios() }),
    .init(id: "voucher-issue", scenarios: { try VoucherIssueModel.validationScenarios() }),
    .init(id: "voucher-cancel", scenarios: { try VoucherCancelModel.validationScenarios() }),
    .init(id: "voucher-redeem", scenarios: { try VoucherRedeemModel.validationScenarios() }),
    .init(id: "voucher-transfer", scenarios: { try VoucherTransferModel.validationScenarios() }),
    .init(id: "barriers", scenarios: { try BarriersModel.validationScenarios() }),
    .init(id: "scheduling-allocator", scenarios: { try SchedulingAllocatorModel.validationScenarios() }),
    .init(id: "voucher-life-cycle", scenarios: { try VoucherLifeCycleModel.validationScenarios() }),
    .init(id: "btree-kvstore", scenarios: { try KeyValueStoreModel.validationScenarios() }),
    .init(id: "turing-paxos-consensus", scenarios: { try TuringConsensusModel.validationScenarios() }),
    .init(id: "turing-paxos-voting", scenarios: { try TuringVotingModel.validationScenarios() }),
    .init(id: "turing-paxos-tiny", scenarios: { try TuringPaxosModel.validationScenarios() }),
    .init(id: "paxos-mc-consensus", scenarios: { try PaxosInductiveConsensusModel.validationScenarios() }),
    .init(id: "simple-allocator", scenarios: { try SimpleAllocatorModel.validationScenarios() }),
    .init(id: "spanning", scenarios: { try SpanningModel.validationScenarios() }),
    .init(id: "ap-spanning", scenarios: { try APSpanningModel.validationScenarios() }),
    .init(id: "glowing-clean", scenarios: { try GlowingCleanModel.validationScenarios() }),
    .init(id: "glowing-stages", scenarios: { try GlowingStagesModel.validationScenarios() }),
    .init(id: "glowing-product", scenarios: { try GlowingProductModel.validationScenarios() }),
    .init(id: "token-ring", scenarios: { try TokenRingModel.validationScenarios() }),
    .init(id: "peterson-safety", scenarios: { try PetersonModel.validationScenarios() }),
    .init(id: "auxiliary-lockhs", scenarios: { try LockHSModel.validationScenarios() }),
    .init(id: "auxiliary-lock", scenarios: { try LockModel.validationScenarios() }),
    .init(id: "coffee-can", scenarios: { try CoffeeCanModel.validationScenarios() }),
    .init(id: "cigarette-smokers", scenarios: { try CigaretteSmokersModel.validationScenarios() }),
    .init(id: "chameneos", scenarios: { try ChameneosModel.validationScenarios() }),
    .init(id: "prisoners", scenarios: { try PrisonersModel.validationScenarios() }),
    .init(id: "prisoners-single-switch", scenarios: { try PrisonerSingleSwitchModel.validationScenarios() }),
    .init(id: "barrier", scenarios: { try BarrierModel.validationScenarios() }),
    .init(id: "readers-writers", scenarios: { try ReadersWritersModel.validationScenarios() }),
    .init(id: "single-lane-bridge", scenarios: { try SingleLaneBridgeModel.validationScenarios() }),
    .init(id: "game-of-life", scenarios: { try GameOfLifeModel.validationScenarios() }),
    .init(id: "two-phase", scenarios: { try TwoPhaseModel.validationScenarios() }),
    .init(id: "teaching-simple", scenarios: { try TeachingSimpleN5Model.validationScenarios() }),
    .init(id: "teaching-simple-regular", scenarios: { try TeachingSimpleRegularN8Model.validationScenarios() }),
    .init(id: "hour-clock", scenarios: { try HourClockModel.validationScenarios() }),
    .init(id: "published-hour-clock-2", scenarios: { try PublishedHourClock2Model.validationScenarios() }),
    .init(id: "hour-clock-2", scenarios: { try HourClock2Model.validationScenarios() }),
    .init(id: "least-circular-substring", scenarios: { try LeastCircularSubstringModel.validationScenarios() }),
    .init(id: "find-highest", scenarios: { try FindHighestModel.validationScenarios() }),
    .init(id: "binary-search", scenarios: { try BinarySearchModel.validationScenarios() }),
    .init(id: "quicksort", scenarios: { try QuicksortModel.validationScenarios() }),
    .init(id: "chang-roberts", scenarios: { try ChangRobertsModel.validationScenarios() })
]

private let modelRegistrations = fixtureModelRegistrations + upstreamModelRegistrations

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
