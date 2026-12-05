------------------------ MODULE PublicSendSelection ------------------------
EXTENDS NativePublicSendFlowRule
LOCAL INSTANCE NaturalsInduction


Targets(xs) == Range(xs)
Prefix(xs,n) == {xs[i] : i \in 1..n}
None == [kind |-> "none"]
One(s) == [kind |-> "one", state |-> s]
Many == [kind |-> "many"]
Class(states) ==
    IF states={} THEN None
    ELSE LET s == CHOOSE x \in states : TRUE
         IN IF states={s} THEN One(s) ELSE Many
Record(old,s) == IF old.kind="none" THEN One(s) ELSE Many

Reply(before,selection,errors) ==
    IF Len(errors)>0 THEN [kind |-> "failure",event |-> errors[1],state |-> before]
    ELSE CASE selection.kind="none" -> [kind |-> "noMatchingSuccessor",state |-> before]
           [] selection.kind="one" -> [kind |-> "success",state |-> selection.state]
           [] selection.kind="many" -> [kind |-> "ambiguousAction",state |-> before]

CallbackChoice(q) ==
    IF Len(q)=0 THEN None ELSE IF Len(q)=1 THEN One(q[1]) ELSE Many

THEOREM RecordingAnAppendedCallbackPreservesChoice ==
    ASSUME NEW states, NEW q \in Seq(states), NEW s \in states
    PROVE CallbackChoice(Append(q,s))=Record(CallbackChoice(q),s)
PROOF
<1>len. /\ Len(q) \in Nat /\ Len(Append(q,s))=Len(q)+1
    BY ONLY (q \in Seq(states)),(s \in states),LenProperties,AppendProperties,SMT
<1>zero. CASE Len(q)=0
    <2>item. Append(q,s)[1]=s
        BY ONLY (q \in Seq(states)),(s \in states),<1>zero,AppendProperties,SMT
    <2>. QED BY ONLY <1>zero,<1>len,<2>item,SMT DEF CallbackChoice,Record,None
<1>some. CASE Len(q)#0
    BY ONLY <1>some,<1>len,SMT DEF Record,CallbackChoice,One,Many
<1>. QED BY ONLY <1>zero,<1>some,SMT

THEOREM SingletonSelectsItsMember ==
    ASSUME NEW s PROVE Class({s})=One(s)
PROOF
<1>pick. (CHOOSE x \in {s} : TRUE)=s BY SMT
<1>. QED BY ONLY <1>pick,SMT DEF Class

THEOREM AddingANewSnapshotRecordsOneCallback ==
    ASSUME NEW states, NEW s, s \notin states
    PROVE Record(Class(states),s)=Class(states \cup {s})
PROOF
<1>empty. CASE states={}
    BY ONLY <1>empty,SingletonSelectsItsMember,SMT DEF Class,Record,None
<1>nonempty. CASE states#{}
    <2>witness. PICK x \in states : TRUE BY ONLY <1>nonempty,Zenon
    <2>distinct. /\ x#s /\ x \in states \cup {s} /\ s \in states \cup {s}
        BY ONLY <2>witness,(s \notin states),SMT
    <2>plural. Class(states \cup {s})=Many
        BY ONLY <2>distinct,SMT DEF Class
    <2>prior. Class(states).kind#"none"
        BY ONLY <1>nonempty,SMT DEF Class,One,Many
    <2>. QED BY ONLY <2>plural,<2>prior DEF Record
<1>. QED BY ONLY <1>empty,<1>nonempty,SMT

\* history has one row per candidate, including repeats. emitted is the Swift
\* snapshot array after contains/append. selection is the recorder after visit.
DeliverySteps(xs,history) ==
    /\ history[0].emitted = <<>> /\ history[0].selection=None
    /\ \A i \in 1..Len(xs) :
          LET prev == history[i-1]
              fresh == xs[i] \notin Targets(prev.emitted)
          IN /\ history[i].retained=fresh
             /\ history[i].emitted=(IF fresh THEN Append(prev.emitted,xs[i]) ELSE prev.emitted)
             /\ history[i].selection=(IF fresh THEN Record(prev.selection,xs[i]) ELSE prev.selection)

