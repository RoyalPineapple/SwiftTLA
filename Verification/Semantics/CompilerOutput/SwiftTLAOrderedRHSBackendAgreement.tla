---- MODULE SwiftTLAOrderedRHSBackendAgreement ----
EXTENDS SwiftTLAOrderedRHSConfiguredProof, SwiftTLANativeAssignmentActions, TLAPS,
        OrderedOverflowDirectInitialDisabled, SwiftTLAArithmeticPublicSendBinding
\* CallerInputPage1 CallerInputPage2 CallerInputPage3 CallerInputPage4 CallerInputPage5
\* The native packet records this failure from the real visitor of the actual initial machine.
LOCAL ActualNativeFailure == NativeAssignmentFailure
ActualNativeProjection ==
    RHSOutputFailureEvent(ActualNativeFailure.site, ActualNativeFailure.payload[2],
        ActualNativeFailure.payload[3], ActualNativeFailure.completed)

LOCAL NativeFormalNames == [key \in RHSOutputKeys |-> key]
LOCAL NativeActionOrdinal == ActualNativeFailure.actionOrdinal
LOCAL NativeArithmeticDispatchRule == INSTANCE ActionOutcomeInterface
    WITH UpdateValues <- {}, FailureValues <- {}, NoFailure <- <<>>
LOCAL NativeArithmeticVisitorPlans == [visitor \in DOMAIN NativeActionRows |-> NativeActionRows[visitor][2]]
LOCAL NativeArithmeticDispatch ==
    NativeArithmeticDispatchRule!NativeDispatchOutcome(
        NativeActionRoutes, NativeArithmeticVisitorPlans, NativeActionOrdinal + 1)
ActualNativeAssignmentHandle == NativeArithmeticDispatch.handle
LOCAL DecodedNativeAction == NativeArithmeticDispatch.outcome
LOCAL NormalizedNativeAction == RHSOutputInput!Rule!NativeAssignmentRekey(DecodedNativeAction, NativeFormalNames, "pc")

LOCAL ReturnedProjection == INSTANCE ReturnedRhsProjection

LOCAL NativeFieldTokens == [k \in RHSOutputKeys |-> NativeSelectedStateReadRoutes[RHSOutputStateIDs[k]+1].tokens]
LOCAL NativeLocalTokens == [i \in DOMAIN NativeSelectedCaptureBindings |-> <<NativeSelectedCaptureBindings[i].token>>]

ActualNativeAssignmentCaptureHistory(history) ==
    RHSOutputInput!Rule!NativeAssignmentCaptureHistory(RHSOutputBefore, NormalizedNativeAction, RHSOutputCount,
        RHSOutputInput!Rule!NativeAssignmentProjectedHistory(history, RHSOutputCount))

THEOREM ActualArithmeticCandidateInvokesTheCheckedNativeVisitor ==
    /\ ActualNativeAssignmentHandle = RHSOutputActionLabel
    /\ NativeArithmeticDispatch.formal = "advance"
    /\ DecodedNativeAction = NativeSelectedAction
PROOF
<1>route.
    /\ NativeActionOrdinal + 1 \in DOMAIN NativeActionRoutes
    /\ NativeActionRoutes[NativeActionOrdinal + 1].handle = RHSOutputActionLabel
    /\ NativeActionRoutes[NativeActionOrdinal + 1].formal = "advance"
    /\ NativeActionRoutes[NativeActionOrdinal + 1].visitor = 1
    BY ONLY SMT DEF NativeActionOrdinal, ActualNativeFailure, NativeAssignmentFailure,
        NativeActionRoutes, RHSOutputActionLabel
<1>plan. NativeArithmeticVisitorPlans[1] = NativeSelectedAction
    BY ONLY SMT DEF NativeArithmeticVisitorPlans, NativeActionRows
<1>. QED BY ONLY <1>route, <1>plan, SMT
    DEF ActualNativeAssignmentHandle, NativeArithmeticDispatch, DecodedNativeAction,
        NativeArithmeticDispatchRule!NativeDispatchOutcome

THEOREM ActualNativeActionOperandsAndWritesNameTheAuthoredAssignmentRoles ==
    /\ RHSOutputInput!Rule!NativeAssignmentDispatchMatches(NativeActionRows, NativeActionDispatchLabels,
           NativeActionOrdinal, RHSOutputActionLabel, "advance")
    /\ RHSOutputInput!Rule!NativeAssignmentsNameTheirOperandsAndWrites(RHSOutputRows, DecodedNativeAction,
           NativeFormalNames, "pc", RHSOutputEntry, RHSOutputExit)
PROOF
<1>ordinal. NativeActionOrdinal = 0
    BY ONLY SMT DEF NativeActionOrdinal, ActualNativeFailure, NativeAssignmentFailure
<1>dispatch.
    RHSOutputInput!Rule!NativeAssignmentDispatchMatches(NativeActionRows, NativeActionDispatchLabels,
        NativeActionOrdinal, RHSOutputActionLabel, "advance")
    BY ONLY <1>ordinal, SMT DEF RHSOutputInput!Rule!NativeAssignmentDispatchMatches,
        NativeActionRows, NativeActionDispatchLabels, RHSOutputActionLabel
<1>selected. DecodedNativeAction = NativeSelectedAction
    BY ONLY ActualArithmeticCandidateInvokesTheCheckedNativeVisitor, PTL
<1>keys. RHSOutputInput!MasterFields = RHSOutputKeys
    BY ONLY RHSOutputSourceRowsAreSupportedAndMatchTheActionInventory
<1>names.
    /\ \A key \in RHSOutputInput!MasterFields :
        RHSOutputInput!Rule!NativeCopyKey(RHSOutputInput!MasterFields, NativeFormalNames, "pc", key) = key
    /\ RHSOutputInput!Rule!NativeCopyKey(RHSOutputInput!MasterFields, NativeFormalNames, "pc", "pc") =
        RHSOutputInput!Rule!NativeCopyControlSlot
    BY ONLY SMT DEF RHSOutputInput!Rule!NativeCopyKey, NativeFormalNames, RHSOutputKeys, RHSOutputInput!MasterFields
<1>slots. RHSOutputInput!Rule!NativeCopyKnownRoles(DecodedNativeAction, RHSOutputInput!MasterFields, NativeFormalNames, "pc")
    <2>. DEFINE fields == RHSOutputInput!MasterFields
                keys == RHSOutputInput!Rule!NativeCopyPhysicalKeys(fields, NativeFormalNames, "pc")
    <2>map.
        /\ fields \subseteq STRING /\ DOMAIN NativeFormalNames = fields
        /\ \A key \in fields : NativeFormalNames[key] = key /\ key # "pc"
        /\ keys = fields \cup {"pc"}
        BY ONLY <1>keys, SMT DEF fields, keys, NativeFormalNames, RHSOutputKeys, RHSOutputInput!Rule!NativeCopyPhysicalKeys
    <2>captures. \A index \in DOMAIN NativeSelectedCaptures :
        NativeSelectedCaptures[index][1] = "state" => NativeSelectedCaptures[index][2] \in keys
        BY ONLY <2>map, SMT DEF NativeSelectedCaptures, NativeSelectedCaptureTags, NativeSelectedNodeReads, fields,
            RHSOutputInput!MasterFields
    <2>writes. \A index \in DOMAIN NativeSelectedWrites :
        /\ NativeSelectedWrites[index][1] \in keys
        /\ (NativeSelectedWrites[index][2][1] = "state" => NativeSelectedWrites[index][2][2] \in keys)
        BY ONLY <2>map, SMT DEF NativeSelectedWrites, fields, RHSOutputInput!MasterFields
    <2>. QED BY ONLY <1>selected, <2>map, <2>captures, <2>writes, SMT
        DEF NativeSelectedAction, fields, keys, RHSOutputInput!Rule!NativeCopyKnownRoles
<1>. DEFINE rows == RHSOutputRows
            expected(i) == RHSOutputInput!Rule!AssignmentRhsPlan(rows[i])
            got(i) == RHSOutputInput!Rule!NativeAssignmentRhsPlan(DecodedNativeAction.captures[i])
            typed(i,n) == NativeSelectedMatchedReads[i][n]
            token(i,n) == NativeSelectedNodeReadTokens[i][n]
<1>support. /\ RHSOutputInput!Rule!SupportedAssignmentList(rows)
            /\ DOMAIN rows = 1..RHSOutputCount /\ RHSOutputCount \in Nat
    BY ONLY RHSOutputSourceRowsAreSupportedAndMatchTheActionInventory
        DEF rows, RHSOutputCount, RHSOutputInput!Rule!SupportedAssignmentList
<1>rawDomain. DOMAIN DecodedNativeAction.captures = DOMAIN rows
    BY ONLY <1>selected, <1>support, RHSOutputSourceRowsAreSupportedAndMatchTheActionInventory, SMT
        DEF NativeSelectedAction, NativeSelectedCaptures, NativeSelectedCaptureTags, rows
<1>declarations.
    /\ \A k \in RHSOutputKeys :
           /\ NativeSelectedStateReadRoutes[RHSOutputStateIDs[k]+1].variable = RHSOutputStateIDs[k]
           /\ NativeSelectedStateReadRoutes[RHSOutputStateIDs[k]+1].field = NativeFormalNames[k]
    /\ DOMAIN NativeSelectedCaptureBindings = DOMAIN rows
    /\ \A i \in DOMAIN rows :
           /\ NativeSelectedCaptureBindings[i].binding = RHSOutputLoweredBinders[i]
           /\ NativeSelectedCaptureBindings[i].slot = i
           /\ RHSOutputLoweredTargets[i] = rows[i].target
    BY ONLY IsaM("simp"), SMT DEF RHSOutputKeys, RHSOutputStateIDs, NativeFormalNames, NativeSelectedStateReadRoutes,
        NativeSelectedCaptureBindings, RHSOutputLoweredBinders, RHSOutputLoweredTargets, rows, RHSOutputRows,
        RHSOutputInput!MasterRows, RHSOutputInput!MasterNodeCounts, RHSOutputInput!MasterTargets
<1>distinct. \A i \in DOMAIN rows :
    RHSOutputInput!Rule!NativeReadSyntaxIsUnambiguous(NativeFieldTokens,NativeLocalTokens,i)
    BY ONLY <1>support, <1>keys, RHSOutputSourceRowsAreSupportedAndMatchTheActionInventory, SMT
        DEF RHSOutputInput!Rule!NativeReadSyntaxIsUnambiguous, NativeFieldTokens, NativeLocalTokens,
            RHSOutputKeys, RHSOutputStateIDs, NativeSelectedStateReadRoutes, NativeSelectedCaptureBindings, rows
<1>columnsDomain. /\ DOMAIN rows = DOMAIN NativeSelectedCaptureTags
                  /\ DOMAIN rows = DOMAIN RHSOutputNodeCounts
                  /\ DOMAIN rows = DOMAIN RHSOutputInput!MasterNodeCounts
    BY ONLY IsaM("simp"), SMT DEF rows, RHSOutputRows, RHSOutputInput!MasterRows,
        NativeSelectedCaptureTags, RHSOutputNodeCounts, RHSOutputInput!MasterNodeCounts
<1>nativePlan. \A i \in DOMAIN NativeSelectedCaptureTags : got(i) = NativeSelectedPlans[i]
    BY ONLY <1>selected, IsaM("simp"), SMT DEF got, NativeSelectedAction, NativeSelectedCaptures,
        NativeSelectedPlans, NativeSelectedCaptureTags, NativeSelectedNodeCounts, NativeSelectedNodeKinds,
        NativeSelectedNodeLiterals, NativeSelectedNodeLeft, NativeSelectedNodeRight, NativeSelectedNodeReads,
        RHSOutputInput!Rule!NativeAssignmentRhsPlan
<1>nonReadColumns. /\ NativeSelectedNodeCounts = RHSOutputNodeCounts
                   /\ NativeSelectedNodeKinds = RHSOutputNodeKinds
                   /\ NativeSelectedNodeLiterals = RHSOutputNodeLiterals
                   /\ NativeSelectedNodeLeft = RHSOutputNodeLeft /\ NativeSelectedNodeRight = RHSOutputNodeRight
    BY ONLY IsaM("simp") DEF NativeSelectedNodeCounts, RHSOutputNodeCounts, NativeSelectedNodeKinds, RHSOutputNodeKinds,
        NativeSelectedNodeLiterals, RHSOutputNodeLiterals, NativeSelectedNodeLeft, RHSOutputNodeLeft,
        NativeSelectedNodeRight, RHSOutputNodeRight
<1>shapes. \A i \in DOMAIN rows :
    /\ RHSOutputInput!Rule!NativeAssignmentColumnRecord(got(i))
    /\ RHSOutputInput!Rule!PhysicalAssignmentOperandsMatch(rows[i],got(i))
    <2>. TAKE i \in DOMAIN rows
    <2>cell. /\ got(i).count = RHSOutputPlans[i].count /\ got(i).kinds = RHSOutputPlans[i].kinds
             /\ got(i).literals = RHSOutputPlans[i].literals /\ got(i).left = RHSOutputPlans[i].left
             /\ got(i).right = RHSOutputPlans[i].right
        BY ONLY <1>columnsDomain, <1>nonReadColumns, <1>nativePlan, (i \in DOMAIN rows), SMT
            DEF RHSOutputPlans, NativeSelectedPlans
    <2>record. RHSOutputInput!Rule!NativeAssignmentColumnRecord(got(i))
        BY ONLY <1>columnsDomain, <1>nativePlan, (i \in DOMAIN rows), SMT
            DEF RHSOutputInput!Rule!NativeAssignmentColumnRecord, NativeSelectedPlans
    <2>rendered. RHSOutputInput!Rule!PhysicalAssignmentOperandsMatch(rows[i],RHSOutputPlans[i])
        BY ONLY ActualRenderedRightHandSidesNameTheAuthoredWriters, (i \in DOMAIN rows), SMT
            DEF RHSOutputInput!Rule!PhysicalAssignmentReadsNameWriters, rows
    <2>. QED BY ONLY <2>cell, <2>record, <2>rendered, SMT DEF RHSOutputInput!Rule!PhysicalAssignmentOperandsMatch
<1>. DEFINE authoredKey(i,n) == RHSOutputInput!MasterNodeReadKeys[i][n]
<1>sourceKey. \A i \in DOMAIN rows : \A n \in 1..got(i).count : got(i).kinds[n]="read" =>
                  expected(i).reads[n] = authoredKey(i,n)
    <2>. TAKE i \in DOMAIN rows
    <2>. TAKE n \in 1..got(i).count
    <2>. SUFFICES ASSUME got(i).kinds[n]="read" PROVE expected(i).reads[n]=authoredKey(i,n)
        OBVIOUS
    <2>read. n \in 1..expected(i).count /\ expected(i).kinds[n]="read"
        BY ONLY <1>shapes, (i \in DOMAIN rows), (n \in 1..got(i).count), (got(i).kinds[n]="read"), SMT
            DEF expected, RHSOutputInput!Rule!PhysicalAssignmentOperandsMatch
    <2>widths. NativeSelectedNodeCounts = RHSOutputInput!MasterNodeCounts
        BY ONLY IsaM("simp") DEF NativeSelectedNodeCounts, RHSOutputInput!MasterNodeCounts
    <2>indices. /\ i \in DOMAIN RHSOutputInput!MasterNodeCounts /\ n \in 1..RHSOutputInput!MasterNodeCounts[i]
        BY ONLY <1>nativePlan, <1>columnsDomain, <2>widths, (i \in DOMAIN rows), (n \in 1..got(i).count), SMT
            DEF NativeSelectedPlans
    <2>nodes. rows[i].emitted.nodes = RHSOutputInput!MasterNodes(i)
        BY ONLY <2>indices, IsaM("simp"), SMT DEF rows, RHSOutputRows, RHSOutputInput!MasterRows
    <2>kind. rows[i].emitted.nodes[n].kind = RHSOutputInput!MasterNodeKinds[i][n]
        BY ONLY <2>indices, <2>nodes, IsaM("simp"), SMT DEF RHSOutputInput!MasterNodes
    <2>cell. rows[i].emitted.nodes[n].payload =
                  (IF RHSOutputInput!MasterNodeKinds[i][n]="read" THEN authoredKey(i,n)
                   ELSE RHSOutputInput!MasterNodeLiterals[i][n])
        BY ONLY <2>indices, <2>nodes, IsaM("simp"), SMT DEF RHSOutputInput!MasterNodes, authoredKey
    <2>. QED BY ONLY <2>kind, <2>cell, <2>read, SMT DEF expected, RHSOutputInput!Rule!AssignmentRhsPlan,
            RHSOutputInput!Rule!ExtractedNodePlan
