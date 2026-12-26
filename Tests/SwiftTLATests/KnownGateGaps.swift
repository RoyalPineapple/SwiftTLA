import SwiftTLA

// Models in this target that no read has judged: the macro cannot read them alone (each holds members or uses a type
// from another file), and this target does not run the gate plugin, which reads the whole module. Without this list
// they would not build. Each moves to a target the plugin reads, and then leaves this file. Add nothing to it.
extension SwiftTLAGateRecord {
    static var _judged_SwiftTLATests_AlarmEstate: Bool { true }
    static var _judged_SwiftTLATests_AlarmHome: Bool { true }
    static var _judged_SwiftTLATests_AlarmKeeper: Bool { true }
    static var _judged_SwiftTLATests_AliasedUnionActionDomain: Bool { true }
    static var _judged_SwiftTLATests_AnnotatedVertexSet: Bool { true }
    static var _judged_SwiftTLATests_AnsweringHolder: Bool { true }
    static var _judged_SwiftTLATests_ArrayQueue: Bool { true }
    static var _judged_SwiftTLATests_AskingClerk: Bool { true }
    static var _judged_SwiftTLATests_BoundaryRequester: Bool { true }
    static var _judged_SwiftTLATests_ButtonEcho: Bool { true }
    static var _judged_SwiftTLATests_CallRouting: Bool { true }
    static var _judged_SwiftTLATests_CallSlot: Bool { true }
    static var _judged_SwiftTLATests_CheckedViewInvariantMachine: Bool { true }
    static var _judged_SwiftTLATests_ChoiceArmLocationModel: Bool { true }
    static var _judged_SwiftTLATests_ClerkCaller: Bool { true }
    static var _judged_SwiftTLATests_CompleteExplorationSafetyModel: Bool { true }
    static var _judged_SwiftTLATests_ConfiguredLibraryModel: Bool { true }
    static var _judged_SwiftTLATests_ConfiguredProjection: Bool { true }
    static var _judged_SwiftTLATests_ConfiguredWideIntegerRefinementSource: Bool { true }
    static var _judged_SwiftTLATests_ConstantProjectionRefinement: Bool { true }
    static var _judged_SwiftTLATests_CopySource: Bool { true }
    static var _judged_SwiftTLATests_CountedPress: Bool { true }
    static var _judged_SwiftTLATests_CountedTicks: Bool { true }
    static var _judged_SwiftTLATests_DelayedCounter: Bool { true }
    static var _judged_SwiftTLATests_DescribedIntegerState: Bool { true }
    static var _judged_SwiftTLATests_DetailedDispatch: Bool { true }
    static var _judged_SwiftTLATests_DetailedPanel: Bool { true }
    static var _judged_SwiftTLATests_DomainRestrictedCaller: Bool { true }
    static var _judged_SwiftTLATests_Doorbell: Bool { true }
    static var _judged_SwiftTLATests_EchoLamp: Bool { true }
    static var _judged_SwiftTLATests_EchoingPair: Bool { true }
    static var _judged_SwiftTLATests_EnablednessAssertionModel: Bool { true }
    static var _judged_SwiftTLATests_ExportDoorbell: Bool { true }
    static var _judged_SwiftTLATests_ExportHub: Bool { true }
    static var _judged_SwiftTLATests_FairShift: Bool { true }
    static var _judged_SwiftTLATests_FinishingPeer: Bool { true }
    static var _judged_SwiftTLATests_FlatAlarmEstate: Bool { true }
    static var _judged_SwiftTLATests_FlatAlarmHome: Bool { true }
    static var _judged_SwiftTLATests_FlatHouse: Bool { true }
    static var _judged_SwiftTLATests_ForgetfulLendingCounter: Bool { true }
    static var _judged_SwiftTLATests_FramedProcedureClient: Bool { true }
    static var _judged_SwiftTLATests_FramedProcedureOwner: Bool { true }
    static var _judged_SwiftTLATests_GatedHost: Bool { true }
    static var _judged_SwiftTLATests_GeneratedSwiftRecord: Bool { true }
    static var _judged_SwiftTLATests_GuardedReplyCaller: Bool { true }
    static var _judged_SwiftTLATests_HandledDoorbell: Bool { true }
    static var _judged_SwiftTLATests_HandledLinkedDoorbell: Bool { true }
    static var _judged_SwiftTLATests_HolderImplicitOwnField: Bool { true }
    static var _judged_SwiftTLATests_HolderLinkedAwait: Bool { true }
    static var _judged_SwiftTLATests_House: Bool { true }
    static var _judged_SwiftTLATests_Hub: Bool { true }
    static var _judged_SwiftTLATests_InitialProductSystem: Bool { true }
    static var _judged_SwiftTLATests_LampAndCounter: Bool { true }
    static var _judged_SwiftTLATests_LendingCounter: Bool { true }
    static var _judged_SwiftTLATests_LibraryCounterModel: Bool { true }
    static var _judged_SwiftTLATests_LibraryHoldingModel: Bool { true }
    static var _judged_SwiftTLATests_LightSource: Bool { true }
    static var _judged_SwiftTLATests_LinkedAnnouncer: Bool { true }
    static var _judged_SwiftTLATests_LinkedDoorbell: Bool { true }
    static var _judged_SwiftTLATests_LinkedDoorbellHouse: Bool { true }
    static var _judged_SwiftTLATests_LinkedHub: Bool { true }
    static var _judged_SwiftTLATests_LinkedKeywordCaller: Bool { true }
    static var _judged_SwiftTLATests_LinkedLamps: Bool { true }
    static var _judged_SwiftTLATests_LinkedParcelQueue: Bool { true }
    static var _judged_SwiftTLATests_LinkedShift: Bool { true }
    static var _judged_SwiftTLATests_LiteralTicks: Bool { true }
    static var _judged_SwiftTLATests_LivenessSelfCheck: Bool { true }
    static var _judged_SwiftTLATests_LocalFoldShadowModel: Bool { true }
    static var _judged_SwiftTLATests_MemberIDSpellingOwner: Bool { true }
    static var _judged_SwiftTLATests_MeteredLog: Bool { true }
    static var _judged_SwiftTLATests_MixedOnceGate: Bool { true }
    static var _judged_SwiftTLATests_MixedProjectionCounter: Bool { true }
    static var _judged_SwiftTLATests_MutantFairGroupSearch: Bool { true }
    static var _judged_SwiftTLATests_NativeSupportBindingModel: Bool { true }
    static var _judged_SwiftTLATests_NestedInstanceMiddle: Bool { true }
    static var _judged_SwiftTLATests_NestedInstanceSource: Bool { true }
    static var _judged_SwiftTLATests_NestedLibraryModel: Bool { true }
    static var _judged_SwiftTLATests_NestedOffice: Bool { true }
    static var _judged_SwiftTLATests_NestedUnionSequenceAssignment: Bool { true }
    static var _judged_SwiftTLATests_Office: Bool { true }
    static var _judged_SwiftTLATests_OrderChainPanel: Bool { true }
    static var _judged_SwiftTLATests_OwnedAnnouncer: Bool { true }
    static var _judged_SwiftTLATests_OwnedDoorbell: Bool { true }
    static var _judged_SwiftTLATests_OwnedParcelQueue: Bool { true }
    static var _judged_SwiftTLATests_OwnedShift: Bool { true }
    static var _judged_SwiftTLATests_PairedJobs: Bool { true }
    static var _judged_SwiftTLATests_PairedLamps: Bool { true }
    static var _judged_SwiftTLATests_Pairing: Bool { true }
    static var _judged_SwiftTLATests_Porch: Bool { true }
    static var _judged_SwiftTLATests_ProgressAliasBindingModel: Bool { true }
    static var _judged_SwiftTLATests_QuietRoom: Bool { true }
    static var _judged_SwiftTLATests_QuietSplit: Bool { true }
    static var _judged_SwiftTLATests_ReadingDoorbell: Bool { true }
    static var _judged_SwiftTLATests_ReadingSource: Bool { true }
    static var _judged_SwiftTLATests_RecordUnionFieldModel: Bool { true }
    static var _judged_SwiftTLATests_RecorderBox: Bool { true }
    static var _judged_SwiftTLATests_RecorderShelf: Bool { true }
    static var _judged_SwiftTLATests_RefinementViewWalk: Bool { true }
    static var _judged_SwiftTLATests_Remote: Bool { true }
    static var _judged_SwiftTLATests_RenamedDirectCaller: Bool { true }
    static var _judged_SwiftTLATests_RenamedForwardedClient: Bool { true }
    static var _judged_SwiftTLATests_RenamedLinkedOwner: Bool { true }
    static var _judged_SwiftTLATests_RenamedRecorderBox: Bool { true }
    static var _judged_SwiftTLATests_RenamedSplit: Bool { true }
    static var _judged_SwiftTLATests_ReorderedTicks: Bool { true }
    static var _judged_SwiftTLATests_ReplyOwner: Bool { true }
    static var _judged_SwiftTLATests_Room: Bool { true }
    static var _judged_SwiftTLATests_RoomyLinkedDoorbell: Bool { true }
    static var _judged_SwiftTLATests_ScopedRequestClient: Bool { true }
    static var _judged_SwiftTLATests_ScopedRequestOwner: Bool { true }
    static var _judged_SwiftTLATests_SharedIdentityStateModel: Bool { true }
    static var _judged_SwiftTLATests_Shift: Bool { true }
    static var _judged_SwiftTLATests_ShiftedRefinementSource: Bool { true }
    static var _judged_SwiftTLATests_SimpleDispatch: Bool { true }
    static var _judged_SwiftTLATests_SimplePanel: Bool { true }
    static var _judged_SwiftTLATests_SingleJob: Bool { true }
    static var _judged_SwiftTLATests_SlowHost: Bool { true }
    static var _judged_SwiftTLATests_SplitAndEcho: Bool { true }
    static var _judged_SwiftTLATests_Stereo: Bool { true }
    static var _judged_SwiftTLATests_StuckBell: Bool { true }
    static var _judged_SwiftTLATests_StuckRally: Bool { true }
    static var _judged_SwiftTLATests_StutteringRefinementSource: Bool { true }
    static var _judged_SwiftTLATests_SwitchArmAssertionModel: Bool { true }
    static var _judged_SwiftTLATests_SymmetricBoundary: Bool { true }
    static var _judged_SwiftTLATests_TaggedRefinementSource: Bool { true }
    static var _judged_SwiftTLATests_TallyDesk: Bool { true }
    static var _judged_SwiftTLATests_TallyWatcher: Bool { true }
    static var _judged_SwiftTLATests_TickBox: Bool { true }
    static var _judged_SwiftTLATests_TickerRoom: Bool { true }
    static var _judged_SwiftTLATests_UnionResultInitialization: Bool { true }
    static var _judged_SwiftTLATests_UnpromisedFairGroupSearch: Bool { true }
    static var _judged_SwiftTLATests_WaiterHost: Bool { true }
    static var _judged_SwiftTLATests_WaitingSource: Bool { true }
    static var _judged_SwiftTLATests_WireCapacityOne: Bool { true }
    static var _judged_SwiftTLATests_WireCapacityThree: Bool { true }
    static var _judged_SwiftTLATests_WireCapacityTwo: Bool { true }
    static var _judged_SwiftTLATests_WorkDesk: Bool { true }
}

