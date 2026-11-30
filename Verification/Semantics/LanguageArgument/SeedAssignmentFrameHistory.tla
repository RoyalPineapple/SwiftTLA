----------------------- MODULE SeedAssignmentFrameHistory -----------------------
EXTENDS AtomicSchedulerFiniteBlock, DirectAssignmentFrame, NormalVerifiedAssignmentHistory

\* Bound to an actual scheduler/lowerer packet. Direct and guarded refer to
\* the frame around that call. Count is fixed by its independently authored input.
FramedRoot(packet,n,Terminal(_),Accept(_,_),Publish(_)) ==
    IF packet.guarded
    THEN GuardedAssignmentFrameReturn(packet.lowered,packet.location,n,Terminal,Accept)
    ELSE DirectAssignmentFrameReturn(packet.lowered,n,Terminal,Accept,Publish)

ActualRegisteredFrame(packet,n,Terminal(_),Accept(_,_),Publish(_)) ==
    /\ packet.guarded \in BOOLEAN
    /\ (~packet.guarded => packet.lowered.action.kind # "existsAction")
    /\ packet.action.body = FramedRoot(packet,n,Terminal,Accept,Publish)
    /\ packet.action.body # "frame normalization rejected"

THEOREM BothFrameRoutesSupplyTheFullVerifierEntry ==
    ASSUME NEW packet, NEW source, NEW n \in Nat,
           NEW Terminal(_), NEW Accept(_,_), NEW Publish(_),
           ActualRegisteredFrame(packet,n,Terminal,Accept,Publish),
           SourceFrameDefinitionPrefix(packet.lowered.action,source,n)
    PROVE \E column, start :
           /\ start \in Nat /\ SourceAssignmentEntry(packet.action.body,column,n,start)
           /\ \A i \in 1..n :
                column[i].name = source[i].name /\ column[i].value = source[i].value
PROOF
<1>direct. CASE ~packet.guarded
    <2>. DEFINE completed == DirectAssignmentFrameReturn(packet.lowered,n,Terminal,Accept,Publish)
    <2>return. /\ packet.lowered.action.kind # "existsAction"
               /\ packet.action.body=completed /\ completed # "frame normalization rejected"
        BY ONLY <1>direct,ActualRegisteredFrame(packet,n,Terminal,Accept,Publish),SMT
            DEF completed,ActualRegisteredFrame,FramedRoot
    <2>col. PICK column :
          /\ SourceAssignmentEntry(packet.action.body,column,n,0)
          /\ \A i \in 1..n : column[i].name=source[i].name /\ column[i].value=source[i].value
        BY ONLY <2>return,(n \in Nat),SourceFrameDefinitionPrefix(packet.lowered.action,source,n),
            TheReturnedDirectBlockRetainsItsEntireDefinitionColumn,IsaM("blast"),SMT DEF completed
    <2>. WITNESS column,0
    <2>. QED BY ONLY <2>col,SMT
<1>guarded. CASE packet.guarded
    <2>. DEFINE completed == GuardedAssignmentFrameReturn(packet.lowered,packet.location,n,Terminal,Accept)
    <2>return. /\ packet.action.body=completed /\ completed # "frame normalization rejected"
        BY ONLY <1>guarded,ActualRegisteredFrame(packet,n,Terminal,Accept,Publish),SMT
            DEF completed,ActualRegisteredFrame,FramedRoot
    <2>col. PICK column,start :
          /\ start \in Nat
          /\ IF n=0 THEN start=0 /\ SourceFrameDefinitionPrefix(packet.action.body,column,n)
               ELSE /\ start=2 /\ packet.action.body.kind="and" /\ packet.action.body.left.kind="guard"
                    /\ SourceFrameDefinitionPrefix(packet.action.body.right,column,n)
          /\ \A i \in 1..n : column[i].name=source[i].name /\ column[i].value=source[i].value
        BY ONLY <2>return,(n \in Nat),SourceFrameDefinitionPrefix(packet.lowered.action,source,n),
            TheReturnedGuardedBlockRetainsItsEntireDefinitionColumn,IsaM("blast"),SMT DEF completed
    <2>empty. CASE n=0
        <3>. WITNESS column,start
        <3>. QED BY ONLY <2>empty,<2>col,SMT DEF SourceAssignmentEntry,CompiledFrameEntryPrefix,
            CompiledFrameEntryBody,CompiledFrameDefinitionColumn,SourceFrameDefinitionPrefix
    <2>nonempty. CASE n#0
        <3>. WITNESS column,start
        <3>. QED BY ONLY <2>nonempty,<2>col,SMT DEF SourceAssignmentEntry,CompiledFrameEntryPrefix,
            CompiledFrameEntryBody,CompiledFrameDefinitionColumn,SourceFrameDefinitionPrefix
    <2>. QED BY ONLY <2>empty,<2>nonempty,PTL
<1>. QED BY ONLY <1>direct,<1>guarded,PTL

\* The proof packet must identify the same scheduler return, action and
\* verified row objects at the actual lowering/verification call sites.
PacketUsesScheduledRows(packet,statements,allocator,shapes,before) ==
    \A trace,history :
      ScheduledRowsHaveCompleteOutcome(SchedulerEntryFor(statements,allocator),shapes,before,trace,history)
      /\ ScheduleAtomicBody(statements,allocator)=trace.bodies[1]
      => packet.check.rows=trace.rows

THEOREM TheAuthoredWidthAndBothFramesSupplyTheComparedBlockParent ==
    ASSUME NEW statements, NEW allocator, NEW shapes, NEW before \in AssignmentBindings,
           NEW Less(_,_), NEW packet, NEW Terminal(_), NEW Accept(_,_), NEW Publish(_),
           SchedulerBlockEntryReady(SchedulerEntryFor(statements,allocator),shapes),
           packet.lowered.action=StandaloneBlockAction(statements,allocator,Less),
           ActualRegisteredFrame(packet,Len(statements),Terminal,Accept,Publish),
           PacketUsesScheduledRows(packet,statements,allocator,shapes,before),
           ComparedAssignmentOutputChecks(packet.check,before),
           ActualReturnedCompiledAction(packet.action,packet.targetIDs,packet.walk,packet.walkSteps,packet.returned),
           ActualVerifierNormalReturn(packet.returned.body,packet.second,packet.parameters,packet.steps,
               packet.comparison,packet.observations,packet.check.definitions)
    PROVE \E trace,history,column,start :
        /\ ScheduledRowsHaveCompleteOutcome(SchedulerEntryFor(statements,allocator),shapes,before,trace,history)
        /\ Len(packet.check.rows)=Len(statements) /\ packet.check.rows=trace.rows
        /\ SourceAssignmentEntry(packet.action.body,column,Len(statements),start)
        /\ \A i \in 1..Len(statements) :
              column[i].name=trace.rows[i].binding /\ column[i].value=trace.rows[i].substitutedRhs
        /\ ComparedBlockHistories(packet.check,before,packet.comparison,start)
PROOF
<1>run. PICK trace,history :
     /\ ScheduledRowsHaveCompleteOutcome(SchedulerEntryFor(statements,allocator),shapes,before,trace,history)
     /\ ScheduleAtomicBody(statements,allocator)=trace.bodies[1]
     /\ LET a == ActionsForReturnedLets(trace,Less)
        IN /\ StandaloneBlockAction(statements,allocator,Less)=a[1]
           /\ ActualActionDefinesMatchTheScheduledLets(trace,a)
           /\ \A i \in DOMAIN trace.rows :
                /\ a[i].name=trace.rows[i].binding /\ a[i].value=trace.rows[i].substitutedRhs
                /\ a[i].body=a[i+1]
    BY ONLY (before \in AssignmentBindings),SchedulerBlockEntryReady(SchedulerEntryFor(statements,allocator),shapes),
        ActualReturnedBlockSuppliesTheCompleteAssignmentOutcome
<1>. DEFINE n == Len(statements)
            a == ActionsForReturnedLets(trace,Less)
<1>width. /\ n \in Nat /\ DOMAIN trace.rows=1..n /\ Len(trace.rows)=n /\ packet.check.rows=trace.rows
    <2>scheduler. SupportedAssignmentList(trace.rows) /\ Len(trace.rows)=n
        BY ONLY <1>run,SMT DEF n,ScheduledRowsHaveCompleteOutcome,SchedulerEntryFor,SchedulerBlockEntry
    <2>bound. packet.check.rows=trace.rows
        BY ONLY <1>run,PacketUsesScheduledRows(packet,statements,allocator,shapes,before),
            IsaM("blast"),SMT DEF PacketUsesScheduledRows
    <2>. QED BY ONLY <2>scheduler,<2>bound,SMT DEF SupportedAssignmentList
<1>spine. SourceFrameDefinitionPrefix(packet.lowered.action,a,n)
    <2>indexed. /\ a[1]=packet.lowered.action /\ ActualActionDefinesMatchTheScheduledLets(trace,a)
               /\ \A i \in DOMAIN trace.rows : a[i].body=a[i+1]
        BY ONLY <1>run,(packet.lowered.action=StandaloneBlockAction(statements,allocator,Less)),SMT DEF a
    <2>shape. DOMAIN a=1..(n+1)
        BY ONLY <1>width,<2>indexed,SMT DEF ActualActionDefinesMatchTheScheduledLets
    <2>. QED BY ONLY <1>width,<2>indexed,<2>shape,SMT
        DEF SourceFrameDefinitionPrefix,ActualActionDefinesMatchTheScheduledLets
<1>frame. PICK column,start : /\ start \in Nat /\ SourceAssignmentEntry(packet.action.body,column,n,start)
      /\ \A i \in 1..n : column[i].name=a[i].name /\ column[i].value=a[i].value
    BY ONLY <1>spine,<1>width,ActualRegisteredFrame(packet,Len(statements),Terminal,Accept,Publish),
        BothFrameRoutesSupplyTheFullVerifierEntry,IsaM("blast"),SMT DEF n
<1>consumer. ComparedBlockHistories(packet.check,before,packet.comparison,start)
    BY ONLY <1>frame,<1>width,(before \in AssignmentBindings),ComparedAssignmentOutputChecks(packet.check,before),
        ActualReturnedCompiledAction(packet.action,packet.targetIDs,packet.walk,packet.walkSteps,packet.returned),
        ActualVerifierNormalReturn(packet.returned.body,packet.second,packet.parameters,packet.steps,
            packet.comparison,packet.observations,packet.check.definitions),
        TheActualComparedBlockSuppliesBothCertifiedHistories
<1>. WITNESS trace,history,column,start
<1>. QED BY ONLY <1>run,<1>width,<1>frame,<1>consumer,SMT DEF a,n
=============================================================================