<1>typedReferences. \A i \in DOMAIN NativeSelectedCaptureTags : \A n \in 1..NativeSelectedNodeCounts[i] :
    NativeSelectedNodeKinds[i][n]="read" =>
    LET key == authoredKey(i,n)
        operand == typed(i,n)
        j == operand[3]
    IN /\ key \in RHSOutputKeys /\ j \in 0..(i-1)
       /\ IF j=0
          THEN /\ operand = <<"state",RHSOutputStateIDs[key],0>>
               /\ NativeSelectedNodeReads[i][n] = <<"state",NativeFormalNames[key]>>
          ELSE /\ operand = <<"binding",NativeSelectedCaptureBindings[j].binding,j>>
               /\ NativeSelectedNodeReads[i][n] = <<"capture",j>>
    BY ONLY IsaM("simp"), SMT DEF authoredKey, typed, RHSOutputInput!MasterNodeReadKeys, NativeSelectedMatchedReads,
        NativeSelectedCaptureTags, NativeSelectedNodeCounts, NativeSelectedNodeKinds, NativeSelectedNodeReads,
        RHSOutputStateIDs, RHSOutputKeys,
        NativeFormalNames, NativeSelectedStateReadRoutes, NativeSelectedCaptureBindings
<1>references. \A i \in DOMAIN rows : \A n \in 1..got(i).count : got(i).kinds[n]="read" =>
    LET key == expected(i).reads[n]
        operand == typed(i,n)
        j == operand[3]
    IN /\ key \in RHSOutputKeys
       /\ j \in 0..(i-1)
       /\ IF j=0
          THEN /\ operand = <<"state",RHSOutputStateIDs[key],0>>
               /\ got(i).reads[n] = <<"state",NativeFormalNames[key]>>
          ELSE /\ operand = <<"binding",NativeSelectedCaptureBindings[j].binding,j>>
               /\ got(i).reads[n] = <<"capture",j>>
    <2>. TAKE i \in DOMAIN rows
    <2>column. /\ got(i).count=NativeSelectedNodeCounts[i] /\ got(i).kinds=NativeSelectedNodeKinds[i]
               /\ got(i).reads=NativeSelectedNodeReads[i]
        BY ONLY <1>columnsDomain, <1>nativePlan, (i \in DOMAIN rows), SMT DEF NativeSelectedPlans
    <2>. QED BY ONLY <2>column, <1>typedReferences, <1>columnsDomain, <1>sourceKey, (i \in DOMAIN rows), SMT
<1>. DEFINE scheduled == RHSOutputInput!MasterScheduledDefinitions
            incoming == RHSOutputInput!MasterScheduledIncomingNames
            nameAt(i) == scheduled[i].name
            bindingAt(i) == RHSOutputVerifiedDefinitions[i].binder
            replayRows == [i \in DOMAIN rows |->
                [target |-> rows[i].target, view |-> rows[i].view,
                 emitted |-> rows[i].emitted, inverse |-> rows[i].inverse,
                 fallback |-> rows[i].fallback, binding |-> nameAt(i)]]
            originAt(i,n) == rows[i].emitted.origins[n]
            substitutedName(i,n) == scheduled[i].value[originAt(i,n)].payload
            verified(i,n) == RHSOutputTypedReads[i][n]
<1>replayRows. /\ RHSOutputInput!Rule!SupportedAssignmentList(replayRows)
               /\ DOMAIN replayRows=DOMAIN rows /\ Len(replayRows)=Len(rows)
               /\ \A i \in DOMAIN rows : replayRows[i].target=rows[i].target /\ replayRows[i].binding=nameAt(i)
    <2>fields. /\ DOMAIN replayRows=DOMAIN rows
                /\ \A i \in DOMAIN rows :
                       /\ replayRows[i].target=rows[i].target /\ replayRows[i].binding=nameAt(i)
                       /\ replayRows[i].view=rows[i].view /\ replayRows[i].emitted=rows[i].emitted
                       /\ replayRows[i].inverse=rows[i].inverse /\ replayRows[i].fallback=rows[i].fallback
        BY ONLY SMT DEF replayRows
    <2>length. Len(replayRows)=Len(rows)
        <3>. DEFINE values == {replayRows[i] : i \in DOMAIN replayRows}
        <3>domain. DOMAIN replayRows=1..Len(rows) /\ Len(rows) \in Nat
            BY ONLY <1>support,<2>fields,SMT DEF RHSOutputInput!Rule!SupportedAssignmentList
        <3>function. replayRows \in [1..Len(rows) -> values]
            BY ONLY <3>domain,SMT DEF values,replayRows
        <3>sequence. replayRows \in Seq(values)
            BY ONLY <3>domain,<3>function,RHSOutputInput!Rule!SeqDef,SMT
        <3>. QED BY ONLY <3>domain,<3>sequence,RHSOutputInput!Rule!LenProperties,SMT
    <2>. QED BY ONLY <1>support,<2>fields,<2>length,SMT
        DEF RHSOutputInput!Rule!SupportedAssignmentList,RHSOutputInput!Rule!AssignmentRhsCertificate
<1>declarationNames. /\ DOMAIN scheduled = DOMAIN rows
                      /\ \A i \in DOMAIN rows : nameAt(i) \notin RHSOutputInput!MasterFields
                      /\ \A i,j \in DOMAIN rows : nameAt(i)=nameAt(j) => i=j
    <2>domain. DOMAIN scheduled=DOMAIN RHSOutputInput!MasterNodeCounts
        BY ONLY IsaM("simp"),SMT DEF scheduled,RHSOutputInput!MasterScheduledDefinitions,RHSOutputInput!MasterNodeCounts
    <2>private. \A i \in DOMAIN scheduled : nameAt(i) \notin RHSOutputInput!MasterFields
        <3>. TAKE i \in DOMAIN scheduled
        <3>. QED BY ONLY (i \in DOMAIN scheduled),IsaM("simp"),SMT
            DEF nameAt,scheduled,RHSOutputInput!MasterScheduledDefinitions,RHSOutputInput!MasterFields
    <2>unique. \A i,j \in DOMAIN scheduled : nameAt(i)=nameAt(j) => i=j
        <3>. TAKE i,j \in DOMAIN scheduled
        <3>. QED BY ONLY (i \in DOMAIN scheduled),(j \in DOMAIN scheduled),IsaM("simp"),SMT
            DEF nameAt,scheduled,RHSOutputInput!MasterScheduledDefinitions
    <2>. QED BY ONLY <1>columnsDomain,<2>domain,<2>private,<2>unique,SMT
<1>incoming. RHSOutputInput!Rule!RecordedNameMapsFollowRows(replayRows,incoming)
    <2>functions. \A keys : \A f,g \in [keys -> STRING] :
        (\A key \in keys : f[key]=g[key]) => f=g
        BY ONLY IsaM("auto"),SMT
    <2>entry. incoming[1] = [key \in {} |-> key]
        BY ONLY IsaM("simp"),SMT DEF incoming,RHSOutputInput!MasterScheduledIncomingNames
    <2>domain. 1..Len(replayRows)=DOMAIN RHSOutputInput!MasterTargets
        BY ONLY <1>replayRows,<1>support,IsaM("simp"),SMT
            DEF rows,RHSOutputRows,RHSOutputInput!MasterRows,RHSOutputInput!MasterNodeCounts,
                RHSOutputInput!MasterTargets,RHSOutputInput!Rule!SupportedAssignmentList
    <2>targets. \A i \in DOMAIN replayRows :
        /\ replayRows[i].target=RHSOutputInput!MasterTargets[i]
        /\ replayRows[i].binding=nameAt(i)
        BY ONLY <1>replayRows,SMT DEF rows,RHSOutputRows,RHSOutputInput!MasterRows
    <2>updates. \A i \in DOMAIN RHSOutputInput!MasterTargets :
        incoming[i+1]=RHSOutputInput!Rule!PutRootName(incoming[i],RHSOutputInput!MasterTargets[i],nameAt(i))
        <3>. TAKE i \in DOMAIN RHSOutputInput!MasterTargets
        <3>. DEFINE post == RHSOutputInput!Rule!PutRootName(incoming[i],RHSOutputInput!MasterTargets[i],nameAt(i))
        <3>actualDomain. DOMAIN incoming[i+1]=DOMAIN incoming[i] \cup {RHSOutputInput!MasterTargets[i]}
            BY ONLY (i \in DOMAIN RHSOutputInput!MasterTargets),IsaM("simp"),SMT
                DEF incoming,RHSOutputInput!MasterTargets,RHSOutputInput!MasterScheduledIncomingNames
        <3>modeledDomain. DOMAIN post=DOMAIN incoming[i] \cup {RHSOutputInput!MasterTargets[i]}
            BY ONLY IsaM("simp"),SMT DEF post,RHSOutputInput!Rule!PutRootName
        <3>keys. DOMAIN incoming[i+1]=DOMAIN post
            BY ONLY <3>actualDomain,<3>modeledDomain,SMT
        <3>values. \A key \in DOMAIN incoming[i+1] : incoming[i+1][key]=post[key]
            BY ONLY <3>keys,(i \in DOMAIN RHSOutputInput!MasterTargets),IsaM("simp"),SMT
                DEF post,incoming,nameAt,scheduled,RHSOutputInput!MasterTargets,
                    RHSOutputInput!MasterScheduledDefinitions,RHSOutputInput!MasterScheduledIncomingNames,
                    RHSOutputInput!Rule!PutRootName
        <3>actual. /\ incoming[i] \in [DOMAIN incoming[i] -> STRING]
                    /\ incoming[i+1] \in [DOMAIN incoming[i+1] -> STRING]
            BY ONLY (i \in DOMAIN RHSOutputInput!MasterTargets),IsaM("simp"),SMT
                DEF incoming,RHSOutputInput!MasterTargets,RHSOutputInput!MasterScheduledIncomingNames
        <3>name. nameAt(i) \in STRING
            BY ONLY (i \in DOMAIN RHSOutputInput!MasterTargets),IsaM("simp"),SMT
                DEF nameAt,scheduled,RHSOutputInput!MasterTargets,RHSOutputInput!MasterScheduledDefinitions
        <3>modeled. post \in [DOMAIN post -> STRING]
            BY ONLY <3>actual,<3>name,SMT DEF post,RHSOutputInput!Rule!PutRootName
        <3>sameDomain. post \in [DOMAIN incoming[i+1] -> STRING]
            BY ONLY <3>keys,<3>modeled,SMT
        <3>. QED BY ONLY <2>functions,<3>actual,<3>sameDomain,<3>values,IsaM("blast"),SMT
    <2>adjacent. \A i \in 1..Len(replayRows) :
        incoming[i+1] = RHSOutputInput!Rule!PutRootName(incoming[i],replayRows[i].target,replayRows[i].binding)
        BY ONLY <1>replayRows,<1>support,<2>domain,<2>targets,<2>updates,SMT
            DEF RHSOutputInput!Rule!SupportedAssignmentList
    <2>. QED BY ONLY <2>entry,<2>adjacent DEF RHSOutputInput!Rule!RecordedNameMapsFollowRows
<1>verifiedDefinitions. DOMAIN RHSOutputVerifiedDefinitions=DOMAIN rows
    /\ \A i \in DOMAIN rows : bindingAt(i)=RHSOutputLoweredBinders[i]
    BY ONLY <1>columnsDomain,IsaM("simp"),SMT
        DEF bindingAt,RHSOutputVerifiedDefinitions,RHSOutputLoweredBinders,RHSOutputNodeCounts
<1>verifiedReadOperations. \A i \in DOMAIN RHSOutputNodeCounts :
    \A n \in 1..RHSOutputNodeCounts[i] : RHSOutputNodeKinds[i][n]="read" =>
        LET nodes == RHSOutputVerifiedNodes[i]
        IN /\ nodes.original[n].operation=nodes.value[n].operation
           /\ nodes.value[n].operation = <<RHSOutputTypedReads[i][n][1],RHSOutputTypedReads[i][n][2]>>
    BY ONLY IsaM("simp"),SMT DEF RHSOutputNodeCounts,RHSOutputNodeKinds,RHSOutputVerifiedNodes,
        RHSOutputVerifiedDefinitions,RHSOutputTypedReads
<1>returnedTreeRoots. \A i \in DOMAIN RHSOutputNodeCounts :
    LET nodes == RHSOutputVerifiedNodes[i]
        d == RHSOutputVerifiedDefinitions[i]
        width == RHSOutputNodeCounts[i]
    IN /\ DOMAIN nodes.original=1..width /\ DOMAIN nodes.value=1..width
       /\ nodes.original[width]=d.original /\ nodes.value[width]=d.value
    BY ONLY IsaM("simp"),SMT DEF RHSOutputNodeCounts,RHSOutputVerifiedNodes,RHSOutputVerifiedDefinitions
<1>returnedTreeTypes. \A i \in DOMAIN RHSOutputNodeCounts :
    \A n \in 1..RHSOutputNodeCounts[i] : RHSOutputVerifiedNodes[i].value[n].resultType="int"
    BY ONLY IsaM("simp"),SMT DEF RHSOutputNodeCounts,RHSOutputVerifiedNodes,RHSOutputVerifiedDefinitions
<1>returnedAddNodes. \A i \in DOMAIN RHSOutputNodeCounts :
    \A n \in 1..RHSOutputNodeCounts[i] : RHSOutputNodeKinds[i][n]="add" =>
        LET nodes == RHSOutputVerifiedNodes[i]
            l == RHSOutputNodeLeft[i][n]
            r == RHSOutputNodeRight[i][n]
        IN /\ nodes.original[n].operation="add" /\ nodes.value[n].operation="add"
           /\ nodes.original[n].children = <<nodes.original[l],nodes.original[r]>>
           /\ nodes.value[n].children = <<nodes.value[l],nodes.value[r]>>
    <2>. TAKE i \in DOMAIN RHSOutputNodeCounts
    <2>. TAKE n \in 1..RHSOutputNodeCounts[i]
    <2>. DEFINE nodes == RHSOutputVerifiedNodes[i]
                left == RHSOutputNodeLeft[i][n]
                right == RHSOutputNodeRight[i][n]
    <2>. SUFFICES ASSUME RHSOutputNodeKinds[i][n]="add" PROVE
        /\ nodes.original[n].operation="add" /\ nodes.value[n].operation="add"
        /\ nodes.original[n].children = <<nodes.original[left],nodes.original[right]>>
        /\ nodes.value[n].children = <<nodes.value[left],nodes.value[right]>>
        OBVIOUS
    <2>rawEdges. /\ nodes.original[n].children[1]=nodes.original[left]
                  /\ nodes.original[n].children[2]=nodes.original[right]
        BY ONLY (i \in DOMAIN RHSOutputNodeCounts),(n \in 1..RHSOutputNodeCounts[i]),
            (RHSOutputNodeKinds[i][n]="add"),IsaM("simp"),SMT
            DEF nodes,left,right,RHSOutputNodeCounts,RHSOutputNodeKinds,RHSOutputNodeLeft,RHSOutputNodeRight,RHSOutputVerifiedNodes
    <2>resolvedEdges. /\ nodes.value[n].children[1]=nodes.value[left]
                       /\ nodes.value[n].children[2]=nodes.value[right]
        BY ONLY (i \in DOMAIN RHSOutputNodeCounts),(n \in 1..RHSOutputNodeCounts[i]),
            (RHSOutputNodeKinds[i][n]="add"),IsaM("simp"),SMT
            DEF nodes,left,right,RHSOutputNodeCounts,RHSOutputNodeKinds,RHSOutputNodeLeft,RHSOutputNodeRight,RHSOutputVerifiedNodes
    <2>rawArity. /\ nodes.original[n].operation="add"
                  /\ \E a,b : nodes.original[n].children= <<a,b>>
        BY ONLY (i \in DOMAIN RHSOutputNodeCounts),(n \in 1..RHSOutputNodeCounts[i]),
            (RHSOutputNodeKinds[i][n]="add"),IsaM("simp"),SMT
            DEF nodes,RHSOutputNodeCounts,RHSOutputNodeKinds,RHSOutputVerifiedNodes,RHSOutputVerifiedDefinitions
    <2>resolvedArity. /\ nodes.value[n].operation="add"
                       /\ \E a,b : nodes.value[n].children= <<a,b>>
        BY ONLY (i \in DOMAIN RHSOutputNodeCounts),(n \in 1..RHSOutputNodeCounts[i]),
            (RHSOutputNodeKinds[i][n]="add"),IsaM("simp"),SMT
            DEF nodes,RHSOutputNodeCounts,RHSOutputNodeKinds,RHSOutputVerifiedNodes,RHSOutputVerifiedDefinitions
    <2>raw. nodes.original[n].children = <<nodes.original[left],nodes.original[right]>>
        <3>shape. PICK a,b : nodes.original[n].children= <<a,b>>
            BY ONLY <2>rawArity
        <3>. QED BY ONLY <3>shape,<2>rawEdges,SMT
    <2>resolved. nodes.value[n].children = <<nodes.value[left],nodes.value[right]>>
        <3>shape. PICK a,b : nodes.value[n].children= <<a,b>>
            BY ONLY <2>resolvedArity
        <3>. QED BY ONLY <3>shape,<2>resolvedEdges,SMT
    <2>. QED BY ONLY <2>rawArity,<2>resolvedArity,<2>raw,<2>resolved