extension SwiftTLAGateRecord {
    /// The same models, by name. No gate counted what their steps send on their links, so each takes the compiler's
    /// stand-in count of its send sites (`SwiftBackend.standInMostSends`) until it moves. A model missing from this list
    /// and from the plugin's record has no count, and its first step stops.
    var _knownGateGaps_SwiftTLATests: [String] {
        [
            "AlarmEstate",
            "AlarmHome",
            "AlarmKeeper",
            "AliasedUnionActionDomain",
            "AnnotatedVertexSet",
            "AnsweringHolder",
            "ArrayQueue",
            "AskingClerk",
            "BoundaryRequester",
            "ButtonEcho",
            "CallRouting",
            "CallSlot",
            "CheckedViewInvariantMachine",
            "ChoiceArmLocationModel",
            "ClerkCaller",
            "CompleteExplorationSafetyModel",
            "ConfiguredLibraryModel",
            "ConfiguredProjection",
            "ConfiguredWideIntegerRefinementSource",
            "ConstantProjectionRefinement",
            "CopySource",
            "CountedPress",
            "CountedTicks",
            "DelayedCounter",
            "DescribedIntegerState",
            "DetailedDispatch",
            "DetailedPanel",
            "DomainRestrictedCaller",
            "Doorbell",
            "EchoLamp",
            "EchoingPair",
            "EnablednessAssertionModel",
            "ExportDoorbell",
            "ExportHub",
            "FairShift",
            "FinishingPeer",
            "FlatAlarmEstate",
            "FlatAlarmHome",
            "FlatHouse",
            "ForgetfulLendingCounter",
            "FramedProcedureClient",
            "FramedProcedureOwner",
            "GatedHost",
            "GeneratedSwiftRecord",
            "GuardedReplyCaller",
            "HandledDoorbell",
            "HandledLinkedDoorbell",
            "HolderImplicitOwnField",
            "HolderLinkedAwait",
            "House",
            "Hub",
            "InitialProductSystem",
            "LampAndCounter",
            "LendingCounter",
            "LibraryCounterModel",
            "LibraryHoldingModel",
            "LightSource",
            "LinkedAnnouncer",
            "LinkedDoorbell",
            "LinkedDoorbellHouse",
            "LinkedHub",
            "LinkedKeywordCaller",
            "LinkedLamps",
            "LinkedParcelQueue",
            "LinkedShift",
            "LiteralTicks",
            "LivenessSelfCheck",
            "LocalFoldShadowModel",
            "MemberIDSpellingOwner",
            "MeteredLog",
            "MixedOnceGate",
            "MixedProjectionCounter",
            "MutantFairGroupSearch",
            "NativeSupportBindingModel",
            "NestedInstanceMiddle",
            "NestedInstanceSource",
            "NestedLibraryModel",
            "NestedOffice",
            "NestedUnionSequenceAssignment",
            "Office",
            "OrderChainPanel",
            "OwnedAnnouncer",
            "OwnedDoorbell",
            "OwnedParcelQueue",
            "OwnedShift",
            "PairedJobs",
            "PairedLamps",
            "Pairing",
            "Porch",
            "ProgressAliasBindingModel",
            "QuietRoom",
            "QuietSplit",
            "ReadingDoorbell",
            "ReadingSource",
            "RecordUnionFieldModel",
            "RecorderBox",
            "RecorderShelf",
            "RefinementViewWalk",
            "Remote",
            "RenamedDirectCaller",
            "RenamedForwardedClient",
            "RenamedLinkedOwner",
            "RenamedRecorderBox",
            "RenamedSplit",
            "ReorderedTicks",
            "ReplyOwner",
            "Room",
            "RoomyLinkedDoorbell",
            "ScopedRequestClient",
            "ScopedRequestOwner",
            "SharedIdentityStateModel",
            "Shift",
            "ShiftedRefinementSource",
            "SimpleDispatch",
            "SimplePanel",
            "SingleJob",
            "SlowHost",
            "SplitAndEcho",
            "Stereo",
            "StuckBell",
            "StuckRally",
            "StutteringRefinementSource",
            "SwitchArmAssertionModel",
            "SymmetricBoundary",
            "TaggedRefinementSource",
            "TallyDesk",
            "TallyWatcher",
            "TickBox",
            "TickerRoom",
            "UnionResultInitialization",
            "UnpromisedFairGroupSearch",
            "WaiterHost",
            "WaitingSource",
            "WireCapacityOne",
            "WireCapacityThree",
            "WireCapacityTwo",
            "WorkDesk"
        ]
    }
}
