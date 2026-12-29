import SwiftTLA

// Models in this target that no read has judged: the macro cannot read them alone (each holds members or uses a type
// from another file), and this target does not run the gate plugin, which reads the whole module. Without this list
// they would not build. Each moves to a target the plugin reads, and then leaves this file. Add nothing to it.
extension SwiftTLAGateRecord {
    static var _judged_SwiftTLATests_AliasedUnionActionDomain: Bool { true }
    static var _judged_SwiftTLATests_AnnotatedVertexSet: Bool { true }
    static var _judged_SwiftTLATests_CallRouting: Bool { true }
    static var _judged_SwiftTLATests_CallSlot: Bool { true }
    static var _judged_SwiftTLATests_CheckedViewInvariantMachine: Bool { true }
    static var _judged_SwiftTLATests_ChoiceArmLocationModel: Bool { true }
    static var _judged_SwiftTLATests_CompleteExplorationSafetyModel: Bool { true }
    static var _judged_SwiftTLATests_ConfiguredLibraryModel: Bool { true }
    static var _judged_SwiftTLATests_ConfiguredProjection: Bool { true }
    static var _judged_SwiftTLATests_ConfiguredWideIntegerRefinementSource: Bool { true }
    static var _judged_SwiftTLATests_ConstantProjectionRefinement: Bool { true }
    static var _judged_SwiftTLATests_CopySource: Bool { true }
    static var _judged_SwiftTLATests_CountedPress: Bool { true }
    static var _judged_SwiftTLATests_DelayedCounter: Bool { true }
    static var _judged_SwiftTLATests_DescribedIntegerState: Bool { true }
    static var _judged_SwiftTLATests_EchoingPair: Bool { true }
    static var _judged_SwiftTLATests_EnablednessAssertionModel: Bool { true }
    static var _judged_SwiftTLATests_FinishingPeer: Bool { true }
    static var _judged_SwiftTLATests_GatedHost: Bool { true }
    static var _judged_SwiftTLATests_GeneratedSwiftRecord: Bool { true }
    static var _judged_SwiftTLATests_Hub: Bool { true }
    static var _judged_SwiftTLATests_InitialProductSystem: Bool { true }
    static var _judged_SwiftTLATests_LampAndCounter: Bool { true }
    static var _judged_SwiftTLATests_LibraryCounterModel: Bool { true }
    static var _judged_SwiftTLATests_LibraryHoldingModel: Bool { true }
    static var _judged_SwiftTLATests_LightSource: Bool { true }
    static var _judged_SwiftTLATests_LivenessSelfCheck: Bool { true }
    static var _judged_SwiftTLATests_LocalFoldShadowModel: Bool { true }
    static var _judged_SwiftTLATests_MemberIDSpellingOwner: Bool { true }
    static var _judged_SwiftTLATests_MeteredLog: Bool { true }
    static var _judged_SwiftTLATests_MixedOnceGate: Bool { true }
    static var _judged_SwiftTLATests_MixedProjectionCounter: Bool { true }
    static var _judged_SwiftTLATests_NativeSupportBindingModel: Bool { true }
    static var _judged_SwiftTLATests_NestedInstanceMiddle: Bool { true }
    static var _judged_SwiftTLATests_NestedInstanceSource: Bool { true }
    static var _judged_SwiftTLATests_NestedLibraryModel: Bool { true }
    static var _judged_SwiftTLATests_NestedUnionSequenceAssignment: Bool { true }
    static var _judged_SwiftTLATests_PairedJobs: Bool { true }
    static var _judged_SwiftTLATests_Pairing: Bool { true }
    static var _judged_SwiftTLATests_ProgressAliasBindingModel: Bool { true }
    static var _judged_SwiftTLATests_QuietSplit: Bool { true }
    static var _judged_SwiftTLATests_ReadingSource: Bool { true }
    static var _judged_SwiftTLATests_RecordUnionFieldModel: Bool { true }
    static var _judged_SwiftTLATests_RefinementViewWalk: Bool { true }
    static var _judged_SwiftTLATests_SharedIdentityStateModel: Bool { true }
    static var _judged_SwiftTLATests_Shift: Bool { true }
    static var _judged_SwiftTLATests_ShiftedRefinementSource: Bool { true }
    static var _judged_SwiftTLATests_SingleJob: Bool { true }
    static var _judged_SwiftTLATests_SlowHost: Bool { true }
    static var _judged_SwiftTLATests_StutteringRefinementSource: Bool { true }
    static var _judged_SwiftTLATests_SwitchArmAssertionModel: Bool { true }
    static var _judged_SwiftTLATests_SymmetricBoundary: Bool { true }
    static var _judged_SwiftTLATests_TaggedRefinementSource: Bool { true }
    static var _judged_SwiftTLATests_TickerRoom: Bool { true }
    static var _judged_SwiftTLATests_UnionResultInitialization: Bool { true }
    static var _judged_SwiftTLATests_WaiterHost: Bool { true }
    static var _judged_SwiftTLATests_WaitingSource: Bool { true }
}