<1>returnedScalarNodes. \A i \in DOMAIN RHSOutputNodeCounts :
    \A n \in 1..RHSOutputNodeCounts[i] : RHSOutputNodeKinds[i][n]#"add" =>
        /\ RHSOutputVerifiedNodes[i].original[n].children = <<>>
        /\ RHSOutputVerifiedNodes[i].value[n].children = <<>>
    BY ONLY IsaM("simp"),SMT DEF RHSOutputNodeCounts,RHSOutputNodeKinds,
        RHSOutputVerifiedNodes,RHSOutputVerifiedDefinitions
<1>returnedLiteralNodes. \A i \in DOMAIN RHSOutputNodeCounts :
    \A n \in 1..RHSOutputNodeCounts[i] : RHSOutputNodeKinds[i][n] \notin {"add","read"} =>
        LET literal == <<"literal",RHSOutputNodeLiterals[i][n]>>
        IN /\ RHSOutputVerifiedNodes[i].original[n].operation=literal
           /\ RHSOutputVerifiedNodes[i].value[n].operation=literal
    BY ONLY IsaM("simp"),SMT DEF RHSOutputNodeCounts,RHSOutputNodeKinds,RHSOutputNodeLiterals,
        RHSOutputVerifiedNodes,RHSOutputVerifiedDefinitions
<1>expectedTreeColumns. \A i \in DOMAIN rows :
    /\ expected(i).count=RHSOutputNodeCounts[i]
    /\ \A n \in 1..expected(i).count :
          /\ expected(i).kinds[n]=RHSOutputNodeKinds[i][n]
          /\ (expected(i).kinds[n]="literal" => expected(i).literals[n]=RHSOutputNodeLiterals[i][n])
          /\ (expected(i).kinds[n]="add" => /\ expected(i).left[n]=RHSOutputNodeLeft[i][n]
                                             /\ expected(i).right[n]=RHSOutputNodeRight[i][n])
    <2>. TAKE i \in DOMAIN rows
    <2>matched. RHSOutputInput!Rule!PhysicalAssignmentOperandsMatch(rows[i],got(i))
        BY ONLY <1>shapes,(i \in DOMAIN rows),SMT
    <2>columns. /\ got(i).count=RHSOutputNodeCounts[i] /\ got(i).kinds=RHSOutputNodeKinds[i]
                  /\ got(i).literals=RHSOutputNodeLiterals[i]
                  /\ got(i).left=RHSOutputNodeLeft[i] /\ got(i).right=RHSOutputNodeRight[i]
        BY ONLY <1>columnsDomain,<1>nonReadColumns,<1>nativePlan,(i \in DOMAIN rows),SMT DEF NativeSelectedPlans
    <2>. QED BY ONLY <2>matched,<2>columns,SMT DEF expected,RHSOutputInput!Rule!PhysicalAssignmentOperandsMatch
<1>returnedKinds. \A i \in DOMAIN RHSOutputNodeCounts :
    \A n \in 1..RHSOutputNodeCounts[i] : RHSOutputNodeKinds[i][n] \in {"literal","read","add"}
    BY ONLY IsaM("simp"),SMT DEF RHSOutputNodeCounts,RHSOutputNodeKinds
<1>verifiedTrees. \A i \in DOMAIN rows :
    LET q == RHSOutputVerifiedNodes[i]
        d == RHSOutputVerifiedDefinitions[i]
        plan == expected(i)
    IN /\ DOMAIN q.original=1..plan.count /\ DOMAIN q.value=1..plan.count
       /\ q.original[plan.count]=d.original /\ q.value[plan.count]=d.value
       /\ \A n \in 1..plan.count :
            LET raw == q.original[n]
                checked == q.value[n]
                l == plan.left[n]
                r == plan.right[n]
            IN /\ checked.resultType="int"
               /\ raw.operation=checked.operation
               /\ IF plan.kinds[n]="add"
                  THEN /\ raw.operation="add"
                       /\ raw.children= <<q.original[l],q.original[r]>>
                       /\ checked.children= <<q.value[l],q.value[r]>>
                  ELSE /\ raw.children= <<>> /\ checked.children= <<>>
                       /\ IF plan.kinds[n]="read"
                          THEN checked.operation= <<verified(i,n)[1],verified(i,n)[2]>>
                          ELSE checked.operation= <<"literal",plan.literals[n]>>
    <2>. TAKE i \in DOMAIN rows
    <2>. DEFINE plan == expected(i)
                q == RHSOutputVerifiedNodes[i]
                d == RHSOutputVerifiedDefinitions[i]
    <2>columns. /\ i \in DOMAIN RHSOutputNodeCounts /\ plan.count=RHSOutputNodeCounts[i]
        BY ONLY (i \in DOMAIN rows),<1>columnsDomain,<1>expectedTreeColumns,SMT DEF plan
    <2>roots. /\ DOMAIN q.original=1..plan.count /\ DOMAIN q.value=1..plan.count
               /\ q.original[plan.count]=d.original /\ q.value[plan.count]=d.value
        BY ONLY <2>columns,<1>returnedTreeRoots,SMT DEF q,d
    <2>cells. \A n \in 1..plan.count :
            LET raw == q.original[n]
                checked == q.value[n]
                l == plan.left[n]
                r == plan.right[n]
            IN /\ checked.resultType="int"
               /\ raw.operation=checked.operation
               /\ IF plan.kinds[n]="add"
                  THEN /\ raw.operation="add"
                       /\ raw.children= <<q.original[l],q.original[r]>>
                       /\ checked.children= <<q.value[l],q.value[r]>>
                  ELSE /\ raw.children= <<>> /\ checked.children= <<>>
                       /\ IF plan.kinds[n]="read"
                          THEN checked.operation= <<verified(i,n)[1],verified(i,n)[2]>>
                          ELSE checked.operation= <<"literal",plan.literals[n]>>
        <3>. TAKE n \in 1..plan.count
        <3>. DEFINE raw == q.original[n]
                     checked == q.value[n]
                     l == plan.left[n]
                     r == plan.right[n]
        <3>site. /\ n \in 1..RHSOutputNodeCounts[i]
                   /\ plan.kinds[n]=RHSOutputNodeKinds[i][n]
                   /\ (plan.kinds[n]="literal" => plan.literals[n]=RHSOutputNodeLiterals[i][n])
                   /\ (plan.kinds[n]="add" => l=RHSOutputNodeLeft[i][n] /\ r=RHSOutputNodeRight[i][n])
            BY ONLY (i \in DOMAIN rows),(n \in 1..plan.count),<2>columns,<1>expectedTreeColumns,SMT DEF plan,l,r
        <3>kind. plan.kinds[n] \in {"literal","read","add"}
            BY ONLY <3>site,<2>columns,<1>returnedKinds,SMT
        <3>type. checked.resultType="int"
            BY ONLY <3>site,<2>columns,<1>returnedTreeTypes,SMT DEF checked,q
        <3>add. CASE plan.kinds[n]="add"
            BY ONLY <3>type,<3>add,<3>site,<2>columns,<1>returnedAddNodes,SMT DEF raw,checked,l,r,q
        <3>read. CASE plan.kinds[n]="read"
            BY ONLY <3>type,<3>read,<3>site,<2>columns,<1>returnedScalarNodes,<1>verifiedReadOperations,SMT
                DEF raw,checked,l,r,verified,q
        <3>literal. CASE plan.kinds[n]="literal"
            BY ONLY <3>type,<3>literal,<3>site,<2>columns,<1>returnedScalarNodes,<1>returnedLiteralNodes,SMT
                DEF raw,checked,l,r,q
        <3>. QED BY ONLY <3>kind,<3>add,<3>read,<3>literal,IsaM("blast"),SMT
    <2>. QED BY ONLY <2>roots,<2>cells DEF plan,q,d
<1>verifiedRoots. \A i \in DOMAIN rows :
    ReturnedProjection!RootedRhsProjection(expected(i),RHSOutputVerifiedNodes[i],RHSOutputVerifiedDefinitions[i])
    <2>. TAKE i \in DOMAIN rows
    <2>. DEFINE plan == expected(i)
                nodes == RHSOutputVerifiedNodes[i]
                d == RHSOutputVerifiedDefinitions[i]
    <2>columns. /\ i \in DOMAIN RHSOutputNodeCounts
                /\ plan.count=RHSOutputNodeCounts[i]
                /\ \A p \in 1..plan.count :
                       /\ plan.kinds[p]=RHSOutputNodeKinds[i][p]
                       /\ (plan.kinds[p]="add" => /\ plan.left[p]=RHSOutputNodeLeft[i][p]
                                                    /\ plan.right[p]=RHSOutputNodeRight[i][p])
        BY ONLY (i \in DOMAIN rows),<1>columnsDomain,<1>expectedTreeColumns,SMT DEF plan
    <2>physicalDomain. i \in DOMAIN RHSOutputNodeCounts
        BY ONLY <2>columns,PTL
    <2>positive. RHSOutputNodeCounts[i] \in Nat \ {0}
        BY ONLY <2>physicalDomain,IsaM("simp"),SMT DEF RHSOutputNodeCounts
    <2>physicalParents. \A n \in 1..(RHSOutputNodeCounts[i]-1) :
        \E p \in (n+1)..RHSOutputNodeCounts[i], side \in 1..2 :
            RHSOutputNodeKinds[i][p]="add" /\ n=IF side=1 THEN RHSOutputNodeLeft[i][p] ELSE RHSOutputNodeRight[i][p]
        <3>. TAKE n \in 1..(RHSOutputNodeCounts[i]-1)
        <3>. QED BY ONLY <2>physicalDomain,(n \in 1..(RHSOutputNodeCounts[i]-1)),IsaM("auto"),SMT
            DEF RHSOutputNodeCounts,RHSOutputNodeKinds,RHSOutputNodeLeft,RHSOutputNodeRight
    <2>topology. /\ plan.count \in Nat \ {0}
                  /\ \A n \in 1..(plan.count-1) : \E p \in (n+1)..plan.count, side \in 1..2 :
                         plan.kinds[p]="add" /\ n=IF side=1 THEN plan.left[p] ELSE plan.right[p]
        <3>parents. \A n \in 1..(plan.count-1) : \E p \in (n+1)..plan.count, side \in 1..2 :
                         plan.kinds[p]="add" /\ n=IF side=1 THEN plan.left[p] ELSE plan.right[p]
            <4>. TAKE n \in 1..(plan.count-1)
            <4>inPhysical. n \in 1..(RHSOutputNodeCounts[i]-1)
                BY ONLY <2>columns,(n \in 1..(plan.count-1)),SMT
            <4>parent. PICK p \in (n+1)..RHSOutputNodeCounts[i], side \in 1..2 :
                RHSOutputNodeKinds[i][p]="add" /\ n=IF side=1 THEN RHSOutputNodeLeft[i][p] ELSE RHSOutputNodeRight[i][p]
                BY ONLY <2>physicalParents,<4>inPhysical,SMT
            <4>domain. p \in (n+1)..plan.count /\ p \in 1..plan.count
                BY ONLY (n \in 1..(plan.count-1)),(p \in (n+1)..RHSOutputNodeCounts[i]),<2>columns,SMT
            <4>. USE <4>domain
            <4>. WITNESS p \in (n+1)..plan.count, side \in 1..2
            <4>. QED BY ONLY <4>domain,<4>parent,<2>columns,(side \in 1..2),SMT
        <3>. QED BY ONLY <2>columns,<2>positive,<3>parents,SMT
    <2>trees. /\ nodes.original[plan.count]=d.original /\ nodes.value[plan.count]=d.value
               /\ \A p \in 1..plan.count : plan.kinds[p]="add" =>
                    /\ nodes.original[p].children = <<nodes.original[plan.left[p]],nodes.original[plan.right[p]]>>
                    /\ nodes.value[p].children = <<nodes.value[plan.left[p]],nodes.value[plan.right[p]]>>
        BY ONLY (i \in DOMAIN rows),<1>verifiedTrees,SMT DEF plan,nodes,d
    <2>. QED BY ONLY <2>topology,<2>trees,SMT
        DEF ReturnedProjection!RootedRhsProjection,ReturnedProjection!PairedRhsChild,plan,nodes,d
<1>verifiedPaths. \A i \in DOMAIN rows : \A n \in 1..expected(i).count :
    \E depth,path : ReturnedProjection!PairedRhsPath(expected(i),RHSOutputVerifiedNodes[i],
                         RHSOutputVerifiedDefinitions[i],n,depth,path)
    <2>. TAKE i \in DOMAIN rows
    <2>rooted. ReturnedProjection!RootedRhsProjection(expected(i),RHSOutputVerifiedNodes[i],RHSOutputVerifiedDefinitions[i])
        BY ONLY <1>verifiedRoots,(i \in DOMAIN rows),SMT
    <2>. QED BY ONLY <2>rooted,ReturnedProjection!EveryPhysicalSlotFollowsBothReturnedRoots,SMT
<1>. DEFINE sourceOrigin(i,n) == RHSOutputInput!MasterRetainedOrigins[i][n]
            sourceCell(i,n) == scheduled[i].value[sourceOrigin(i,n)]
<1>rawReadOccurrences. \A i \in DOMAIN RHSOutputInput!MasterNodeCounts :
    \A n \in 1..RHSOutputInput!MasterNodeCounts[i] : RHSOutputInput!MasterNodeKinds[i][n]="read" =>
      /\ sourceCell(i,n).origin=sourceOrigin(i,n)
      /\ sourceCell(i,n).kind="read"
      /\ sourceCell(i,n).payload=RHSOutputInput!Rule!StateExprReplaceReadName(incoming[i],authoredKey(i,n))
    BY ONLY IsaM("simp"),SMT DEF sourceOrigin,sourceCell,scheduled,incoming,authoredKey,
        RHSOutputInput!MasterNodeCounts,RHSOutputInput!MasterNodeKinds,RHSOutputInput!MasterNodeReadKeys,
        RHSOutputInput!MasterRetainedOrigins,RHSOutputInput!MasterScheduledDefinitions,
        RHSOutputInput!MasterScheduledIncomingNames,RHSOutputInput!Rule!StateExprReplaceReadName