THEOREM EachFirstSnapshotReachesSendOnce ==
    ASSUME NEW states, NEW xs \in Seq(states), NEW h, DeliverySteps(xs,h)
    PROVE /\ h[Len(xs)].selection=Class(Targets(xs))
          /\ CallbackChoice(h[Len(xs)].emitted)=h[Len(xs)].selection
          /\ h[Len(xs)].emitted \in Seq(states)
          /\ \A i \in 1..Len(xs) : h[i].retained=(xs[i] \notin Prefix(xs,i-1))
PROOF
<1>. DEFINE P(k) == k <= Len(xs) =>
              /\ h[k].emitted \in Seq(states) /\ Targets(h[k].emitted)=Prefix(xs,k)
              /\ h[k].selection=Class(Prefix(xs,k)) /\ CallbackChoice(h[k].emitted)=h[k].selection
<1>base. P(0)
    <2>initial. /\ h[0].emitted = <<>> /\ h[0].selection=None
        BY ONLY DeliverySteps(xs,h) DEF DeliverySteps
    <2>empty. /\ <<>> \in Seq(states) /\ Len(<<>>)=0 BY ONLY EmptySeq,IsaM("blast")
    <2>sets. /\ Targets(<<>>)={} /\ Prefix(xs,0)={}
        BY ONLY IsaM("simp"),SMT DEF Targets,Range,Prefix
    <2>. QED BY ONLY <2>initial,<2>empty,<2>sets,SMT DEF P,Class,CallbackChoice
<1>step. \A k \in Nat : P(k) => P(k+1)
    <2>. TAKE k \in Nat
    <2>. SUFFICES ASSUME P(k), k+1<=Len(xs) PROVE
        /\ h[k+1].emitted \in Seq(states) /\ Targets(h[k+1].emitted)=Prefix(xs,k+1)
        /\ h[k+1].selection=Class(Prefix(xs,k+1))
        /\ CallbackChoice(h[k+1].emitted)=h[k+1].selection
        BY DEF P
    <2>index. /\ k+1 \in 1..Len(xs) /\ k<=Len(xs) /\ (k+1)-1=k
        BY ONLY (k \in Nat),(k+1<=Len(xs)),SMT
    <2>prior. /\ h[k].emitted \in Seq(states) /\ Targets(h[k].emitted)=Prefix(xs,k)
              /\ h[k].selection=Class(Prefix(xs,k)) /\ CallbackChoice(h[k].emitted)=h[k].selection
        BY ONLY <2>index,P(k) DEF P
    <2>value. xs[k+1] \in states BY ONLY (xs \in Seq(states)),<2>index,SeqDef,LenProperties,SMT
    <2>prefix. Prefix(xs,k+1)=Prefix(xs,k) \cup {xs[k+1]}
        BY ONLY (k \in Nat),SetExtensionality,SMT DEF Prefix
    <2>new. CASE xs[k+1] \notin Prefix(xs,k)
        <3>append. /\ h[k+1].emitted=Append(h[k].emitted,xs[k+1])
                   /\ h[k+1].selection=Record(h[k].selection,xs[k+1])
            BY ONLY DeliverySteps(xs,h),<2>prior,<2>index,<2>new,SMT DEF DeliverySteps
        <3>members. /\ Append(h[k].emitted,xs[k+1]) \in Seq(states)
                    /\ Targets(Append(h[k].emitted,xs[k+1]))=Targets(h[k].emitted) \cup {xs[k+1]}
            BY ONLY <2>prior,<2>value,AppendProperties,IsaM("blast") DEF Targets
        <3>. QED BY ONLY <3>append,<3>members,<2>prior,<2>new,<2>prefix,<2>value,RecordingAnAppendedCallbackPreservesChoice,AddingANewSnapshotRecordsOneCallback,SMT
    <2>repeat. CASE xs[k+1] \in Prefix(xs,k)
        <3>seen. xs[k+1] \in Targets(h[k].emitted)
            BY ONLY <2>repeat,<2>prior,IsaM("simp")
        <3>unchanged. /\ h[k+1].emitted=h[k].emitted /\ h[k+1].selection=h[k].selection
            BY ONLY <3>seen,<2>index,DeliverySteps(xs,h),SMT DEF DeliverySteps
        <3>members. Prefix(xs,k+1)=Prefix(xs,k)
            BY ONLY <2>repeat,<2>prefix,SetExtensionality,SMT
        <3>. QED BY ONLY <3>unchanged,<3>members,<2>prior,IsaM("simp")
    <2>. QED BY ONLY <2>new,<2>repeat,SMT
