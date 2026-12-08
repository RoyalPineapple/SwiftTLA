-------------------- MODULE PendingFrameOutcomeRule --------------------
EXTENDS PendingWriteOutcomeRule

\* The source retains every existing constraint and adds the prior-state frame.
SourcePendingFrame(prior, pending, frame) ==
    SourcePendingWrite(pending, frame, prior[frame])

\* Generated merging tests compatibility, then writes the incoming frame slot.
GeneratedPendingFrame(prior, pending, frame) ==
    GeneratedPendingWrite(pending, frame, prior[frame])

THEOREM PendingFrameRuleComposes ==
    ASSUME NEW prior \in States, NEW pending \in PendingUpdates,
           NEW frame \in Vars
    PROVE /\ SourcePendingFrame(prior, pending, frame) =
                 GeneratedPendingFrame(prior, pending, frame)
          /\ SourcePendingFrame(prior, pending, frame) \in Outcomes!SingleCandidateLeft
    BY PendingWriteRuleComposes, SMT DEF SourcePendingFrame, GeneratedPendingFrame, States

THEOREM PendingFramesPreserveCompleteLabeledOutcomes ==
    ASSUME NEW prior \in States, NEW pending \in PendingUpdates,
           NEW frame \in Vars, NEW label \in ActionLabels
    PROVE /\ Outcomes!CompleteLabeledOutcome(prior, label, Materialize(prior), NoFailure,
                 SourcePendingFrame(prior, pending, frame)) =
                 SourceFrameObservation(prior, label, frame, DOMAIN pending, pending, NoFailure)
          /\ Outcomes!CompleteLabeledOutcome(prior, label, Materialize(prior), NoFailure,
                 GeneratedPendingFrame(prior, pending, frame)) =
                 TLAFrameObservation(prior, label, frame, DOMAIN pending, pending, NoFailure)
    PROOF
    <1>1. DOMAIN pending \in SUBSET Vars /\ pending \in [DOMAIN pending -> Values]
        BY PendingUpdatesHaveTypedDomains, SMT
    <1>2. SourcePendingFrame(prior, pending, frame) = GeneratedPendingFrame(prior, pending, frame)
        BY PendingFrameRuleComposes
    <1>3. SourceFrameObservation(prior, label, frame, DOMAIN pending, pending, NoFailure) =
              TLAFrameObservation(prior, label, frame, DOMAIN pending, pending, NoFailure)
        BY <1>1, FrameRulePreservesCompleteLabeledOutcomes, SMT
    <1>4. Outcomes!CompleteLabeledOutcome(prior, label, Materialize(prior), NoFailure,
              SourcePendingFrame(prior, pending, frame)) =
              SourceFrameObservation(prior, label, frame, DOMAIN pending, pending, NoFailure)
        <2>. DEFINE keys == DOMAIN pending
                    framed == [key \in keys \cup {frame} |->
                        IF key \in keys THEN pending[key] ELSE prior[frame]]
                    state == ApplyDelta(prior,keys,pending)
                    conflict == frame \in keys /\ pending[frame] # prior[frame]
        <2>typed. /\ keys \cup {frame} \in SUBSET Vars
                  /\ framed \in [keys \cup {frame} -> Values]
                  /\ state \in States
            BY ONLY <1>1,(frame \in Vars),(prior \in States),SMT DEF framed,state,keys,ApplyDelta,States
        <2>update. framed \in PendingUpdates
            <3>. SUFFICES \E domain \in SUBSET Vars : framed \in [domain -> Values]
                BY SMT DEF PendingUpdates
            <3>. USE <2>typed
            <3>. WITNESS keys \cup {frame} \in SUBSET Vars
            <3>. QED BY ONLY <2>typed
        <2>domain. DOMAIN framed = keys \cup {frame} BY DEF framed
        <2>fields. \A key \in Vars : ApplyDelta(prior, DOMAIN framed, framed)[key]=state[key]
            BY ONLY <2>domain,SMT DEF state,framed,ApplyDelta,keys
        <2>same. Materialize(prior)[framed]=state
            BY ONLY <2>fields,<2>update,SMT DEF Materialize,state,ApplyDelta
        <2>source. SourceFrameObservation(prior,label,frame,keys,pending,NoFailure) =
                       CompiledFrameObservation(prior,label,frame,keys,pending,NoFailure)
            BY ONLY <1>1,(prior \in States),(frame \in Vars),(label \in ActionLabels),
               FrameRulePreservesCompleteLabeledOutcomes,SMT DEF keys
        <2>sizes. /\ Len(<<>>) = 0 /\ Len(<<framed>>) = 1 /\ <<framed>>[1]=framed
            BY ONLY Outcomes!EmptySeq,Outcomes!SeqDef,Outcomes!LenProperties,SMT
        <2>conflicting. CASE conflict
            <3>outputs. SourcePendingFrame(prior,pending,frame)=Outcomes!EmptyOrdered
                BY ONLY <2>conflicting DEF conflict,keys,SourcePendingFrame,SourcePendingWrite
            <3>targets. {t \in States : CompiledFramedDelta(prior,t,frame,keys,pending)} = {}
                BY ONLY <2>conflicting,SMT DEF conflict,CompiledFramedDelta
            <3>seen. Outcomes!CompleteLabeledOutcome(prior,label,Materialize(prior),NoFailure,
                        SourcePendingFrame(prior,pending,frame)) = FrameObservation(prior,label,{},NoFailure)
                BY ONLY <3>outputs,<2>sizes, SMT
                    DEF Outcomes!CompleteLabeledOutcome,FrameObservation,Outcomes!EmptyOrdered
            <3>authored. CompiledFrameObservation(prior,label,frame,keys,pending,NoFailure) =
                            FrameObservation(prior,label,{},NoFailure)
                BY ONLY <3>targets DEF CompiledFrameObservation
            <3>. QED BY ONLY <3>seen,<3>authored,<2>source,IsaM("simp") DEF keys
        <2>compatible. CASE ~conflict
            <3>outputs. SourcePendingFrame(prior,pending,frame)=[updates |-> <<framed>>, failure |-> NoFailure]
                BY ONLY <2>compatible DEF keys,framed,conflict,SourcePendingFrame,SourcePendingWrite
            <3>targets. {t \in States : CompiledFramedDelta(prior,t,frame,keys,pending)} = {state}
                BY ONLY <2>compatible,<2>typed,SMT DEF conflict,CompiledFramedDelta,state
            <3>seen. Outcomes!CompleteLabeledOutcome(prior,label,Materialize(prior),NoFailure,
                        SourcePendingFrame(prior,pending,frame)) = FrameObservation(prior,label,{state},NoFailure)
                BY ONLY <3>outputs,<2>sizes,<2>same, SMT
                    DEF Outcomes!CompleteLabeledOutcome,FrameObservation
            <3>authored. CompiledFrameObservation(prior,label,frame,keys,pending,NoFailure) =
                            FrameObservation(prior,label,{state},NoFailure)
                BY ONLY <3>targets DEF CompiledFrameObservation
            <3>. QED BY ONLY <3>seen,<3>authored,<2>source,IsaM("simp") DEF keys
        <2>. QED BY ONLY <2>conflicting,<2>compatible,Zenon
    <1>. QED BY <1>2, <1>3, <1>4, SMT

THEOREM ForgettingAFrameLosesTheLaterWriteConstraint ==
    ASSUME NEW prior \in States, NEW pending \in PendingUpdates,
           NEW frame \in Vars, frame \notin DOMAIN pending,
           NEW incoming \in Values, incoming # prior[frame]
    PROVE LET recorded == SourcePendingFrame(prior, pending, frame).updates[1]
          IN /\ SourcePendingFrame(prior, pending, frame) #
                    [updates |-> <<pending>>, failure |-> NoFailure]
             /\ frame \in DOMAIN recorded /\ recorded[frame] # incoming
             /\ frame \notin DOMAIN pending
    BY SMT DEF SourcePendingFrame, SourcePendingWrite

THEOREM AcceptingAConflictingFrameChangesTheOutcome ==
    ASSUME NEW prior \in States, NEW pending \in PendingUpdates,
           NEW frame \in DOMAIN pending, pending[frame] # prior[frame]
    PROVE SourcePendingFrame(prior, pending, frame) #
              [updates |-> <<pending>>, failure |-> NoFailure]
    BY SMT DEF SourcePendingFrame, SourcePendingWrite, Outcomes!EmptyOrdered

=============================================================================