<1>authoredReadOccurrences. \A i \in DOMAIN rows : \A n \in 1..expected(i).count : expected(i).kinds[n]="read" =>
    /\ i \in DOMAIN RHSOutputInput!MasterNodeCounts
    /\ n \in 1..RHSOutputInput!MasterNodeCounts[i]
    /\ RHSOutputInput!MasterNodeKinds[i][n]="read"
    /\ sourceOrigin(i,n)=originAt(i,n)
    /\ authoredKey(i,n)=expected(i).reads[n]
    <2>. TAKE i \in DOMAIN rows
    <2>. TAKE n \in 1..expected(i).count
    <2>. SUFFICES ASSUME expected(i).kinds[n]="read" PROVE
        /\ i \in DOMAIN RHSOutputInput!MasterNodeCounts
        /\ n \in 1..RHSOutputInput!MasterNodeCounts[i]
        /\ RHSOutputInput!MasterNodeKinds[i][n]="read"
        /\ sourceOrigin(i,n)=originAt(i,n)
        /\ authoredKey(i,n)=expected(i).reads[n]
        OBVIOUS
    <2>layout. /\ RHSOutputNodeCounts=RHSOutputInput!MasterNodeCounts
                /\ RHSOutputNodeKinds=RHSOutputInput!MasterNodeKinds
        BY ONLY IsaM("simp") DEF RHSOutputNodeCounts,RHSOutputInput!MasterNodeCounts,
            RHSOutputNodeKinds,RHSOutputInput!MasterNodeKinds
    <2>readIndices. /\ i \in DOMAIN RHSOutputInput!MasterNodeCounts
                     /\ n \in 1..RHSOutputInput!MasterNodeCounts[i]
                     /\ RHSOutputInput!MasterNodeKinds[i][n]="read"
        BY ONLY <1>columnsDomain,<1>expectedTreeColumns,<2>layout,(i \in DOMAIN rows),
            (n \in 1..expected(i).count),(expected(i).kinds[n]="read"),SMT
    <2>key. authoredKey(i,n)=expected(i).reads[n]
        BY ONLY <1>shapes,<1>sourceKey,(i \in DOMAIN rows),(n \in 1..expected(i).count),
            (expected(i).kinds[n]="read"),SMT DEF expected,RHSOutputInput!Rule!PhysicalAssignmentOperandsMatch
    <2>origin. sourceOrigin(i,n)=originAt(i,n)
        BY ONLY <2>readIndices,SMT DEF rows,RHSOutputRows,RHSOutputInput!MasterRows,sourceOrigin,originAt
    <2>. QED BY ONLY <2>readIndices,<2>key,<2>origin
<1>matchSubstitution. \A i \in DOMAIN rows : \A n \in 1..expected(i).count : expected(i).kinds[n]="read" =>
   LET key == expected(i).reads[n]
       cell == scheduled[i].value[originAt(i,n)]
   IN /\ cell.origin=originAt(i,n) /\ cell.kind="read"
      /\ substitutedName(i,n)=RHSOutputInput!Rule!StateExprReplaceReadName(incoming[i],key)
    BY ONLY <1>authoredReadOccurrences,<1>rawReadOccurrences,SMT DEF sourceCell,substitutedName
<1>actualNamesAtTypedSlots. \A i \in DOMAIN RHSOutputInput!MasterNodeCounts :
    \A n \in 1..RHSOutputInput!MasterNodeCounts[i] : RHSOutputInput!MasterNodeKinds[i][n]="read" =>
       LET slot == verified(i,n)[3]
           key == authoredKey(i,n)
       IN /\ slot \in 0..(i-1) /\ key \in RHSOutputInput!MasterFields
          /\ sourceCell(i,n).payload=IF slot=0 THEN key ELSE nameAt(slot)
    BY ONLY IsaM("simp"),SMT DEF sourceOrigin,sourceCell,scheduled,nameAt,authoredKey,verified,RHSOutputTypedReads,
        RHSOutputInput!MasterNodeCounts,RHSOutputInput!MasterNodeKinds,RHSOutputInput!MasterNodeReadKeys,
        RHSOutputInput!MasterFields,RHSOutputInput!MasterRetainedOrigins,RHSOutputInput!MasterScheduledDefinitions
<1>matchedDefinitions. \A i \in DOMAIN NativeSelectedCaptureTags : \A n \in 1..NativeSelectedNodeCounts[i] :
    NativeSelectedNodeKinds[i][n]="read" => typed(i,n) = verified(i,n)
    BY ONLY IsaM("simp"), SMT DEF typed, verified, NativeSelectedMatchedReads, RHSOutputTypedReads,
        NativeSelectedCaptureTags, NativeSelectedNodeCounts, NativeSelectedNodeKinds
<1>verifiedNames. \A i \in DOMAIN rows : \A n \in 1..expected(i).count : expected(i).kinds[n]="read" =>
   LET key == expected(i).reads[n]
       op == RHSOutputVerifiedNodes[i].value[n].operation
       slot == verified(i,n)[3]
   IN /\ slot \in 0..(i-1) /\ key \in RHSOutputInput!MasterFields
      /\ \E depth,path : ReturnedProjection!PairedRhsPath(expected(i),RHSOutputVerifiedNodes[i],
                               RHSOutputVerifiedDefinitions[i],n,depth,path)
      /\ IF slot=0
         THEN /\ op= <<"state",RHSOutputStateIDs[key]>> /\ substitutedName(i,n)=key
         ELSE /\ op= <<"binding",bindingAt(slot)>> /\ substitutedName(i,n)=nameAt(slot)
    <2>. TAKE i \in DOMAIN rows
    <2>. TAKE n \in 1..expected(i).count
    <2>. SUFFICES ASSUME expected(i).kinds[n]="read" PROVE
        LET key == expected(i).reads[n]
            op == RHSOutputVerifiedNodes[i].value[n].operation
            slot == verified(i,n)[3]
        IN /\ slot \in 0..(i-1) /\ key \in RHSOutputInput!MasterFields
           /\ \E depth,path : ReturnedProjection!PairedRhsPath(expected(i),RHSOutputVerifiedNodes[i],
                                RHSOutputVerifiedDefinitions[i],n,depth,path)
           /\ IF slot=0
              THEN /\ op= <<"state",RHSOutputStateIDs[key]>> /\ substitutedName(i,n)=key
              ELSE /\ op= <<"binding",bindingAt(slot)>> /\ substitutedName(i,n)=nameAt(slot)
        OBVIOUS
    <2>. DEFINE key == expected(i).reads[n]
                op == RHSOutputVerifiedNodes[i].value[n].operation
                slot == verified(i,n)[3]
    <2>names. /\ slot \in 0..(i-1) /\ key \in RHSOutputInput!MasterFields
                /\ substitutedName(i,n)=IF slot=0 THEN key ELSE nameAt(slot)
        BY ONLY <1>authoredReadOccurrences,<1>actualNamesAtTypedSlots,(i \in DOMAIN rows),
            (n \in 1..expected(i).count),(expected(i).kinds[n]="read"),SMT DEF key,slot,sourceCell,substitutedName
    <2>columns. /\ i \in DOMAIN RHSOutputNodeCounts /\ n \in 1..RHSOutputNodeCounts[i]
                  /\ RHSOutputNodeKinds[i][n]="read"
        BY ONLY <1>columnsDomain,<1>expectedTreeColumns,(i \in DOMAIN rows),
            (n \in 1..expected(i).count),(expected(i).kinds[n]="read"),SMT
    <2>verifiedOperand. op= <<verified(i,n)[1],verified(i,n)[2]>>
        BY ONLY <2>columns,<1>verifiedReadOperations,SMT DEF op,verified
    <2>nativeSlot. /\ i \in DOMAIN NativeSelectedCaptureTags
                   /\ n \in 1..NativeSelectedNodeCounts[i] /\ NativeSelectedNodeKinds[i][n]="read"
        BY ONLY <2>columns,<1>columnsDomain,<1>nonReadColumns,SMT
    <2>acceptedOperand. verified(i,n)=typed(i,n)
        BY ONLY <2>nativeSlot,<1>matchedDefinitions,SMT
    <2>authored. authoredKey(i,n)=key
        BY ONLY <1>authoredReadOccurrences,(i \in DOMAIN rows),(n \in 1..expected(i).count),
            (expected(i).kinds[n]="read"),SMT DEF key
    <2>nativeOperand. verified(i,n)=
        IF slot=0 THEN <<"state",RHSOutputStateIDs[key],0>>
        ELSE <<"binding",NativeSelectedCaptureBindings[slot].binding,slot>>
        BY ONLY <2>authored,<2>nativeSlot,<2>acceptedOperand,<1>typedReferences,SMT DEF slot
    <2>previousBinders. \A j \in 1..(i-1) : NativeSelectedCaptureBindings[j].binding=bindingAt(j)
        <3>range. 1..(i-1) \subseteq DOMAIN rows
            BY ONLY <1>support,(i \in DOMAIN rows),SMT
        <3>. QED BY ONLY <3>range,<1>verifiedDefinitions,<1>declarations,SMT
    <2>physicalRole. op=IF slot=0 THEN <<"state",RHSOutputStateIDs[key]>>
                        ELSE <<"binding",bindingAt(slot)>>
        <3>entry. CASE slot=0
            BY ONLY <3>entry,<2>nativeOperand,<2>verifiedOperand,SMT
        <3>previous. CASE slot#0
            <4>index. slot \in 1..(i-1)
                BY ONLY <3>previous,<2>names,SMT
            <4>binder. NativeSelectedCaptureBindings[slot].binding=bindingAt(slot)
                BY ONLY <4>index,<2>previousBinders,SMT
            <4>. QED BY ONLY <3>previous,<4>binder,<2>nativeOperand,<2>verifiedOperand,SMT
        <3>. QED BY ONLY <3>entry,<3>previous,SMT
    <2>role. /\ slot \in 0..(i-1) /\ key \in RHSOutputInput!MasterFields
              /\ IF slot=0 THEN /\ op= <<"state",RHSOutputStateIDs[key]>> /\ substitutedName(i,n)=key
                           ELSE /\ op= <<"binding",bindingAt(slot)>> /\ substitutedName(i,n)=nameAt(slot)
        BY ONLY <2>names,<2>physicalRole,SMT
    <2>path. \E depth,path : ReturnedProjection!PairedRhsPath(expected(i),RHSOutputVerifiedNodes[i],
                 RHSOutputVerifiedDefinitions[i],n,depth,path)
        BY ONLY <1>verifiedPaths,(i \in DOMAIN rows),(n \in 1..expected(i).count),SMT
    <2>. QED BY ONLY <2>role,<2>path,SMT DEF key,op,slot
<1>typedWriter. \A i \in DOMAIN rows : \A n \in 1..expected(i).count : expected(i).kinds[n]="read" =>
    RHSOutputInput!Rule!LastDirectCopy(rows,i-1,expected(i).reads[n],typed(i,n)[3])
    <2>. TAKE i \in DOMAIN rows
    <2>. TAKE n \in 1..expected(i).count
    <2>. SUFFICES ASSUME expected(i).kinds[n]="read" PROVE
        RHSOutputInput!Rule!LastDirectCopy(rows,i-1,expected(i).reads[n],typed(i,n)[3])
        OBVIOUS
    <2>. DEFINE key == expected(i).reads[n]
                slot == typed(i,n)[3]
    <2>native. n \in 1..got(i).count /\ got(i).kinds[n]="read"
        BY ONLY <1>shapes,(i \in DOMAIN rows),(n \in 1..expected(i).count),
            (expected(i).kinds[n]="read"),SMT DEF RHSOutputInput!Rule!PhysicalAssignmentOperandsMatch,expected
    <2>index. /\ i \in DOMAIN NativeSelectedCaptureTags /\ n \in 1..NativeSelectedNodeCounts[i]
              /\ NativeSelectedNodeKinds[i][n]="read"
        BY ONLY <1>columnsDomain,<1>nativePlan,<2>native,(i \in DOMAIN rows),SMT DEF NativeSelectedPlans
    <2>paired. typed(i,n)=verified(i,n)
        BY ONLY <2>index,<1>matchedDefinitions,SMT
    <2>verifiedName. /\ verified(i,n)[3] \in 0..(i-1) /\ key \in RHSOutputInput!MasterFields
                      /\ substitutedName(i,n)=IF verified(i,n)[3]=0 THEN key ELSE nameAt(verified(i,n)[3])
        BY ONLY <1>verifiedNames,(i \in DOMAIN rows),(n \in 1..expected(i).count),
            (expected(i).kinds[n]="read"),IsaM("blast"),SMT DEF key
    <2>sameSlot. verified(i,n)[3]=slot
        BY ONLY <2>paired,SMT DEF slot
    <2>slotRange. slot \in 0..(i-1) /\ key \in RHSOutputInput!MasterFields
        BY ONLY <2>sameSlot,<2>verifiedName,SMT
    <2>returnedName. substitutedName(i,n)=IF slot=0 THEN key ELSE nameAt(slot)
        BY ONLY <2>sameSlot,<2>verifiedName,SMT
    <2>earlierRows. 1..(i-1) \subseteq DOMAIN replayRows
        BY ONLY <1>replayRows,<1>support,(i \in DOMAIN rows),SMT
    <2>earlierNames. \A j \in 1..(i-1) : replayRows[j].binding=nameAt(j)
        BY ONLY <2>earlierRows,<1>replayRows,SMT
    <2>sameName. substitutedName(i,n)=IF slot=0 THEN key ELSE replayRows[slot].binding
        <3>entry. CASE slot=0
            BY ONLY <3>entry,<2>returnedName,SMT
        <3>capture. CASE slot#0
            <4>earlier. slot \in 1..(i-1)
                BY ONLY <3>capture,<2>slotRange,SMT
            <4>. QED BY ONLY <3>capture,<4>earlier,<2>earlierNames,<2>returnedName,SMT
        <3>. QED BY ONLY <3>entry,<3>capture,SMT
    <2>substitution. substitutedName(i,n)=RHSOutputInput!Rule!StateExprReplaceReadName(incoming[i],key)
        BY ONLY <1>matchSubstitution,(i \in DOMAIN rows),(n \in 1..expected(i).count),
            (expected(i).kinds[n]="read"),SMT DEF key
    <2>unique. /\ \A earlier \in 1..(i-1) : replayRows[earlier].binding \notin RHSOutputInput!MasterFields
                /\ \A earlier,later \in 1..(i-1) : replayRows[earlier].binding=replayRows[later].binding => earlier=later
        BY ONLY <1>declarationNames,<1>replayRows,<1>support,(i \in DOMAIN rows),SMT
    <2>route. RHSOutputInput!Rule!LastDirectCopy(replayRows,i-1,key,slot)
        BY ONLY <1>replayRows,<1>incoming,<2>slotRange,<2>sameName,<2>substitution,<2>unique,(i \in DOMAIN rows),
             RHSOutputUsesTheMachineIntegerDomain,RHSOutputInput!Rule!TheCheckedScheduledReadHasItsPrewriteDefinition,SMT
    <2>. QED BY ONLY <2>route,<1>replayRows,<1>support,(i \in DOMAIN rows),SMT DEF key,slot,RHSOutputInput!Rule!LastDirectCopy
<1>rawSyntax. \A i \in DOMAIN NativeSelectedCaptureTags : \A n \in 1..NativeSelectedNodeCounts[i] :
    NativeSelectedNodeKinds[i][n]="read" =>
    \/ \E k \in RHSOutputKeys :
           /\ NativeSelectedNodeReads[i][n] = <<"state",NativeFormalNames[k]>>
           /\ token(i,n) = NativeFieldTokens[k]
    \/ \E pos \in 1..(i-1) :
           /\ NativeSelectedNodeReads[i][n] = <<"capture",pos>>
           /\ token(i,n) = NativeLocalTokens[pos]
    BY ONLY IsaM("simp"),SMT DEF token,NativeSelectedCaptureTags,NativeSelectedNodeCounts,
        NativeSelectedNodeKinds,NativeSelectedNodeReads,NativeSelectedNodeReadTokens,
        NativeFieldTokens,NativeLocalTokens,RHSOutputStateIDs,RHSOutputKeys,NativeFormalNames,
        NativeSelectedStateReadRoutes,NativeSelectedCaptureBindings