<1>all. \A k \in Nat : P(k) BY ONLY <1>base,<1>step,NatInduction
<1>length. /\ Len(xs) \in Nat /\ DOMAIN xs=1..Len(xs)
    BY ONLY (xs \in Seq(states)),SeqDef,LenProperties,SMT
<1>last. h[Len(xs)].selection=Class(Targets(xs))
    BY ONLY <1>length,<1>all,SMT DEF P,Prefix,Targets,Range
<1>flags. \A i \in 1..Len(xs) : h[i].retained=(xs[i] \notin Prefix(xs,i-1))
    BY ONLY <1>length,<1>all,DeliverySteps(xs,h),SMT DEF P,DeliverySteps
<1>physical. /\ CallbackChoice(h[Len(xs)].emitted)=h[Len(xs)].selection
               /\ h[Len(xs)].emitted \in Seq(states)
    BY ONLY <1>length,<1>all,SMT DEF P
<1>. QED BY ONLY <1>last,<1>physical,<1>flags

Image(states,View(_)) == {View(s) : s \in states}
MapSelection(c,View(_)) == IF c.kind="one" THEN One(View(c.state)) ELSE c

THEOREM FullSnapshotProjectionPreservesSelection ==
    ASSUME NEW states, NEW View(_), \A s,t \in states : View(s)=View(t) => s=t
    PROVE MapSelection(Class(states),View)=Class(Image(states,View))
PROOF
<1>empty. CASE states={}
    BY ONLY <1>empty,SMT DEF Class,MapSelection,None,Image
<1>nonempty. CASE states#{}
    <2>pick. PICK s \in states : TRUE BY ONLY <1>nonempty,Zenon
    <2>single. CASE states={s}
        <3>image. Image(states,View)={View(s)} BY ONLY <2>single,SetExtensionality,SMT DEF Image
        <3>. QED BY ONLY <2>single,<3>image,SingletonSelectsItsMember,SMT DEF MapSelection,One
    <2>multiple. CASE states#{s}
        <3>other. PICK t \in states : t#s BY ONLY <2>multiple,<2>pick,SetExtensionality,Zenon
        <3>images. /\ View(s)#View(t) /\ View(s) \in Image(states,View) /\ View(t) \in Image(states,View)
            BY ONLY <2>pick,<3>other,(\A s,t \in states : View(s)=View(t) => s=t),SMT DEF Image
        <3>many. /\ Class(states)=Many /\ Class(Image(states,View))=Many
            BY ONLY <2>pick,<3>other,<3>images,SMT DEF Class
        <3>. QED BY ONLY <3>many,SMT DEF MapSelection,Many
    <2>. QED BY ONLY <2>single,<2>multiple,PTL
<1>. QED BY ONLY <1>empty,<1>nonempty,PTL

\* The decoded Swift call supplies the error or the final execution snapshot.
\* A failed invocation observes its returned error and its unchanged machine.
ObserveReply(out,View(_)) ==
    CASE out.kind="success" -> [kind |-> "success",state |-> View(out.current)]
      [] out.kind="evaluationFailure" -> [kind |-> "failure",event |-> out.value,state |-> View(out.current)]
      [] OTHER -> [kind |-> out.value,state |-> View(out.current)]

ReturnedVisits(run) == run.history[Len(run.candidates)].emitted

DecodedInvocation(run,before,errors,reply,View(_)) ==
    LET plan == run.plan
    IN /\ DecodedSendOperands(plan,run.action)
       /\ plan.errors[plan.selectorGuards[1].error]="noMatchingSuccessor"
       /\ plan.errors[plan.selectorGuards[2].error]="ambiguousAction"
       /\ errors \in Seq(Targets(errors)) /\ <<>> \notin Targets(errors)
       /\ View(run.prior)=before
       /\ reply=ObserveReply(DecodedPublicSend(plan,run.prior,run.action,ReturnedVisits(run),errors),View)

THEOREM TheDecodedCallSelectsFromTheDeliveredCallbacks ==
    ASSUME NEW run, NEW before, NEW errors, NEW reply, NEW View(_),
           run.candidates \in Seq(Targets(run.candidates)), DeliverySteps(run.candidates,run.history),
           DecodedInvocation(run,before,errors,reply,View)
    PROVE reply=Reply(before,MapSelection(run.history[Len(run.candidates)].selection,View),errors)
PROOF
<1>. DEFINE plan == run.plan
            q == ReturnedVisits(run)
            selection == run.history[Len(run.candidates)].selection
            out == PublicSendOutcome(plan,run.prior,run.action,q,errors)
<1>visits. /\ q \in Seq(Targets(run.candidates)) /\ CallbackChoice(q)=selection
    BY ONLY (run.candidates \in Seq(Targets(run.candidates))),DeliverySteps(run.candidates,run.history),
            EachFirstSnapshotReachesSendOnce,IsaM("blast") DEF q,selection,ReturnedVisits
<1>decoded. DecodedPublicSend(plan,run.prior,run.action,q,errors)=out
    BY ONLY DecodedInvocation(run,before,errors,reply,View),<1>visits,
            DecodedSendUsesTheFirstErrorOrCommitsExactlyOneCallback,IsaM("blast")
       DEF DecodedInvocation,plan,out,q
<1>observed. /\ reply=ObserveReply(out,View) /\ View(run.prior)=before
             /\ plan.errors[plan.selectorGuards[1].error]="noMatchingSuccessor"
             /\ plan.errors[plan.selectorGuards[2].error]="ambiguousAction"
    BY ONLY DecodedInvocation(run,before,errors,reply,View),<1>decoded,SMT DEF DecodedInvocation,plan,q
<1>length. Len(errors) \in Nat
    BY ONLY DecodedInvocation(run,before,errors,reply,View),LenProperties,SMT DEF DecodedInvocation
<1>failed. CASE Len(errors)#0
    BY ONLY <1>failed,<1>observed,<1>length,SMT DEF out,PublicSendOutcome,ObserveReply,Reply
<1>empty. CASE Len(errors)=0 /\ Len(q)=0
    BY ONLY <1>empty,<1>observed,<1>visits,SMT DEF out,PublicSendOutcome,ObserveReply,Reply,CallbackChoice,MapSelection,None
<1>one. CASE Len(errors)=0 /\ Len(q)=1
    BY ONLY <1>one,<1>observed,<1>visits,SMT DEF out,PublicSendOutcome,ObserveReply,Reply,CallbackChoice,MapSelection,One
<1>many. CASE Len(errors)=0 /\ Len(q)#0 /\ Len(q)#1
    BY ONLY <1>many,<1>observed,<1>visits,SMT DEF out,PublicSendOutcome,ObserveReply,Reply,CallbackChoice,MapSelection,Many
<1>. QED BY ONLY <1>failed,<1>empty,<1>one,<1>many,PTL

AuthoredTargets(xs) == {xs[i].state : i \in DOMAIN xs}
MatchingOccurrences(xs,run,View(_),perm) ==
    /\ perm \in [DOMAIN run.candidates -> DOMAIN xs]
    /\ {perm[i] : i \in DOMAIN run.candidates}=DOMAIN xs
    /\ \A i,j \in DOMAIN run.candidates : perm[i]=perm[j] => i=j
    /\ \A i \in DOMAIN run.candidates :
         /\ xs[perm[i]].state=View(run.candidates[i])
         /\ xs[perm[i]].arm=run.origins[i]

\* Each field refers to this visitor invocation. The complete-snapshot
\* projection must reflect equality even when public field projections agree.
VisitorOperations(xs,run,View(_)) ==
    /\ xs \in Seq(Targets(xs)) /\ run.candidates \in Seq(Targets(run.candidates))
    /\ DeliverySteps(run.candidates,run.history)
    /\ \A s,t \in Targets(run.candidates) : View(s)=View(t) => s=t
    /\ \E perm : MatchingOccurrences(xs,run,View,perm)
    /\ run.recording => run.report =
          [i \in DOMAIN run.candidates |-> [arm |-> run.origins[i],retained |-> run.history[i].retained]]

PublicObservation(xs,run,View(_)) ==
    /\ Image(Targets(run.candidates),View)=AuthoredTargets(xs)
    /\ MapSelection(run.history[Len(run.candidates)].selection,View)=Class(AuthoredTargets(xs))
    /\ run.recording => \E perm :
         /\ MatchingOccurrences(xs,run,View,perm)
         /\ run.report = [i \in DOMAIN run.candidates |->
              [arm |-> xs[perm[i]].arm, retained |-> run.candidates[i] \notin Prefix(run.candidates,i-1)]]

THEOREM TheDeliveredSelectionAndReportUseTheSameOccurrences ==
    ASSUME NEW xs, NEW run, NEW View(_), VisitorOperations(xs,run,View)
    PROVE PublicObservation(xs,run,View)