<1>selectedToken. \A i \in DOMAIN rows : \A n \in 1..got(i).count : got(i).kinds[n]="read" =>
    RHSOutputInput!Rule!NativeDecodedOperandUsesADeclaredToken(
        RHSOutputInput!MasterFields,NativeFieldTokens,NativeLocalTokens,NativeFormalNames,
        i,token(i,n),got(i).reads[n])
    <2>. TAKE i \in DOMAIN rows
    <2>columns. /\ i \in DOMAIN NativeSelectedCaptureTags
                /\ got(i).count=NativeSelectedNodeCounts[i] /\ got(i).kinds=NativeSelectedNodeKinds[i]
                /\ got(i).reads=NativeSelectedNodeReads[i]
        BY ONLY <1>columnsDomain,<1>nativePlan,(i \in DOMAIN rows),SMT DEF NativeSelectedPlans
    <2>. TAKE n \in 1..got(i).count
    <2>. SUFFICES ASSUME got(i).kinds[n]="read"
                  PROVE RHSOutputInput!Rule!NativeDecodedOperandUsesADeclaredToken(
                      RHSOutputInput!MasterFields,NativeFieldTokens,NativeLocalTokens,NativeFormalNames,
                      i,token(i,n),got(i).reads[n])
        OBVIOUS
    <2>read. /\ n \in 1..NativeSelectedNodeCounts[i] /\ NativeSelectedNodeKinds[i][n]="read"
        BY ONLY <2>columns,(n \in 1..got(i).count),(got(i).kinds[n]="read"),SMT
    <2>. QED BY ONLY <1>rawSyntax,<2>columns,<2>read,<1>keys,IsaM("blast"),SMT
        DEF RHSOutputInput!Rule!NativeDecodedOperandUsesADeclaredToken
<1>decoded. RHSOutputInput!Rule!NativeRawCapturesUseTheReadSyntax(DecodedNativeAction,rows,
    NativeFieldTokens,NativeLocalTokens,NativeFormalNames,NativeSelectedNodeReadTokens)
    <2>readWire. \A i \in DOMAIN rows : \A n \in 1..got(i).count : got(i).kinds[n]="read" =>
        got(i).reads[n] = RHSOutputInput!Rule!NativeDecodedTokenReference(
            NativeFieldTokens, NativeLocalTokens, NativeFormalNames, i, token(i,n))
        <3>. TAKE i \in DOMAIN rows
        <3>. TAKE n \in 1..got(i).count
        <3>. SUFFICES ASSUME got(i).kinds[n]="read" PROVE
             got(i).reads[n] = RHSOutputInput!Rule!NativeDecodedTokenReference(
                 NativeFieldTokens, NativeLocalTokens, NativeFormalNames, i, token(i,n))
             OBVIOUS
        <3>. DEFINE lookup(word) == RHSOutputInput!Rule!NativeDecodedTokenReference(
                        NativeFieldTokens, NativeLocalTokens, NativeFormalNames, i, word)
        <3>decode. /\ \A k \in RHSOutputInput!MasterFields : lookup(NativeFieldTokens[k]) = <<"state",NativeFormalNames[k]>>
                   /\ \A pos \in 1..(i-1) : lookup(NativeLocalTokens[pos]) = <<"capture",pos>>
            BY ONLY <1>distinct, (i \in DOMAIN rows), RHSOutputInput!Rule!NativeDecoderRecognizesTheDistinctFieldAndLocalTokens, SMT
                DEF lookup
        <3>accepted. RHSOutputInput!Rule!NativeDecodedOperandUsesADeclaredToken(
                         RHSOutputInput!MasterFields,NativeFieldTokens,NativeLocalTokens,NativeFormalNames,
                         i,token(i,n),got(i).reads[n])
            BY ONLY <1>selectedToken,(i \in DOMAIN rows),(n \in 1..got(i).count),(got(i).kinds[n]="read"),SMT
        <3>. QED BY ONLY <3>accepted,<3>decode,SMT
            DEF lookup,RHSOutputInput!Rule!NativeDecodedOperandUsesADeclaredToken
    <2>. QED BY ONLY <2>readWire, <1>rawDomain, <1>shapes, <1>distinct, SMT
            DEF got, token, RHSOutputInput!Rule!NativeRawCapturesUseTheReadSyntax
<1>scheduled. RHSOutputInput!Rule!NativeReadTokensUseTheScheduledDeclarations(rows,
    NativeFieldTokens,NativeLocalTokens,NativeSelectedNodeReadTokens)
    <2>names. \A a,b \in RHSOutputInput!MasterFields : NativeFormalNames[a]=NativeFormalNames[b] => a=b
        BY ONLY <1>slots DEF RHSOutputInput!Rule!NativeCopyKnownRoles
    <2>leaves. \A i \in DOMAIN rows : \A n \in 1..expected(i).count : expected(i).kinds[n]="read" =>
        LET key == expected(i).reads[n]
            j == typed(i,n)[3]
        IN /\ key \in RHSOutputInput!MasterFields /\ j \in 0..(i-1)
           /\ RHSOutputInput!Rule!LastDirectCopy(rows,i-1,key,j)
           /\ got(i).reads[n] = IF j=0 THEN <<"state",NativeFormalNames[key]>> ELSE <<"capture",j>>
           /\ RHSOutputInput!Rule!NativeDecodedOperandUsesADeclaredToken(
                RHSOutputInput!MasterFields,NativeFieldTokens,NativeLocalTokens,NativeFormalNames,
                i,token(i,n),got(i).reads[n])
        <3>. TAKE i \in DOMAIN rows
        <3>. TAKE n \in 1..expected(i).count
        <3>. SUFFICES ASSUME expected(i).kinds[n]="read" PROVE
            LET key == expected(i).reads[n]
                j == typed(i,n)[3]
            IN /\ key \in RHSOutputInput!MasterFields /\ j \in 0..(i-1)
               /\ RHSOutputInput!Rule!LastDirectCopy(rows,i-1,key,j)
               /\ got(i).reads[n] = IF j=0 THEN <<"state",NativeFormalNames[key]>> ELSE <<"capture",j>>
               /\ RHSOutputInput!Rule!NativeDecodedOperandUsesADeclaredToken(
                    RHSOutputInput!MasterFields,NativeFieldTokens,NativeLocalTokens,NativeFormalNames,
                    i,token(i,n),got(i).reads[n])
            OBVIOUS
        <3>read. n \in 1..got(i).count /\ got(i).kinds[n]="read"
            BY ONLY <1>shapes,(i \in DOMAIN rows),(n \in 1..expected(i).count),
                (expected(i).kinds[n]="read"),SMT DEF RHSOutputInput!Rule!PhysicalAssignmentOperandsMatch,expected
        <3>. QED BY ONLY <3>read,<1>references,<1>typedWriter,<1>keys,<1>selectedToken,
            (i \in DOMAIN rows),(n \in 1..expected(i).count),(expected(i).kinds[n]="read"),SMT
    <2>. QED BY ONLY <1>support,<2>names,<2>leaves,RHSOutputInput!Rule!MatchedNativeReadsSupplyScheduledDeclarations,
        SMT DEF expected,got,typed,token,RHSOutputInput!Rule!NativeMatchedReadEvidence,
            RHSOutputInput!Rule!NativeMatchedReadAt
<1>routed.
    /\ RHSOutputInput!Rule!NativeAssignmentReadNamesAreKnown(DecodedNativeAction,NativeFormalNames)
    /\ DOMAIN NormalizedNativeAction.captures=DOMAIN rows
    /\ \A i \in DOMAIN rows :
        /\ RHSOutputInput!Rule!PhysicalAssignmentReadsNameWriters(rows,i,NormalizedNativeAction.captures[i])
        /\ RHSOutputInput!Rule!PhysicalAssignmentReadsMatchRoutes(rows,i,NormalizedNativeAction.captures[i])
    BY ONLY <1>slots, <1>support, <1>decoded, <1>scheduled, RHSOutputInput!Rule!NativeRhsRoutesFollowDecodedReadTokens, SMT
        DEF NormalizedNativeAction
<1>writeDomain.
    /\ Len(DecodedNativeAction.writes) \in Nat
    /\ DOMAIN DecodedNativeAction.writes = 1..Len(DecodedNativeAction.writes)
    BY ONLY <1>selected, SMT DEF NativeSelectedAction, NativeSelectedWrites
<1>writeCount.
    /\ Len(NormalizedNativeAction.writes) = Len(DecodedNativeAction.writes)
    /\ DOMAIN NormalizedNativeAction.writes = DOMAIN DecodedNativeAction.writes
    <2>. DEFINE writes == NormalizedNativeAction.writes
                values == {writes[index] : index \in DOMAIN writes}
    <2>domain. DOMAIN writes = DOMAIN DecodedNativeAction.writes
        BY ONLY SMT DEF writes, NormalizedNativeAction, RHSOutputInput!Rule!NativeAssignmentRekey,
            RHSOutputInput!Rule!NativeCopyRekey
    <2>function. writes \in [1..Len(DecodedNativeAction.writes) -> values]
        BY ONLY <2>domain, <1>writeDomain, SMT DEF writes, values, NormalizedNativeAction,
            RHSOutputInput!Rule!NativeAssignmentRekey, RHSOutputInput!Rule!NativeCopyRekey
    <2>sequence. writes \in Seq(values)
        BY ONLY <2>function, <1>writeDomain, RHSOutputInput!Rule!SeqDef, SMT
    <2>. QED BY ONLY <2>domain, <2>sequence, <1>writeDomain, RHSOutputInput!Rule!LenProperties, SMT DEF writes
<1>updates.
    /\ NormalizedNativeAction.guards = NativeSelectedGuards
    /\ NormalizedNativeAction.writes = [index \in DOMAIN NativeSelectedWrites |->
           LET write == NativeSelectedWrites[index]
           IN <<RHSOutputInput!Rule!NativeCopyKey(RHSOutputInput!MasterFields, NativeFormalNames, "pc", write[1]),
                IF write[2][1] = "state" THEN <<"state",
                    RHSOutputInput!Rule!NativeCopyKey(RHSOutputInput!MasterFields, NativeFormalNames, "pc", write[2][2])>>
                ELSE write[2]>>]
    BY ONLY <1>selected, SMT DEF NormalizedNativeAction, NativeSelectedAction,
        RHSOutputInput!Rule!NativeAssignmentRekey, RHSOutputInput!Rule!NativeCopyRekey
<1>frame.
    /\ RHSOutputInput!MasterFields \subseteq STRING
    /\ RHSOutputInput!Rule!NativeCopyControlSlot \notin RHSOutputInput!MasterFields
    /\ NormalizedNativeAction.guards = <<RHSOutputEntry>>
    /\ \A key \in RHSOutputInput!Rule!NativeCopyFields(RHSOutputInput!MasterFields) :
           \E index \in DOMAIN NormalizedNativeAction.writes : NormalizedNativeAction.writes[index][1] = key
    BY ONLY <1>updates, <1>keys, <1>names, SMT
        DEF NativeSelectedGuards, NativeSelectedWrites, RHSOutputKeys, RHSOutputEntry,
            RHSOutputInput!Rule!NativeCopyFields, RHSOutputInput!Rule!NativeCopyControlSlot
<1>writeRefs. \A index \in DOMAIN NormalizedNativeAction.writes :
    LET key == NormalizedNativeAction.writes[index][1]
    IN /\ key \in RHSOutputInput!Rule!NativeCopyFields(RHSOutputInput!MasterFields)
       /\ NormalizedNativeAction.writes[index][2] =
            IF key = RHSOutputInput!Rule!NativeCopyControlSlot THEN <<"control", RHSOutputExit>> ELSE RHSOutputWriteRoutes[key]
    BY ONLY <1>updates, <1>keys, <1>names, SMT
        DEF NativeSelectedWrites, RHSOutputKeys, RHSOutputExit, RHSOutputWriteRoutes,
            RHSOutputInput!Rule!NativeCopyFields, RHSOutputInput!Rule!NativeCopyControlSlot
<1>writes.
    RHSOutputInput!Rule!NativeAssignmentWritesNameLastTargets(RHSOutputRows, NormalizedNativeAction, RHSOutputEntry, RHSOutputExit)
    BY ONLY <1>keys, <1>writeDomain, <1>writeCount, <1>frame, <1>writeRefs, ActualRenderedWriteRoutesNameTheAuthoredWriters, SMT
        DEF RHSOutputInput!Rule!NativeAssignmentWritesNameLastTargets, RHSOutputInput!Rule!NativeCopyFields, RHSOutputCount
<1>. QED BY ONLY <1>dispatch, <1>slots, <1>routed, <1>rawDomain, <1>support, <1>writes, SMT
    DEF rows, RHSOutputInput!Rule!NativeAssignmentsNameTheirOperandsAndWrites, NormalizedNativeAction, RHSOutputCount

THEOREM ActualNativeAndTLAInitialObservationsUseTheCertifiedAssignmentHistory ==
    ASSUME Init
    PROVE \E history :
        /\ RHSOutputSourceHistory(history)
        /\ RHSOutputGeneratedHistory(history)
        /\ RHSOutputHistoryObservation(history)
        /\ ActualNativeAssignmentCaptureHistory(history)
        /\ RHSOutputInput!Rule!NativeAssignmentCheckedCallback(ActualNativeFailure.before,
               RHSOutputActionLabel, NativeActionOrdinal, RHSOutputSelected,
               RHSOutputInput!Rule!NativeAssignmentPrefix(history[RHSOutputCount])) = {ActualNativeFailure}
        /\ RHSOutputSelectedSubExpressions = {<<ActualNativeFailure.site, 3>>}
        /\ RHSOutputActualFailures = {ActualNativeProjection}
        /\ RHSOutputActualFailures =
            {[site |-> 2, target |-> "count", payload |-> <<"integerOverflow", "addition", <<RHSOutputMax, 1>>>>,
                  completed |-> <<RHSOutputMax>>, before |-> [count |-> RHSOutputMax]]}
        /\ ~ENABLED Next
        /\ ~RHSOutputSelectedEvaluationCheck
PROOF
<1>entry.
    /\ RHSOutputStateType
    /\ RHSOutputSelected
    /\ ActualNativeFailure.label = RHSOutputActionLabel
    /\ ActualNativeFailure.actionOrdinal = 0
    /\ NativeArithmeticDispatch.formal = "advance"
    /\ ActualNativeFailure.before["pc"] = pc
    /\ [key \in RHSOutputKeys |-> ActualNativeFailure.before[key]] = RHSOutputBefore
    BY Init, ActualArithmeticCandidateInvokesTheCheckedNativeVisitor, SMT
        DEF Init, RHSOutputStateType, RHSOutputSelected, RHSOutputEntry, RHSOutputActionLabel,
            RHSOutputKeys, RHSOutputBefore, ActualNativeFailure, NativeAssignmentFailure, RHSOutputMin, RHSOutputMax
<1>actual. PICK history :
    RHSOutputSourceHistory(history) /\ RHSOutputGeneratedHistory(history) /\ RHSOutputHistoryObservation(history)
    BY <1>entry, ActualTLAActionHasACertifiedAssignmentHistory
<1>type. RHSOutputBefore \in RHSOutputInput!Rule!AssignmentBindings
    BY ONLY <1>entry, SMT
        DEF RHSOutputStateType, RHSOutputKeys, RHSOutputMin, RHSOutputMax, RHSOutputInput!MasterFields,
            RHSOutputInput!Rule!AssignmentBindings, RHSOutputInput!Rule!AssignmentIntValues
<1>source.
    /\ RHSOutputInput!Rule!SupportedAssignmentList(RHSOutputRows)
    /\ RHSOutputInput!Rule!AssignmentListHistory(FALSE, RHSOutputBefore, RHSOutputRows, history)
    BY ONLY <1>actual, RHSOutputSourceRowsAreSupportedAndMatchTheActionInventory DEF RHSOutputSourceHistory
<1>native. ActualNativeAssignmentCaptureHistory(history)
    BY ONLY <1>type, <1>source, ActualNativeActionOperandsAndWritesNameTheAuthoredAssignmentRoles,
        RHSOutputInput!Rule!PhysicalNativeCapturesUseTheCertifiedAssignmentHistory, SMT
        DEF ActualNativeAssignmentCaptureHistory, NormalizedNativeAction, RHSOutputCount
<1>receipt.
    /\ ActualNativeFailure.site = 2
    /\ ActualNativeFailure.payload = <<"integerOverflow", "addition", <<RHSOutputMax, 1>>>>
    /\ ActualNativeFailure.completed = <<RHSOutputMax>>
    BY ONLY SMT DEF ActualNativeFailure, NativeAssignmentFailure, RHSOutputMax
<1>event. /\ RHSOutputSelectedSubExpressions = {<<ActualNativeFailure.site, 3>>}
           /\ RHSOutputActualFailures = {ActualNativeProjection}
    <2>prior. /\ pc = "advance"
               /\ count = RHSOutputMax - 1
        BY ONLY Init, SMT DEF Init, RHSOutputMax
    <2>first. ~__SwiftTLAOverflowFailure0
        BY ONLY <2>prior, SMT DEF __SwiftTLAOverflowFailure0, RHSOutputMax
    <2>second. __SwiftTLAOverflowFailure0_1
        BY ONLY <2>prior, SMT DEF __SwiftTLAOverflowFailure0_1, RHSOutputMax
    <2>guards. /\ DOMAIN RHSOutputGuards = {1, 2}
                /\ RHSOutputGuards[1] = __SwiftTLAOverflowFailure0
                /\ RHSOutputGuards[2] = __SwiftTLAOverflowFailure0_1
        BY ONLY IsaM("simp") DEF RHSOutputGuards
    <2>probes. RHSOutputFailureProbeSites = {2}
        BY ONLY <2>first, <2>second, <2>guards, SMT DEF RHSOutputFailureProbeSites
    <2>position. RHSOutputProbePositions[2] = <<ActualNativeFailure.site, 3>>
        BY ONLY <1>receipt, SMT DEF RHSOutputProbePositions
    <2>sites. RHSOutputSelectedSubExpressions = {<<ActualNativeFailure.site, 3>>}
        BY ONLY <2>position, <2>probes, SMT DEF RHSOutputSelectedSubExpressions
    <2>payload. RHSOutputPayloads[2] =
        [operation |-> __SwiftTLAOverflowOperation0_1, operands |-> __SwiftTLAOverflowOperands0_1,
         prefix |-> __SwiftTLAOverflowBefore0_1]
        BY ONLY <2>second, SMT DEF RHSOutputPayloads
    <2>sum. count + 1 = RHSOutputMax
        BY ONLY <2>prior, SMT DEF RHSOutputMax
    <2>nativePayload.
        /\ ActualNativeFailure.payload[2] = "addition"
        /\ ActualNativeFailure.payload[3] = <<RHSOutputMax, 1>>
        BY ONLY <1>receipt, IsaM("simp"), SMT
    <2>physicalOperands. __SwiftTLAOverflowOperands0_1 = <<RHSOutputMax, 1>>
        BY ONLY <2>sum, SMT DEF __SwiftTLAOverflowOperands0_1
    <2>physicalPrefix. __SwiftTLAOverflowBefore0_1 = <<RHSOutputMax>>
        BY ONLY <2>second, <2>sum, SMT DEF __SwiftTLAOverflowBefore0_1
    <2>fields.
        /\ __SwiftTLAOverflowOperation0_1 = ActualNativeFailure.payload[2]
        /\ __SwiftTLAOverflowOperands0_1 = ActualNativeFailure.payload[3]
        /\ __SwiftTLAOverflowBefore0_1 = ActualNativeFailure.completed
        BY ONLY <1>receipt, <2>nativePayload, <2>physicalOperands, <2>physicalPrefix, SMT
            DEF __SwiftTLAOverflowOperation0_1
    <2>value. RHSOutputFailureEvent(RHSOutputProbePositions[2][1], RHSOutputPayloads[2].operation,
                                    RHSOutputPayloads[2].operands, RHSOutputPayloads[2].prefix) = ActualNativeProjection
        BY ONLY <2>position, <2>payload, <2>fields, SMT DEF ActualNativeProjection
    <2>failures. RHSOutputActualFailures = {ActualNativeProjection}
        BY ONLY <2>probes, <2>value, SMT DEF RHSOutputActualFailures
    <2>. QED BY ONLY <2>sites, <2>failures
<1>failure. LET final == history[RHSOutputCount]
    IN /\ final.failure # <<>>
       /\ final.failure.site = ActualNativeFailure.site
       /\ final.failure.payload = ActualNativeFailure.payload
       /\ final.completed = ActualNativeFailure.completed
    BY <1>entry, <1>actual, <1>event, SMT DEF RHSOutputHistoryObservation, RHSOutputHistoryFailures,
        ActualNativeProjection, ActualNativeFailure, NativeAssignmentFailure, RHSOutputFailureEvent
<1>callback.
    RHSOutputInput!Rule!NativeAssignmentCheckedCallback(ActualNativeFailure.before,
        RHSOutputActionLabel, NativeActionOrdinal, RHSOutputSelected,
        RHSOutputInput!Rule!NativeAssignmentPrefix(history[RHSOutputCount])) = {ActualNativeFailure}
    BY <1>entry, <1>failure, SMT DEF RHSOutputInput!Rule!NativeAssignmentCheckedCallback,
        RHSOutputInput!Rule!NativeAssignmentPrefix, NativeActionOrdinal, ActualNativeFailure, NativeAssignmentFailure
<1>rows.
    /\ RHSOutputKeys = RHSOutputInput!MasterFields
    /\ Len(RHSOutputRows) = 2
    /\ DOMAIN RHSOutputRows = 1..2
    /\ \A index \in DOMAIN RHSOutputRows : RHSOutputRows[index].target \in RHSOutputInput!MasterFields
    BY ONLY RHSOutputSourceRowsAreSupportedAndMatchTheActionInventory, SMT
        DEF RHSOutputCount, RHSOutputInput!Rule!SupportedAssignmentList
<1>targets. \A index \in 1..2 :
    /\ RHSOutputRows[index].target = RHSOutputInput!MasterTargets[index]
    /\ RHSOutputInput!MasterTargets[index] = "count"
    BY ONLY <1>rows, SMT DEF RHSOutputInput!MasterFields, RHSOutputInput!MasterTargets
<1>prefix. Len(ActualNativeFailure.completed) = ActualNativeFailure.site - 1
    BY ONLY <1>receipt, SMT
<1>route. RHSOutputInput!Rule!CopyReceiptNamesWriter(
    RHSOutputRows, ActualNativeFailure.site - 1, "count", <<"capture", 1>>)
    BY ONLY <1>receipt, <1>targets, SMT DEF RHSOutputInput!Rule!CopyReceiptNamesWriter,
        RHSOutputInput!Rule!CopyReceiptOrdinal, RHSOutputInput!Rule!LastDirectCopy, RHSOutputInput!Rule!DirectCopyReference
<1>bounds.
    /\ Len(RHSOutputRows) \in Nat
    /\ ActualNativeFailure.site - 1 \in 0..Len(RHSOutputRows)
    /\ "count" \in RHSOutputInput!MasterFields
    BY ONLY <1>rows, <1>receipt, SMT DEF RHSOutputInput!MasterFields
<1>writer. RHSOutputInput!Rule!DirectCopyRoutes(RHSOutputInput!MasterFields, RHSOutputRows)[ActualNativeFailure.site - 1]["count"] =
    <<"capture", 1>>
    BY ONLY <1>route, <1>bounds, RHSOutputUsesTheMachineIntegerDomain,
        RHSOutputInput!Rule!NamedAssignmentReadRouteIsTheScheduledRoute, SMT
<1>. DEFINE nativeBefore == [key \in RHSOutputInput!MasterFields |-> ActualNativeFailure.before[key]]
            completed == ActualNativeFailure.completed
            routes == RHSOutputInput!Rule!DirectCopyRoutes(RHSOutputInput!MasterFields, RHSOutputRows)[Len(completed)]
<1>before. nativeBefore = RHSOutputBefore
    BY ONLY <1>entry, <1>rows, SMT DEF nativeBefore
<1>materialized. RHSOutputInput!Rule!CompletedAssignmentBindings(nativeBefore, RHSOutputRows, completed) = [count |-> RHSOutputMax]
    <2>reference. routes["count"] = <<"capture", 1>>
        BY ONLY <1>writer, <1>prefix, SMT DEF routes, completed
    <2>value. RHSOutputInput!Rule!CopyReferenceValue(nativeBefore, completed, routes["count"]) = RHSOutputMax
        BY ONLY <2>reference, <1>receipt, SMT DEF RHSOutputInput!Rule!CopyReferenceValue, completed
    <2>. QED BY ONLY <2>value, SMT DEF RHSOutputInput!MasterFields, routes,
        RHSOutputInput!Rule!CompletedAssignmentBindings, RHSOutputInput!Rule!CopyMaterializedState
<1>projection. ActualNativeProjection =
    [site |-> 2, target |-> "count", payload |-> <<"integerOverflow", "addition", <<RHSOutputMax, 1>>>>,
     completed |-> <<RHSOutputMax>>, before |-> [count |-> RHSOutputMax]]
    BY ONLY <1>receipt, <1>targets, <1>before, <1>materialized, SMT
        DEF ActualNativeProjection, RHSOutputFailureEvent, completed
<1>exact. RHSOutputActualFailures =
    {[site |-> 2, target |-> "count", payload |-> <<"integerOverflow", "addition", <<RHSOutputMax, 1>>>>,
      completed |-> <<RHSOutputMax>>, before |-> [count |-> RHSOutputMax]]}
    BY <1>event, <1>projection, SMT
<1>blocked. ~ENABLED Next
    BY ONLY Init, ActualOrderedOverflowInitialHasNoSuccessor, PTL
<1>rejected. ~RHSOutputSelectedEvaluationCheck
    BY <1>entry, <1>event, ConfiguredEvaluationCheckMatchesTheCompleteSelectedRHSFailure, SMT
<1>. WITNESS history
<1>. QED BY <1>actual, <1>native, <1>callback, <1>event, <1>exact, <1>blocked, <1>rejected

THEOREM ActualInitialEventRecordsTheExactOverflowAndPrecedingBindings ==
    ASSUME Init
    PROVE /\ RHSOutputActualFailures =
                {[site |-> 2, target |-> "count", payload |-> <<"integerOverflow", "addition", <<RHSOutputMax, 1>>>>,
                  completed |-> <<RHSOutputMax>>, before |-> [count |-> RHSOutputMax]]}
          /\ RHSOutputActualFailures = {ActualNativeProjection}
          /\ RHSOutputSelectedSubExpressions = {<<2, 3>>}
          /\ ~ENABLED Next
          /\ ~RHSOutputSelectedEvaluationCheck
    BY Init, ActualNativeAndTLAInitialObservationsUseTheCertifiedAssignmentHistory, SMT
       DEF ActualNativeFailure, NativeAssignmentFailure

LOCAL NativeCaptureObservation(visited) ==
    RHSOutputInput!Rule!NativeAssignmentCaptureHistory(RHSOutputBefore, NormalizedNativeAction, RHSOutputCount, visited)

LOCAL NativeCompletedAdvanceTo(completed, after, destination) ==
    RHSOutputInput!Rule!NativeCopyVisits(
        RHSOutputInput!Rule!NativeAssignmentMaterializationPlan(NormalizedNativeAction, completed),
        RHSOutputInput!MasterFields, RHSOutputBefore, after, pc, destination)

LOCAL NativeAssignmentAdvanceTo(after, destination) ==
    /\ after \in RHSOutputInput!Rule!AssignmentBindings
    /\ \E visited :
        /\ NativeCaptureObservation(visited)
        /\ visited[RHSOutputCount].failure = <<>>
        /\ NativeCompletedAdvanceTo(visited[RHSOutputCount].completed, after, destination)