PROOF
<1>. DEFINE raw == run.candidates
            h == run.history
<1>sequence. raw \in Seq(Targets(raw))
    BY ONLY VisitorOperations(xs,run,View) DEF VisitorOperations,raw
<1>visit. /\ h[Len(raw)].selection=Class(Targets(raw))
          /\ \A i \in 1..Len(raw) : h[i].retained=(raw[i] \notin Prefix(raw,i-1))
    BY ONLY <1>sequence,VisitorOperations(xs,run,View),EachFirstSnapshotReachesSendOnce,IsaM("blast")
        DEF VisitorOperations,h,raw
<1>paired. PICK perm : MatchingOccurrences(xs,run,View,perm)
    BY ONLY VisitorOperations(xs,run,View) DEF VisitorOperations
<1>image. Image(Targets(raw),View)=AuthoredTargets(xs)
    BY ONLY <1>paired,SetExtensionality,Zenon DEF MatchingOccurrences,Image,Targets,Range,AuthoredTargets,raw
<1>injective. \A s,t \in Targets(raw) : View(s)=View(t) => s=t
    BY ONLY VisitorOperations(xs,run,View) DEF VisitorOperations,raw
<1>class. MapSelection(Class(Targets(raw)),View)=Class(Image(Targets(raw),View))
    BY ONLY <1>injective,FullSnapshotProjectionPreservesSelection,IsaM("blast")
<1>flags. run.recording => run.report =
    [i \in DOMAIN raw |-> [arm |-> xs[perm[i]].arm, retained |-> raw[i] \notin Prefix(raw,i-1)]]
    BY ONLY <1>sequence,<1>paired,<1>visit,VisitorOperations(xs,run,View),SeqDef,LenProperties,SMT
        DEF VisitorOperations,MatchingOccurrences,raw,h
<1>. QED BY ONLY <1>visit,<1>image,<1>class,<1>flags,<1>paired,Zenon DEF PublicObservation,raw,h

\* send starts without a reporting context. A separate observer explicitly
\* requests a report for the same action and complete starting snapshot.
InvocationOperations(xs,runs,View(_)) ==
    /\ runs["report"].recording
    /\ \A mode \in {"send","report"} : VisitorOperations(xs,runs[mode],View)

InvocationObservations(xs,runs,View(_)) ==
    /\ runs["report"].recording
    /\ \A mode \in {"send","report"} : PublicObservation(xs,runs[mode],View)

THEOREM SendAndTheReportingVisitorUseTheSameAuthoredOutcomes ==
    ASSUME NEW xs, NEW runs, NEW View(_), InvocationOperations(xs,runs,View)
    PROVE InvocationObservations(xs,runs,View)
PROOF
<1>reporting. runs["report"].recording BY ONLY InvocationOperations(xs,runs,View) DEF InvocationOperations
<1>calls. ASSUME NEW mode \in {"send","report"} PROVE PublicObservation(xs,runs[mode],View)
    <2>steps. VisitorOperations(xs,runs[mode],View)
        BY ONLY InvocationOperations(xs,runs,View),(mode \in {"send","report"}) DEF InvocationOperations
    <2>. QED BY ONLY <2>steps,TheDeliveredSelectionAndReportUseTheSameOccurrences,IsaM("blast")
<1>. QED BY ONLY <1>reporting,<1>calls DEF InvocationObservations

THEOREM DuplicateArmsCommitOnceAndDistinctSnapshotsAreAmbiguous ==
    ASSUME NEW before, NEW s, NEW t, s#t
    PROVE /\ Reply(before,Class(Targets(<<s,s>>)),<<>>)=[kind |-> "success",state |-> s]
          /\ Reply(before,Class(Targets(<<s,t>>)),<<>>)=[kind |-> "ambiguousAction",state |-> before]
PROOF
<1>same. Targets(<<s,s>>)={s} BY SMT DEF Targets,Range
<1>different. /\ s \in Targets(<<s,t>>) /\ t \in Targets(<<s,t>>)
    BY SMT DEF Targets,Range
<1>many. Class(Targets(<<s,t>>))=Many BY ONLY <1>different,(s#t),SMT DEF Class
<1>. QED BY ONLY <1>same,<1>many,SingletonSelectsItsMember,SMT DEF Reply,One,Many

=============================================================================