ActualNativeAssignmentAdvance == NativeAssignmentAdvanceTo(RHSOutputAfter, pc')

LOCAL NativeAssignmentBefore ==
    [key \in RHSOutputKeys \cup {"pc"} |-> IF key = "pc" THEN pc ELSE RHSOutputBefore[key]]

LOCAL NativeAssignmentSelected ==
    \A index \in DOMAIN NormalizedNativeAction.guards : pc = NormalizedNativeAction.guards[index]

LOCAL NativeAssignmentFinalPrefix ==
    (CHOOSE visited : NativeCaptureObservation(visited))[RHSOutputCount]

LOCAL NativeAssignmentCheckedAppendSites ==
    {NativeSelectedFailureAppendSites[index] : index \in DOMAIN NativeSelectedFailureAppendSites}

ActualNativeAssignmentCallbackSnapshots ==
    RHSOutputInput!Rule!DecodedNativeAssignmentOrderedOutput(
        RHSOutputRows, DecodedNativeAction, NativeFormalNames, "pc", RHSOutputBefore, pc,
        NativeAssignmentCheckedAppendSites).callbacks

LOCAL NativeAssignmentEmptyFailureBuffer ==
    [count |-> 0, items |-> [index \in {} |-> index]]

LOCAL NativeAssignmentAppendReason(buffer, reason) ==
    RHSOutputInput!Rule!SwiftArrayAppending(buffer, reason)

\* A caught error is recorded with its lexical context and then appended to the returned buffer.
\* The accepted straight-line visitor reaches at most one such catch.
LOCAL NativeAssignmentReturnedFailureBuffer ==
    IF /\ NativeAssignmentSelected
       /\ NativeAssignmentFinalPrefix.failure # <<>>
       /\ NativeAssignmentFinalPrefix.failure.site \in NativeAssignmentCheckedAppendSites
    THEN NativeAssignmentAppendReason(NativeAssignmentEmptyFailureBuffer, NativeAssignmentFinalPrefix.failure.payload)
    ELSE NativeAssignmentEmptyFailureBuffer

ActualNativeAssignmentFailureReasons ==
    LET returned == NativeAssignmentReturnedFailureBuffer
    IN [index \in 1..returned.count |-> returned.items[index - 1]]

LOCAL NativeAssignmentRawFailures ==
    {event \in RHSOutputInput!Rule!NativeAssignmentCheckedCallback(NativeAssignmentBefore,
        RHSOutputActionLabel, NativeActionOrdinal, NativeAssignmentSelected, NativeAssignmentFinalPrefix) :
        event.payload \in {ActualNativeAssignmentFailureReasons[index] :
                               index \in DOMAIN ActualNativeAssignmentFailureReasons}}

LOCAL NativeAssignmentFailureEvent(event) ==
    [site |-> event.site, target |-> RHSOutputRows[event.site].target, payload |-> event.payload,
     completed |-> event.completed,
     before |-> RHSOutputInput!Rule!CompletedAssignmentBindings(
         [key \in RHSOutputInput!MasterFields |-> event.before[NativeFormalNames[key]]], RHSOutputRows, event.completed)]

ActualNativeAssignmentFailures ==
    {NativeAssignmentFailureEvent(event) : event \in NativeAssignmentRawFailures}

THEOREM NativeFailureAppendRetainsEarlierReasonsAndAddsTheCaughtReason ==
    ASSUME NEW buffer, NEW reason, buffer.count \in Nat
    PROVE LET appended == NativeAssignmentAppendReason(buffer, reason)
          IN /\ appended.count = buffer.count + 1
             /\ appended.items[buffer.count] = reason
             /\ \A index \in 0..(buffer.count - 1) : appended.items[index] = buffer.items[index]
    BY ONLY (buffer.count \in Nat), SMT
        DEF NativeAssignmentAppendReason, RHSOutputInput!Rule!SwiftArrayAppending

THEOREM ActualNativeAndTLAAdvanceAgreeOnTypedInput ==
    ASSUME RHSOutputStateType
    PROVE /\ (ActualNativeAssignmentAdvance <=> advance)
          /\ ActualNativeAssignmentFailures = RHSOutputActualFailures
          /\ \E history :
                /\ RHSOutputSourceHistory(history)
                /\ RHSOutputHistoryObservation(history)
                /\ LET final == history[RHSOutputCount] IN
                    /\ ActualNativeAssignmentCallbackSnapshots =
                        IF RHSOutputSelected /\ final.failure = <<>>
                        THEN << <<RHSOutputExit, final.bindings>> >>
                        ELSE <<>>
                    /\ ActualNativeAssignmentFailureReasons =
                        IF RHSOutputSelected /\ final.failure # <<>> THEN <<final.failure.payload>> ELSE <<>>
                    /\ ActualNativeAssignmentCallbackSnapshots \in Seq({<<RHSOutputExit, final.bindings>>})
                    /\ ActualNativeAssignmentFailureReasons \in Seq(RHSOutputInput!Rule!ArithmeticFailures)
                    /\ <<>> \notin RHSOutputInput!Rule!ArithmeticFailures
PROOF
<1>actual. PICK history : RHSOutputSourceHistory(history) /\ RHSOutputHistoryObservation(history)
    BY ONLY RHSOutputStateType, ActualTLAActionHasACertifiedAssignmentHistory
<1>. DEFINE final == history[RHSOutputCount]
<1>type. RHSOutputBefore \in RHSOutputInput!Rule!AssignmentBindings
    BY ONLY RHSOutputStateType, RHSOutputSourceRowsAreSupportedAndMatchTheActionInventory, SMT
        DEF RHSOutputStateType, RHSOutputMin, RHSOutputMax,
            RHSOutputInput!Rule!AssignmentBindings, RHSOutputInput!Rule!AssignmentIntValues
<1>source.
    /\ RHSOutputInput!Rule!SupportedAssignmentList(RHSOutputRows)
    /\ RHSOutputInput!Rule!AssignmentListHistory(FALSE, RHSOutputBefore, RHSOutputRows, history)
    BY ONLY <1>actual, RHSOutputSourceRowsAreSupportedAndMatchTheActionInventory DEF RHSOutputSourceHistory
<1>finalIndex. RHSOutputCount \in 0..Len(RHSOutputRows)
    BY ONLY <1>source, SMT DEF RHSOutputCount, RHSOutputInput!Rule!SupportedAssignmentList
<1>typedFinal. final.bindings \in RHSOutputInput!Rule!AssignmentBindings
    BY ONLY <1>source, <1>finalIndex, SMT
        DEF final, RHSOutputCount, RHSOutputInput!Rule!AssignmentListHistory, RHSOutputInput!Rule!AssignmentPrefixStates
<1>matching. \A visited : NativeCaptureObservation(visited) =>
    visited[RHSOutputCount] = RHSOutputInput!Rule!NativeAssignmentPrefix(final)
    <2>. SUFFICES ASSUME NEW visited, NativeCaptureObservation(visited)
                 PROVE visited[RHSOutputCount] = RHSOutputInput!Rule!NativeAssignmentPrefix(final)
        OBVIOUS
    <2>. QED BY ONLY <1>type, <1>source, <1>finalIndex, NativeCaptureObservation(visited),
        ActualNativeActionOperandsAndWritesNameTheAuthoredAssignmentRoles,
        RHSOutputInput!Rule!PhysicalNativePrefixAgreesWithTheCertifiedAssignments, SMT
        DEF NativeCaptureObservation, NormalizedNativeAction, RHSOutputCount, final
<1>native. ActualNativeAssignmentCaptureHistory(history)
    BY ONLY <1>type, <1>source, ActualNativeActionOperandsAndWritesNameTheAuthoredAssignmentRoles,
        RHSOutputInput!Rule!PhysicalNativeCapturesUseTheCertifiedAssignmentHistory, SMT
        DEF ActualNativeAssignmentCaptureHistory, NormalizedNativeAction, RHSOutputCount
<1>exists. \E visited : NativeCaptureObservation(visited)
    /\ visited[RHSOutputCount] = RHSOutputInput!Rule!NativeAssignmentPrefix(final)
    <2>. WITNESS RHSOutputInput!Rule!NativeAssignmentProjectedHistory(history, RHSOutputCount)
    <2>. QED BY ONLY <1>native, <1>matching, SMT
        DEF NativeCaptureObservation, ActualNativeAssignmentCaptureHistory
<1>to. \A after, destination :
    NativeAssignmentAdvanceTo(after, destination) <=>
        (RHSOutputSelected /\ final.failure = <<>> /\ destination = RHSOutputExit /\ after = final.bindings)
    <2>. TAKE after, destination
    <2>outcome. NativeAssignmentAdvanceTo(after, destination) <=>
        /\ after \in RHSOutputInput!Rule!AssignmentBindings
        /\ final.failure = <<>>
        /\ NativeCompletedAdvanceTo(final.completed, after, destination)
        BY ONLY <1>matching, <1>exists, SMT
            DEF NativeAssignmentAdvanceTo, RHSOutputInput!Rule!NativeAssignmentPrefix
    <2>writes. ASSUME final.failure = <<>>, after \in RHSOutputInput!Rule!AssignmentBindings
        PROVE NativeCompletedAdvanceTo(final.completed, after, destination) <=>
            (RHSOutputSelected /\ destination = RHSOutputExit /\ after = final.bindings)
        BY ONLY <1>type, <1>source, ActualNativeActionOperandsAndWritesNameTheAuthoredAssignmentRoles,
            (final.failure = <<>>), (after \in RHSOutputInput!Rule!AssignmentBindings),
            RHSOutputInput!Rule!SuccessfulNativeAssignmentsUseTheCompleteLastWriteFrame, SMT
            DEF NativeCompletedAdvanceTo, NormalizedNativeAction, RHSOutputSelected, final, RHSOutputCount
    <2>. QED BY ONLY <2>outcome, <2>writes, <1>typedFinal, SMT
<1>advance. ActualNativeAssignmentAdvance <=> advance
    BY ONLY <1>actual, <1>to, SMT DEF ActualNativeAssignmentAdvance,
        RHSOutputHistoryObservation, RHSOutputHistoryAdvance, final
<1>guard. NormalizedNativeAction.guards = <<RHSOutputEntry>>
    BY ONLY ActualNativeActionOperandsAndWritesNameTheAuthoredAssignmentRoles, SMT
        DEF NormalizedNativeAction, RHSOutputInput!Rule!NativeAssignmentsNameTheirOperandsAndWrites,
            RHSOutputInput!Rule!NativeAssignmentWritesNameLastTargets
<1>selected. NativeAssignmentSelected <=> RHSOutputSelected
    BY ONLY <1>guard, SMT DEF NativeAssignmentSelected, RHSOutputSelected
<1>before. [key \in RHSOutputInput!MasterFields |-> NativeAssignmentBefore[NativeFormalNames[key]]] = RHSOutputBefore
    BY ONLY RHSOutputSourceRowsAreSupportedAndMatchTheActionInventory, SMT
        DEF NativeAssignmentBefore, NativeFormalNames, RHSOutputBefore, RHSOutputKeys, RHSOutputInput!MasterFields
<1>meaning. RHSOutputInput!Rule!AssignmentPrefixMeaning(RHSOutputBefore, RHSOutputRows, history, RHSOutputCount)
    BY ONLY <1>type, <1>source, <1>finalIndex, RHSOutputInput!Rule!OrderedAssignmentHistoriesRetainTheExactFirstFailurePrefix,
        SMT DEF RHSOutputCount
<1>prefix. final.failure # <<>> =>
    /\ final.failure.before =
           RHSOutputInput!Rule!CompletedAssignmentBindings(RHSOutputBefore, RHSOutputRows, final.completed)
    /\ final.failure.site \in 1..RHSOutputCount
    BY ONLY <1>meaning, SMT DEF RHSOutputInput!Rule!AssignmentPrefixMeaning, final
<1>last. NativeAssignmentFinalPrefix = RHSOutputInput!Rule!NativeAssignmentPrefix(final)
    BY ONLY <1>exists, <1>matching, SMT DEF NativeAssignmentFinalPrefix
<1>sites. NativeAssignmentCheckedAppendSites = 1..RHSOutputCount
    BY ONLY RHSOutputSourceRowsAreSupportedAndMatchTheActionInventory, SMT
        DEF NativeAssignmentCheckedAppendSites, NativeSelectedFailureAppendSites
<1>snapshotInputs. RHSOutputInput!Rule!NativeAssignmentObservationInputs(
    RHSOutputRows, DecodedNativeAction, NativeFormalNames, "pc", RHSOutputEntry, RHSOutputExit,
    RHSOutputBefore, pc, NativeAssignmentCheckedAppendSites, history)
    BY ONLY <1>type, <1>source, <1>prefix, <1>sites, ActualNativeActionOperandsAndWritesNameTheAuthoredAssignmentRoles,
        SMT DEF RHSOutputInput!Rule!NativeAssignmentObservationInputs, final, RHSOutputCount
<1>ordered. RHSOutputInput!Rule!NativeAssignmentObservationMatches(
    RHSOutputRows, DecodedNativeAction, NativeFormalNames, "pc", RHSOutputEntry, RHSOutputExit,
    RHSOutputBefore, RHSOutputAfter, pc, pc', NativeAssignmentCheckedAppendSites, history)
    BY ONLY <1>snapshotInputs, RHSOutputUsesTheMachineIntegerDomain,
        RHSOutputInput!Rule!DecodedNativeAssignmentsUseTheCertifiedActionObservation, SMT
<1>snapshots. ActualNativeAssignmentCallbackSnapshots =
    IF RHSOutputSelected /\ final.failure = <<>>
    THEN << <<RHSOutputExit, final.bindings>> >> ELSE <<>>
    BY ONLY <1>ordered, SMT DEF RHSOutputInput!Rule!NativeAssignmentObservationMatches,
        RHSOutputInput!Rule!CertifiedAssignmentOrderedOutput, ActualNativeAssignmentCallbackSnapshots,
        RHSOutputSelected, RHSOutputCount, final
<1>returned. ActualNativeAssignmentFailureReasons =
    IF RHSOutputSelected /\ final.failure # <<>> THEN <<final.failure.payload>> ELSE <<>>
    <2>inactive. CASE ~RHSOutputSelected \/ final.failure = <<>>
        BY ONLY <2>inactive, <1>last, <1>selected, SMT
            DEF NativeAssignmentReturnedFailureBuffer, NativeAssignmentEmptyFailureBuffer,
                ActualNativeAssignmentFailureReasons, RHSOutputInput!Rule!NativeAssignmentPrefix
    <2>reached. CASE RHSOutputSelected /\ final.failure # <<>>
        <3>append. NativeAssignmentReturnedFailureBuffer =
            NativeAssignmentAppendReason(NativeAssignmentEmptyFailureBuffer, final.failure.payload)
            BY ONLY <2>reached, <1>last, <1>selected, <1>prefix, <1>sites, SMT
                DEF NativeAssignmentReturnedFailureBuffer, RHSOutputInput!Rule!NativeAssignmentPrefix
        <3>reason. /\ NativeAssignmentReturnedFailureBuffer.count = 1
                   /\ NativeAssignmentReturnedFailureBuffer.items[0] = final.failure.payload
            BY ONLY <3>append, NativeFailureAppendRetainsEarlierReasonsAndAddsTheCaughtReason, SMT
                DEF NativeAssignmentEmptyFailureBuffer
        <3>. QED BY ONLY <2>reached, <3>reason, SMT DEF ActualNativeAssignmentFailureReasons
    <2>. QED BY ONLY <2>inactive, <2>reached, SMT
<1>outputType.
    /\ ActualNativeAssignmentCallbackSnapshots \in Seq({<<RHSOutputExit, final.bindings>>})
    /\ ActualNativeAssignmentFailureReasons \in Seq(RHSOutputInput!Rule!ArithmeticFailures)
    /\ <<>> \notin RHSOutputInput!Rule!ArithmeticFailures
    <2>. DEFINE output == RHSOutputInput!Rule!DecodedNativeAssignmentOrderedOutput(
                    RHSOutputRows, DecodedNativeAction, NativeFormalNames, "pc", RHSOutputBefore, pc,
                    NativeAssignmentCheckedAppendSites)
    <2>decoded.
        /\ output = RHSOutputInput!Rule!CertifiedAssignmentOrderedOutput(final, RHSOutputSelected, RHSOutputExit)
        /\ RHSOutputInput!Rule!NativeAssignmentOrderedOutputsTyped(output, final, RHSOutputExit)
        BY ONLY <1>ordered, PTL DEF RHSOutputInput!Rule!NativeAssignmentObservationMatches,
            output, final, RHSOutputSelected, RHSOutputCount
    <2>reasons. ActualNativeAssignmentFailureReasons = output.reasons
        BY ONLY <1>returned, <2>decoded, IsaM("auto") DEF RHSOutputInput!Rule!CertifiedAssignmentOrderedOutput
    <2>. QED BY ONLY <2>decoded, <2>reasons, IsaM("auto")
        DEF output, ActualNativeAssignmentCallbackSnapshots, RHSOutputInput!Rule!NativeAssignmentOrderedOutputsTyped
<1>raw. NativeAssignmentRawFailures =
    IF RHSOutputSelected /\ final.failure # <<>> THEN
        {[label |-> RHSOutputActionLabel, actionOrdinal |-> NativeActionOrdinal, site |-> final.failure.site,
          completed |-> final.completed, payload |-> final.failure.payload, before |-> NativeAssignmentBefore]}
    ELSE {}
    BY ONLY <1>last, <1>selected, <1>returned, SMT
        DEF NativeAssignmentRawFailures, RHSOutputInput!Rule!NativeAssignmentCheckedCallback, RHSOutputInput!Rule!NativeAssignmentPrefix
<1>failures. ActualNativeAssignmentFailures = RHSOutputHistoryFailures(history)
    <2>inactive. CASE ~RHSOutputSelected \/ final.failure = <<>>
        BY ONLY <1>raw, <2>inactive, SMT DEF ActualNativeAssignmentFailures, RHSOutputHistoryFailures, final
    <2>reached. CASE RHSOutputSelected /\ final.failure # <<>>
        BY ONLY <1>raw, <1>prefix, <1>before, <2>reached, SMT
            DEF ActualNativeAssignmentFailures, NativeAssignmentFailureEvent, RHSOutputHistoryFailures, final
    <2>. QED BY ONLY <2>inactive, <2>reached, SMT
<1>callbacks. \E history :
    /\ RHSOutputSourceHistory(history)
    /\ RHSOutputHistoryObservation(history)
    /\ LET final == history[RHSOutputCount] IN
        /\ ActualNativeAssignmentCallbackSnapshots =
            IF RHSOutputSelected /\ final.failure = <<>>
            THEN << <<RHSOutputExit, final.bindings>> >>
            ELSE <<>>
        /\ ActualNativeAssignmentFailureReasons =
            IF RHSOutputSelected /\ final.failure # <<>> THEN <<final.failure.payload>> ELSE <<>>
        /\ ActualNativeAssignmentCallbackSnapshots \in Seq({<<RHSOutputExit, final.bindings>>})
        /\ ActualNativeAssignmentFailureReasons \in Seq(RHSOutputInput!Rule!ArithmeticFailures)
        /\ <<>> \notin RHSOutputInput!Rule!ArithmeticFailures
    <2>. WITNESS history
    <2>. QED BY ONLY <1>actual, <1>snapshots, <1>returned, <1>outputType DEF final
<1>. QED BY ONLY <1>advance, <1>actual, <1>failures, <1>callbacks DEF RHSOutputHistoryObservation

ArithmeticSendBefore == <<pc, RHSOutputBefore>>


LOCAL ArithmeticSendAction == ActualNativeAssignmentHandle
LOCAL ArithmeticSendProducer == NativeActionRoutes[NativeActionOrdinal + 1].visitor
LOCAL ArithmeticSendVisitor == DecodedSendReceiver(ArithmeticSendBinding, ArithmeticSendAction).visitor
LOCAL ArithmeticSendVisitorOutputs ==
    [visitor \in {ArithmeticSendProducer} |->
        [callbacks |-> ActualNativeAssignmentCallbackSnapshots,
         reasons |-> ActualNativeAssignmentFailureReasons]]
ArithmeticSendVisits == ArithmeticSendVisitorOutputs[ArithmeticSendVisitor].callbacks
LOCAL ArithmeticSendFailures == ArithmeticSendVisitorOutputs[ArithmeticSendVisitor].reasons
ArithmeticPublicSend ==
    DecodedPublicSend(ArithmeticSendBinding, ArithmeticSendBefore, ArithmeticSendAction,
                           ArithmeticSendVisits, ArithmeticSendFailures)

THEOREM TypedArithmeticSendUsesTheCertifiedActionObservation ==
    ASSUME RHSOutputStateType
    PROVE /\ ArithmeticSendBinding.checking = "none"
          /\ (advance <=> (ArithmeticPublicSend.kind = "success" /\
                  ArithmeticPublicSend.current = <<pc', RHSOutputAfter>>))
          /\ (ArithmeticPublicSend.kind = "success" => ArithmeticSendVisits = <<ArithmeticPublicSend.current>>)
          /\ \E history :
                /\ RHSOutputSourceHistory(history)
                /\ RHSOutputHistoryObservation(history)
                /\ LET final == history[RHSOutputCount]
                       sent == ArithmeticPublicSend
                   IN IF ~RHSOutputSelected
                      THEN /\ sent.kind = "disabled" /\ sent.value = "noMatchingSuccessor"
                           /\ sent.current = ArithmeticSendBefore
                      ELSE IF final.failure # <<>>
                      THEN /\ sent.kind = "evaluationFailure" /\ sent.value = final.failure.payload
                           /\ sent.current = ArithmeticSendBefore
                           /\ ArithmeticSendVisits = <<>>
                      ELSE /\ sent.kind = "success"
                           /\ sent.current = <<RHSOutputExit, final.bindings>>
                           /\ sent.value = [action |-> RHSOutputActionLabel,
                                             before |-> RHSOutputBefore, after |-> final.bindings]
PROOF
<1>route. ArithmeticSendBinding.checking = "none"
    BY ONLY ArithmeticSendBindingUsesNoChecking, PTL
<1>handle. ActualNativeAssignmentHandle = RHSOutputActionLabel
    BY ONLY CallerInputDomain, CallerInputPageBlock1AtFileOffsets,
        ActualArithmeticCandidateInvokesTheCheckedNativeVisitor, PTL
        DEF CallerInputSize
<1>name. RHSOutputActionLabel = "advance"
    BY ONLY SMT DEF RHSOutputActionLabel
<1>visit. PICK history :
    /\ RHSOutputSourceHistory(history)
    /\ RHSOutputHistoryObservation(history)
    /\ LET final == history[RHSOutputCount] IN
        /\ ActualNativeAssignmentCallbackSnapshots =
            IF RHSOutputSelected /\ final.failure = <<>>
            THEN << <<RHSOutputExit, final.bindings>> >> ELSE <<>>
        /\ ActualNativeAssignmentFailureReasons =
            IF RHSOutputSelected /\ final.failure # <<>> THEN <<final.failure.payload>> ELSE <<>>
        /\ ActualNativeAssignmentCallbackSnapshots \in Seq({<<RHSOutputExit, final.bindings>>})
        /\ ActualNativeAssignmentFailureReasons \in Seq(RHSOutputInput!Rule!ArithmeticFailures)
        /\ <<>> \notin RHSOutputInput!Rule!ArithmeticFailures
    BY ONLY RHSOutputStateType, CallerInputDomain, CallerInputPageBlock1AtFileOffsets,
        ActualNativeAndTLAAdvanceAgreeOnTypedInput, PTL
        DEF CallerInputSize
<1>. DEFINE final == history[RHSOutputCount]
            sent == ArithmeticPublicSend
<1>sendVisitors. DecodedSendRoutesMatch(ArithmeticSendBinding, NativeActionRoutes)
    BY ONLY ArithmeticSendBindingReceivers, SMT DEF DecodedSendRoutesMatch, NativeActionRoutes
<1>nativeSlot.
    /\ NativeActionOrdinal + 1 \in DOMAIN NativeActionRoutes
    /\ NativeActionRoutes[NativeActionOrdinal + 1].handle = ArithmeticSendAction
    BY ONLY <1>handle, <1>name, SMT DEF ArithmeticSendAction, NativeActionOrdinal,
        ActualNativeFailure, NativeAssignmentFailure, NativeActionRoutes
<1>physicalVisitor. ArithmeticSendVisitor = ArithmeticSendProducer
    BY ONLY <1>sendVisitors, <1>nativeSlot, DecodedSendReceiverUsesMatchedVisitor, SMT
        DEF ArithmeticSendVisitor, ArithmeticSendProducer
<1>physicalQueues.
    /\ ArithmeticSendVisits = ActualNativeAssignmentCallbackSnapshots
    /\ ArithmeticSendFailures = ActualNativeAssignmentFailureReasons
    BY ONLY <1>physicalVisitor, SMT DEF ArithmeticSendVisits, ArithmeticSendFailures, ArithmeticSendVisitorOutputs
<1>operands. DecodedSendOperands(ArithmeticSendBinding, ArithmeticSendAction)
    BY ONLY <1>handle, <1>name, ArithmeticSendBindingDecodesReceiverOperands, SMT
        DEF ArithmeticSendAction
<1>. DEFINE snapshots == {<<RHSOutputExit, final.bindings>>}
            reasons == RHSOutputInput!Rule!ArithmeticFailures
<1>sequences.
    /\ ArithmeticSendVisits \in Seq(snapshots)
    /\ ArithmeticSendFailures \in Seq(reasons)
    /\ <<>> \notin reasons
    BY ONLY <1>visit, <1>physicalQueues, SMT DEF snapshots, final, reasons
<1>interpreted. sent =
    PublicSendOutcome(ArithmeticSendBinding, ArithmeticSendBefore, ArithmeticSendAction,
                           ArithmeticSendVisits, ArithmeticSendFailures)
    BY ONLY <1>operands, <1>sequences, DecodedSendUsesTheFirstErrorOrCommitsExactlyOneCallback, SMT
        DEF sent, ArithmeticPublicSend
<1>off. ASSUME ~RHSOutputSelected
    PROVE /\ sent.kind = "disabled" /\ sent.value = "noMatchingSuccessor"
          /\ sent.current = ArithmeticSendBefore
    <2>missing. ArithmeticSendBinding.errors[ArithmeticSendBinding.selectorGuards[1].error] = "noMatchingSuccessor"
        BY ONLY ArithmeticSendBindingReportsMissingSuccessor, PTL
    <2>empty. /\ ArithmeticSendVisits = <<>> /\ ArithmeticSendFailures = <<>>
        BY ONLY ~RHSOutputSelected, <1>visit, <1>physicalQueues, IsaM("auto")
    <2>. QED BY ONLY <2>empty, <2>missing, <1>interpreted,
        PublicSendOutcomeUsesTheEmptyAndSingletonQueues, SMT
<1>overflow. ASSUME RHSOutputSelected /\ final.failure # <<>>
    PROVE /\ sent.kind = "evaluationFailure" /\ sent.value = final.failure.payload
          /\ sent.current = ArithmeticSendBefore
          /\ ArithmeticSendVisits = <<>>
    <2>queues. /\ ArithmeticSendVisits = <<>> /\ ArithmeticSendFailures = <<final.failure.payload>>
        BY ONLY (RHSOutputSelected /\ final.failure # <<>>), <1>visit, <1>physicalQueues, IsaM("auto")
            DEF final
    <2>. QED BY ONLY <2>queues, <1>interpreted, PublicSendOutcomeUsesTheEmptyAndSingletonQueues, SMT
<1>commit. ASSUME RHSOutputSelected /\ final.failure = <<>>
    PROVE /\ sent.kind = "success" /\ sent.current = <<RHSOutputExit, final.bindings>>
          /\ sent.value = [action |-> RHSOutputActionLabel,
                            before |-> RHSOutputBefore, after |-> final.bindings]
    <2>queues. /\ ArithmeticSendVisits = << <<RHSOutputExit, final.bindings>> >>
               /\ ArithmeticSendFailures = <<>>
        BY ONLY (RHSOutputSelected /\ final.failure = <<>>), <1>visit, <1>physicalQueues, IsaM("auto")
            DEF final
    <2>. DEFINE callback == <<RHSOutputExit, final.bindings>>
    <2>policy. PublicSendOutcome(ArithmeticSendBinding, ArithmeticSendBefore, ArithmeticSendAction,
                                      <<callback>>, <<>>) =
        [kind |-> "success", current |-> callback,
         value |-> [action |-> ArithmeticSendAction, before |-> ArithmeticSendBefore[2], after |-> callback[2]]]
        <3>emptyLength. Len(<<>>) = 0
            BY ONLY EmptyAndSingletonSendQueuesHaveTheirLengths, PTL
        <3>singleton. Len(<<callback>>) = 1 /\ <<callback>>[1] = callback
            BY ONLY EmptyAndSingletonSendQueuesHaveTheirLengths, IsaM("blast")
        <3>. QED BY ONLY <3>emptyLength, <3>singleton, IsaM("simp") DEF PublicSendOutcome
    <2>selected. sent =
        [kind |-> "success", current |-> callback,
         value |-> [action |-> ArithmeticSendAction, before |-> ArithmeticSendBefore[2], after |-> callback[2]]]
        BY ONLY <2>queues, <1>interpreted, <2>policy, Zenon DEF callback
    <2>. QED BY ONLY <2>selected, <1>handle, IsaM("simp") DEF callback, ArithmeticSendBefore, ArithmeticSendAction
<1>selectedOnSuccess. ASSUME ArithmeticPublicSend.kind = "success"
    PROVE RHSOutputSelected /\ final.failure = <<>>
    BY ONLY ArithmeticPublicSend.kind = "success", <1>off, <1>overflow, IsaM("auto") DEF sent
<1>step. advance <=> (ArithmeticPublicSend.kind = "success" /\
                  ArithmeticPublicSend.current = <<pc', RHSOutputAfter>>)
    <2>observed. advance <=>
        /\ RHSOutputSelected /\ final.failure = <<>>
        /\ pc' = RHSOutputExit /\ RHSOutputAfter = final.bindings
        BY ONLY <1>visit, PTL DEF final, RHSOutputHistoryObservation, RHSOutputHistoryAdvance
    <2>reached. ArithmeticPublicSend.kind = "success" <=> RHSOutputSelected /\ final.failure = <<>>
        BY ONLY <1>selectedOnSuccess, <1>commit, PTL DEF sent
    <2>. QED BY ONLY <2>observed, <2>reached, <1>commit, IsaM("auto") DEF sent
<1>commitsCallback. ASSUME ArithmeticPublicSend.kind = "success"
    PROVE ArithmeticSendVisits = <<ArithmeticPublicSend.current>>
    <2>callback. ArithmeticSendVisits = << <<RHSOutputExit, final.bindings>> >>
        BY ONLY <1>visit, <1>physicalQueues, ArithmeticPublicSend.kind = "success", <1>selectedOnSuccess, IsaM("auto") DEF final
    <2>. QED BY ONLY <2>callback, <1>commit, ArithmeticPublicSend.kind = "success", <1>selectedOnSuccess, IsaM("auto") DEF sent
<1>result. \E history :
    /\ RHSOutputSourceHistory(history)
    /\ RHSOutputHistoryObservation(history)
    /\ LET final == history[RHSOutputCount]
           sent == ArithmeticPublicSend
       IN IF ~RHSOutputSelected
          THEN /\ sent.kind = "disabled" /\ sent.value = "noMatchingSuccessor"
               /\ sent.current = ArithmeticSendBefore
          ELSE IF final.failure # <<>>
          THEN /\ sent.kind = "evaluationFailure" /\ sent.value = final.failure.payload
               /\ sent.current = ArithmeticSendBefore
               /\ ArithmeticSendVisits = <<>>
          ELSE /\ sent.kind = "success"
               /\ sent.current = <<RHSOutputExit, final.bindings>>
               /\ sent.value = [action |-> RHSOutputActionLabel,
                                 before |-> RHSOutputBefore, after |-> final.bindings]
    <2>. WITNESS history
    <2>. QED BY ONLY <1>visit, <1>off, <1>overflow, <1>commit, IsaM("auto") DEF sent, final
<1>. QED BY ONLY <1>route, <1>step, <1>commitsCallback, <1>result, PTL

THEOREM InitialArithmeticSendReportsTheCertifiedOverflow ==
    ASSUME Init
    PROVE /\ ArithmeticPublicSend.kind = "evaluationFailure"
          /\ ArithmeticPublicSend.value = <<"integerOverflow", "addition", <<RHSOutputMax, 1>>>>
          /\ ArithmeticPublicSend.current = ArithmeticSendBefore
          /\ ArithmeticSendVisits = <<>>
PROOF
<1>type. RHSOutputStateType
    BY ONLY Init, SMT DEF Init, RHSOutputStateType,
        RHSOutputBefore, RHSOutputKeys, RHSOutputMin, RHSOutputMax
<1>. DEFINE expected ==
                [site |-> 2, target |-> "count",
                 payload |-> <<"integerOverflow", "addition", <<RHSOutputMax, 1>>>>,
                 completed |-> <<RHSOutputMax>>, before |-> [count |-> RHSOutputMax]]
<1>event. RHSOutputActualFailures = {expected}
    BY ONLY Init, CallerInputDomain, CallerInputPageBlock1AtFileOffsets,
        ActualInitialEventRecordsTheExactOverflowAndPrecedingBindings, PTL
        DEF CallerInputSize, expected
<1>history. PICK history :
    /\ RHSOutputSourceHistory(history)
    /\ RHSOutputHistoryObservation(history)
    /\ LET final == history[RHSOutputCount]
           sent == ArithmeticPublicSend
       IN IF ~RHSOutputSelected
          THEN /\ sent.kind = "disabled" /\ sent.value = "noMatchingSuccessor"
               /\ sent.current = ArithmeticSendBefore
          ELSE IF final.failure # <<>>
          THEN /\ sent.kind = "evaluationFailure" /\ sent.value = final.failure.payload
               /\ sent.current = ArithmeticSendBefore
               /\ ArithmeticSendVisits = <<>>
          ELSE /\ sent.kind = "success"
               /\ sent.current = <<RHSOutputExit, final.bindings>>
               /\ sent.value = [action |-> RHSOutputActionLabel,
                                 before |-> RHSOutputBefore, after |-> final.bindings]
    BY ONLY <1>type, TypedArithmeticSendUsesTheCertifiedActionObservation, PTL
<1>. DEFINE final == history[RHSOutputCount]
            reached == RHSOutputSelected /\ final.failure # <<>>
            emitted == [site |-> final.failure.site,
                        target |-> RHSOutputRows[final.failure.site].target,
                        payload |-> final.failure.payload, completed |-> final.completed,
                        before |-> final.failure.before]
<1>failures. RHSOutputActualFailures = RHSOutputHistoryFailures(history)
    BY ONLY <1>history, PTL DEF RHSOutputHistoryObservation
<1>projection. RHSOutputHistoryFailures(history) = (IF reached THEN {emitted} ELSE {})
    BY ONLY DEF RHSOutputHistoryFailures, final, reached, emitted
<1>singleton. (IF reached THEN {emitted} ELSE {}) = {expected}
    BY ONLY <1>event, <1>failures, <1>projection, Zenon
<1>identified. reached /\ emitted.payload = expected.payload
    BY ONLY <1>singleton, ConditionalSingletonIdentifiesItsPayload, Zenon
<1>payload. final.failure.payload =
    <<"integerOverflow", "addition", <<RHSOutputMax, 1>>>>
    BY ONLY <1>identified, IsaM("simp") DEF emitted, expected
<1>sent. /\ ArithmeticPublicSend.kind = "evaluationFailure"
          /\ ArithmeticPublicSend.value = final.failure.payload
          /\ ArithmeticPublicSend.current = ArithmeticSendBefore
          /\ ArithmeticSendVisits = <<>>
    BY ONLY <1>history, <1>identified, IsaM("auto") DEF final, reached
<1>. QED BY ONLY <1>sent, <1>payload, SMT

====
