---------------------- MODULE ActionControlPreservation ----------------------
EXTENDS ActionTreeOutcomeComposition, Sequences

\* Source operators take the authored program and context. Runtime observations come from the returned machine or configured module.

CONSTANTS Programs, CompileMachine(_, _), AuthoredStates(_), RuntimeStates(_, _),
          StateView(_, _, _), Invocations(_, _), AuthoredOwner(_, _),
          Catalog(_, _), Candidates(_, _, _), SelectedIndex(_, _, _, _),
          ProducedBody(_, _, _), SiteQuery(_, _, _), EntryQuery(_, _, _),
          Queries(_), Children(_, _), QueryRank(_, _), Constructor(_, _),
          SourceAction(_, _), BodyOutcome(_, _, _, _), InterpretNode(_, _, _),
          RuntimeObservation(_, _, _, _)

MachineRoutes == {"ir", "swiftPublicDispatch", "swiftCheckerVisitor", "configuredTLA"}

\* Canonical observations use a set of successful continuations and a
\* sequence of reached model failures. A success ALWAYS carries its own
\* updated frame. In a final visitor result each continuation instead carries
\* the canonical full target state. An invocation includes label and arguments.
ActionObservation(successes,errors) == [successors |-> successes, failures |-> errors]
DisabledAction == ActionObservation({},<<>>)
SucceededWith(next) == ActionObservation({next},<<>>)
FailedAt(site,payload,before) ==
    ActionObservation({},<<[site |-> site, payload |-> payload, before |-> before]>>)
AlternativeResult(l,r) ==
    ActionObservation(l.successors \cup r.successors,l.failures \o r.failures)
GuardResult(test,frame) ==
    IF test.kind = "error" THEN FailedAt(test.site,test.payload,frame.writes)
    ELSE IF test.value THEN SucceededWith(frame) ELSE DisabledAction
ConditionalResult(test,frame,arms) ==
    IF test.kind = "error" THEN FailedAt(test.site,test.payload,frame.writes)
    ELSE arms[test.value]

\* The source commit uses data from the successful branch and only the last
\* write for a target. The error prefix retains EVERY successful occurrence.
WrittenRoots(writes) == {writes[i].root : i \in DOMAIN writes}
LastValue(writes,root) ==
    LET j == CHOOSE i \in DOMAIN writes :
                writes[i].root = root /\
                (\A k \in DOMAIN writes : writes[k].root = root => k <= i)
    IN writes[j].value
ReadBeforeWrite(entry,writes,root) ==
    IF root \in WrittenRoots(writes) THEN LastValue(writes,root) ELSE entry[root]
CommitWrites(entry,writes) ==
    [root \in DOMAIN entry |-> ReadBeforeWrite(entry,writes,root)]
AssignmentResult(frame,site,root,rhs) ==
    IF rhs.kind = "error" THEN FailedAt(rhs.site,rhs.payload,frame.writes)
    ELSE SucceededWith([frame EXCEPT !.writes =
            Append(@,[site |-> site,root |-> root,value |-> rhs.value])])

THEOREM FailedAssignmentPreservesEveryPrecedingWrite ==
    ASSUME NEW frame, NEW site, NEW root, NEW rhs, rhs.kind = "error"
    PROVE /\ AssignmentResult(frame,site,root,rhs).successors = {}
          /\ AssignmentResult(frame,site,root,rhs).failures =
               <<[site |-> rhs.site,payload |-> rhs.payload,before |-> frame.writes]>>
    BY DEF AssignmentResult, FailedAt, ActionObservation

THEOREM ASecondAlternativeRetainsItsFailuresAfterTheFirst ==
    ASSUME NEW l, NEW r, l.failures \in Seq(FailureValues), r.failures \in Seq(FailureValues),
           NoFailure \notin FailureValues
    PROVE /\ AlternativeResult(l,r).successors = l.successors \cup r.successors
          /\ \A j \in 1..Len(r.failures) :
                AlternativeResult(l,r).failures[Len(l.failures)+j] = r.failures[j]
    BY ActionAlternativeHistoryRetainsEveryOccurrenceAndItsFirstFailure
       DEF AlternativeResult, ActionObservation, ActionAlternativeFailureHistory

\* A sequential continuation is run on each successful occurrence, even if
\* its final state equals a sibling's. Use the ordered branch occurrences at
\* this boundary, before projecting successors to a set. Each stream element
\* is [kind |-> "ok",frame |-> ...] or [kind |-> "error",event |-> ...].
ResumeBranches(stream, suffix) ==
    LET resumed[i \in 1..(Len(stream)+1)] ==
            IF i > Len(stream) THEN <<>>
            ELSE (IF stream[i].kind = "error" THEN <<stream[i]>>
                  ELSE suffix[stream[i].frame]) \o resumed[i+1]
    IN resumed[1]

\* Each write contains the root value after its nested updates. Call and return operate on one process’s control record.
CallControl(ctrl,callee,calleeLocals,resume) ==
    [ctrl EXCEPT !.pc = callee, !.locals = calleeLocals,
                 !.stack = Append(@,[pc |-> resume,locals |-> ctrl.locals])]
ReturnControl(ctrl) ==
    LET n == Len(ctrl.stack)
        saved == ctrl.stack[n]
    IN [ctrl EXCEPT !.pc = saved.pc, !.locals = saved.locals,
                    !.stack = SubSeq(@,1,n-1)]
ProjectedStack(physical,FrameView(_)) ==
    [i \in 1..Len(physical) |-> FrameView(physical[Len(physical)+1-i])]

THEOREM PrependingAndRemovingPhysicalFramesMatchTheCallerStack ==
    ASSUME NEW frames, NEW xs \in Seq(frames), NEW f \in frames, NEW FrameView(_)
    PROVE /\ ProjectedStack(<<f>> \o xs,FrameView) = Append(ProjectedStack(xs,FrameView),FrameView(f))
          /\ (Len(xs) > 0 =>
                /\ FrameView(Head(xs)) = ProjectedStack(xs,FrameView)[Len(xs)]
                /\ ProjectedStack(Tail(xs),FrameView) = SubSeq(ProjectedStack(xs,FrameView),1,Len(xs)-1))
    BY SMT DEF ProjectedStack,Append,Head,Tail,SubSeq

THEOREM ReturningFromAnImmediatelyEnteredCallRestoresTheCaller ==
    ASSUME NEW ctrl, NEW callee, NEW locals, NEW resume, NEW frames,
           ctrl.stack \in Seq(frames), {"pc","locals","stack"} \subseteq DOMAIN ctrl
    PROVE ReturnControl(CallControl(ctrl,callee,locals,resume)) = [ctrl EXCEPT !.pc = resume]
    BY SMT DEF CallControl, ReturnControl, Append, SubSeq

\* For each query the instance binds the actual returned subtree, environment,
\* pending writes, process and continuation. Loops/recursion in the *machine*
\* use another step; the syntax/one-step derivation below needs a finite rank.
ActionKinds == {"assign","unchanged","guard","define","exists","if","and","or",
                "assert","enterStep","loopTest","goto","skip","call","return","stop"}
ActionQueryCoverage ==
    \A p \in Programs : \A q \in Queries(p) :
       /\ Constructor(p,q) \in ActionKinds /\ QueryRank(p,q) \in Nat
       /\ Children(p,q) \subseteq Queries(p)
       /\ \A child \in Children(p,q) : QueryRank(p,child) < QueryRank(p,q)

ActionConstructorStep(kind) ==
    \A p \in Programs : \A packet : CompileMachine(p,packet) =>
       \A route \in MachineRoutes : \A q \in Queries(p) :
          (Constructor(p,q) = kind /\
           (\A child \in Children(p,q) : InterpretNode(packet,route,child) = SourceAction(p,child)))
          => InterpretNode(packet,route,q) = SourceAction(p,q)

BranchConstructors == {"guard","if","or"}
CONSTANTS FrameAt(_,_), GuardAt(_,_), CompiledFrameAt(_,_,_), CompiledGuardAt(_,_,_),
          ArmAt(_,_,_), CompiledArmAt(_,_,_,_)

ObservedBranchCallbacks(left,right) ==
    LET afterLeft == [targets |-> left.successors, events |-> left.failures]
    IN ActionObservation(afterLeft.targets \cup right.successors,afterLeft.events \o right.failures)

BranchReturnBindings ==
    \A p \in Programs : \A pkg : CompileMachine(p,pkg) =>
      \A route \in MachineRoutes : \A q \in Queries(p) :
        LET kind == Constructor(p,q)
            test == GuardAt(p,q)
            frame == FrameAt(p,q)
            observed == CompiledGuardAt(pkg,route,q)
            physical == CompiledFrameAt(pkg,route,q)
            A(b) == ArmAt(p,q,b)
            B(b) == CompiledArmAt(pkg,route,q,b)
        IN /\ (kind \in {"guard","if"} => observed=test /\ physical=frame)
           /\ (kind="guard" =>
                 /\ SourceAction(p,q)=GuardResult(test,frame)
                 /\ InterpretNode(pkg,route,q)=
                      IF observed.kind="error" THEN FailedAt(observed.site,observed.payload,physical.writes)
                      ELSE IF observed.value THEN SucceededWith(physical) ELSE DisabledAction)
           /\ (kind="if" =>
                 /\ IF test.kind="error"
                    THEN /\ SourceAction(p,q)=FailedAt(test.site,test.payload,frame.writes)
                         /\ InterpretNode(pkg,route,q)=FailedAt(observed.site,observed.payload,physical.writes)
                    ELSE /\ test.value \in BOOLEAN /\ A(test.value) \in Children(p,q)
                         /\ B(observed.value)=A(test.value)
                         /\ SourceAction(p,q)=SourceAction(p,A(test.value))
                         /\ InterpretNode(pkg,route,q)=InterpretNode(pkg,route,B(observed.value)))
           /\ (kind="or" =>
                 /\ \A b \in BOOLEAN : B(b)=A(b) /\ A(b) \in Children(p,q)
                 /\ SourceAction(p,q)=AlternativeResult(SourceAction(p,A(FALSE)),SourceAction(p,A(TRUE)))
                 /\ InterpretNode(pkg,route,q)=ObservedBranchCallbacks(
                      InterpretNode(pkg,route,B(FALSE)),InterpretNode(pkg,route,B(TRUE))))

THEOREM FirstFailureCannotRecoverBothAlternativeOutcomes ==
    ASSUME NEW x, NEW y, NEW z, y#z
    PROVE LET l == ActionObservation({},<<x>>)
              r == ActionObservation({},<<y>>)
              s == ActionObservation({},<<z>>)
          IN /\ ObservedBranchCallbacks(l,r).failures[1]=ObservedBranchCallbacks(l,s).failures[1]
             /\ ObservedBranchCallbacks(l,r)#ObservedBranchCallbacks(l,s)
    BY SMT DEF ObservedBranchCallbacks,ActionObservation

THEOREM BranchReturnRulesSupplyTheActionInduction ==
    ASSUME BranchReturnBindings, \A kind \in ActionKinds \ BranchConstructors : ActionConstructorStep(kind)
    PROVE \A kind \in ActionKinds : ActionConstructorStep(kind)
    PROOF
    <1>1. ActionConstructorStep("guard")
        BY SMT DEF ActionConstructorStep,BranchReturnBindings,GuardResult
    <1>2. ActionConstructorStep("if")
        BY SMT DEF ActionConstructorStep,BranchReturnBindings
    <1>3. ActionConstructorStep("or")
        BY SMT DEF ActionConstructorStep,BranchReturnBindings,AlternativeResult,
                   ObservedBranchCallbacks,ActionObservation
    <1>. QED BY <1>1,<1>2,<1>3, SMT DEF BranchConstructors

THEOREM PhysicalActionNodesPreserveAuthoredOutcomes ==
    ASSUME ActionQueryCoverage, \A kind \in ActionKinds : ActionConstructorStep(kind),
           NEW p \in Programs, NEW packet, CompileMachine(p,packet), NEW route \in MachineRoutes,
           NEW root \in Queries(p)
    PROVE InterpretNode(packet,route,root) = SourceAction(p,root)
    PROOF
    <1> DEFINE P(n) == \A q \in Queries(p) : QueryRank(p,q) = n =>
                              InterpretNode(packet,route,q) = SourceAction(p,q)
    <1>1. P(0) BY SMT DEF P, ActionQueryCoverage, ActionConstructorStep
    <1>2. \A n \in 1..QueryRank(p,root) : (\A j \in 0..(n-1) : P(j)) => P(n)
        BY SMT DEF P, ActionQueryCoverage, ActionConstructorStep
    <1> QED BY <1>1, <1>2, FiniteIndexedPrefixProperty, SMT DEF P, ActionQueryCoverage

\* The catalog identifies a body by its source owner even when two visitors return the same value.
CatalogRowsBindProducedBodies ==
    \A p \in Programs : \A packet : CompileMachine(p,packet) =>
       \A route \in MachineRoutes : \A i \in DOMAIN Catalog(packet,route) :
          LET row == Catalog(packet,route)[i]
          IN row.body = ProducedBody(packet,route,row.owner)
CandidateEnumerationAndLookup ==
    \A p \in Programs : \A packet : CompileMachine(p,packet) =>
      \A route \in MachineRoutes : \A s \in RuntimeStates(packet,route) :
        LET a == StateView(packet,route,s)
        IN /\ a \in AuthoredStates(p)
           /\ Candidates(packet,route,s) = Invocations(p,a)
           /\ \A inv \in Candidates(packet,route,s) :
                LET i == SelectedIndex(packet,route,s,inv)
                IN /\ i \in DOMAIN Catalog(packet,route)
                   /\ Catalog(packet,route)[i].owner = AuthoredOwner(p,inv)

SelectedBody(packet,route,s,inv) ==
    Catalog(packet,route)[SelectedIndex(packet,route,s,inv)].body

THEOREM DispatchSelectsTheBodyProducedForTheAuthoredInvocation ==
    ASSUME CatalogRowsBindProducedBodies, CandidateEnumerationAndLookup,
           NEW p \in Programs, NEW packet, CompileMachine(p,packet), NEW route \in MachineRoutes,
           NEW s \in RuntimeStates(packet,route), NEW inv \in Invocations(p,StateView(packet,route,s))
    PROVE SelectedBody(packet,route,s,inv) = ProducedBody(packet,route,AuthoredOwner(p,inv))
    BY SMT DEF CatalogRowsBindProducedBodies, CandidateEnumerationAndLookup, SelectedBody

\* Bind ProducedBody to its origin at generation, independently of lookup.
\* EntryQuery and SiteQuery include the actual argument tuple and scope.
\* RuntimeObservation is a canonical projection of the real visitor/dispatch
\* outcome, before any application-specific choice among multiple successors.
ProducedBodyExecutesItsRoot ==
    \A p \in Programs : \A packet : CompileMachine(p,packet) =>
      \A route \in MachineRoutes : \A s \in RuntimeStates(packet,route) :
        \A inv \in Invocations(p,StateView(packet,route,s)) :
          LET q == SiteQuery(p,StateView(packet,route,s),inv)
              body == ProducedBody(packet,route,AuthoredOwner(p,inv))
          IN /\ q \in Queries(p)
             /\ BodyOutcome(packet,route,body,EntryQuery(packet,s,inv)) = InterpretNode(packet,route,q)
ActualDispatchRunsTheSelectedBody ==
    \A p \in Programs : \A packet : CompileMachine(p,packet) =>
      \A route \in MachineRoutes : \A s \in RuntimeStates(packet,route) :
        \A inv \in Candidates(packet,route,s) :
          RuntimeObservation(packet,route,s,inv) =
             BodyOutcome(packet,route,SelectedBody(packet,route,s,inv),EntryQuery(packet,s,inv))

DispatchPreservesCompleteSteps ==
    \A p \in Programs : \A packet : CompileMachine(p,packet) =>
      \A route \in MachineRoutes : \A s \in RuntimeStates(packet,route) :
        LET a == StateView(packet,route,s)
        IN /\ Candidates(packet,route,s) = Invocations(p,a)
           /\ \A inv \in Invocations(p,a) :
                RuntimeObservation(packet,route,s,inv) = SourceAction(p,SiteQuery(p,a,inv))

THEOREM CompiledDispatchPreservesLabeledOutcomes ==
    ASSUME ActionQueryCoverage, \A kind \in ActionKinds : ActionConstructorStep(kind),
           CatalogRowsBindProducedBodies, CandidateEnumerationAndLookup,
           ProducedBodyExecutesItsRoot, ActualDispatchRunsTheSelectedBody
    PROVE DispatchPreservesCompleteSteps
    BY DispatchSelectsTheBodyProducedForTheAuthoredInvocation,
       PhysicalActionNodesPreserveAuthoredOutcomes, SMT
       DEF DispatchPreservesCompleteSteps, CandidateEnumerationAndLookup,
           ProducedBodyExecutesItsRoot, ActualDispatchRunsTheSelectedBody

\* Connect the initial observation and the actual unprojected target states.
\* RawTargets includes ALL actual completed yields (or satisfying configured
\* successor states) for the invocation. View images are sets; failures are
\* retained by RuntimeObservation as an ordered sequence. Each target is
\* still in the domain on which the next dispatch theorem holds.
CONSTANTS SourceInitial(_), RuntimeInitial(_, _), InitialErrors(_, _),
          RawTargets(_, _, _, _), PublicReply(_, _, _), VisitorYields(_, _, _), AuthoredYields(_, _, _)
ViewImage(packet,route,states) == {StateView(packet,route,s) : s \in states}
InitialObservationHandoff ==
    \A p \in Programs : \A packet : CompileMachine(p,packet) =>
      \A route \in MachineRoutes :
        /\ RuntimeInitial(packet,route) \subseteq RuntimeStates(packet,route)
        /\ ViewImage(packet,route,RuntimeInitial(packet,route)) = SourceInitial(p).states
        /\ InitialErrors(packet,route) = SourceInitial(p).failures
TargetProjection ==
    \A p \in Programs : \A packet : CompileMachine(p,packet) =>
      \A route \in MachineRoutes : \A s \in RuntimeStates(packet,route) :
        \A inv \in Candidates(packet,route,s) :
          LET next == RawTargets(packet,route,s,inv)
          IN /\ next \subseteq RuntimeStates(packet,route)
             /\ ViewImage(packet,route,next) = RuntimeObservation(packet,route,s,inv).successors

RecordYield(previous,snapshot) ==
    IF previous.kind = "none" THEN [kind |-> "one",state |-> snapshot] ELSE [kind |-> "many"]
RecordedYields(xs) ==
    LET recorded[i \in 0..Len(xs)] ==
            IF i = 0 THEN [kind |-> "none"]
            ELSE RecordYield(recorded[i-1],xs[i])
    IN recorded[Len(xs)]

YieldClass(xs) ==
    CASE Len(xs) = 0 -> [kind |-> "none"]
      [] Len(xs) = 1 -> [kind |-> "one",state |-> xs[1]]
      [] OTHER -> [kind |-> "many"]

THEOREM RecordingCallbacksCountsOccurrences ==
    ASSUME NEW values, NEW xs \in Seq(values)
    PROVE RecordedYields(xs) = YieldClass(xs)
    PROOF
    <1>. DEFINE P(n) == \A ys \in Seq(values) : Len(ys) = n => RecordedYields(ys) = YieldClass(ys)
    <1>1. P(0) BY SMT DEF P,RecordedYields,YieldClass
    <1>2. \A n \in 1..Len(xs) : (\A j \in 0..(n-1) : P(j)) => P(n)
        BY SMT DEF P,RecordedYields,RecordYield,YieldClass,SubSeq
    <1>. QED BY <1>1,<1>2,FiniteIndexedPrefixProperty, SMT DEF P

SendReply(before,selection,errors) ==
    IF Len(errors) > 0 THEN [kind |-> "failure",event |-> errors[1],state |-> before]
    ELSE CASE selection.kind = "none" -> [kind |-> "noMatchingSuccessor",state |-> before]
           [] selection.kind = "many" -> [kind |-> "ambiguousAction",state |-> before]
           [] selection.kind = "one" -> [kind |-> "success",state |-> selection.state]

ProjectedSelection(packet,route,out) ==
    IF out.kind = "one" THEN [kind |-> "one",state |-> StateView(packet,route,out.state)] ELSE out

ProjectedCallbackStates(packet,route,raw) ==
    [i \in 1..Len(raw) |-> StateView(packet,route,raw[i])]

THEOREM SelectionCommutesWithProjectingEachCallback ==
    ASSUME NEW packet, NEW route, NEW raw \in Seq(RuntimeStates(packet,route))
    PROVE ProjectedSelection(packet,route,RecordedYields(raw)) =
              YieldClass(ProjectedCallbackStates(packet,route,raw))
    BY RecordingCallbacksCountsOccurrences, SMT DEF ProjectedSelection,ProjectedCallbackStates,YieldClass,Len

THEOREM RepeatedEqualYieldsAreAmbiguous ==
    ASSUME NEW before, NEW target
    PROVE /\ SendReply(before,RecordedYields(<<target>>),<<>>) = [kind |-> "success",state |-> target]
          /\ SendReply(before,RecordedYields(<<target,target>>),<<>>) = [kind |-> "ambiguousAction",state |-> before]
    BY RecordingCallbacksCountsOccurrences, SMT DEF SendReply,YieldClass

\* Match successful occurrences before graph projection. The bijection allows
\* permutations of successes. Failure order comes from the visitor theorem.
PublicVisitorOccurrenceBinding ==
    \A p \in Programs : \A packet : CompileMachine(p,packet) =>
      LET route == "swiftPublicDispatch"
      IN \A s \in RuntimeStates(packet,route) : \A inv \in Candidates(packet,route,s) :
         LET before == StateView(packet,route,s)
             raw == VisitorYields(packet,s,inv)
             ys == ProjectedCallbackStates(packet,route,raw)
             xs == AuthoredYields(p,before,inv)
             obs == RuntimeObservation(packet,route,s,inv)
             src == SourceAction(p,SiteQuery(p,before,inv))
         IN /\ raw \in Seq(RuntimeStates(packet,route)) /\ ys \in Seq(AuthoredStates(p)) /\ xs \in Seq(AuthoredStates(p))
            /\ {ys[i] : i \in DOMAIN ys} = obs.successors
            /\ {xs[i] : i \in DOMAIN xs} = src.successors
            /\ Len(xs) = Len(ys)
            /\ \E perm \in [DOMAIN ys -> DOMAIN xs] :
                /\ {perm[i] : i \in DOMAIN ys} = DOMAIN xs
                /\ \A i \in DOMAIN ys : ys[i] = xs[perm[i]]
            /\ PublicReply(packet,s,inv) = SendReply(before,ProjectedSelection(packet,route,RecordedYields(raw)),obs.failures)

PublicSendPreservesAuthoredOutcome ==
    \A p \in Programs : \A packet : CompileMachine(p,packet) =>
      \A s \in RuntimeStates(packet,"swiftPublicDispatch") :
        LET a == StateView(packet,"swiftPublicDispatch",s)
        IN \A inv \in Invocations(p,a) :
             PublicReply(packet,s,inv) = SendReply(a,YieldClass(AuthoredYields(p,a,inv)),
                                                   SourceAction(p,SiteQuery(p,a,inv)).failures)

THEOREM PublicSendUsesTheAuthoredInvocationOutcome ==
    ASSUME DispatchPreservesCompleteSteps, PublicVisitorOccurrenceBinding
    PROVE PublicSendPreservesAuthoredOutcome
    BY SelectionCommutesWithProjectingEachCallback, SMT
       DEF PublicSendPreservesAuthoredOutcome,PublicVisitorOccurrenceBinding,
           DispatchPreservesCompleteSteps,YieldClass

\* The same invocation sequence indexes both executions; target projection
\* at EACH raw state prevents splicing together incompatible representatives.
AuthoredEnds(p,word) ==
    LET ends[i \in 0..Len(word)] ==
            IF i = 0 THEN SourceInitial(p).states
            ELSE LET inv == word[i]
                     eligible == {a \in ends[i-1] : inv \in Invocations(p,a)}
                 IN UNION {SourceAction(p,SiteQuery(p,a,inv)).successors : a \in eligible}
    IN ends[Len(word)]
RuntimeEnds(packet,route,word) ==
    LET ends[i \in 0..Len(word)] ==
            IF i = 0 THEN RuntimeInitial(packet,route)
            ELSE LET inv == word[i]
                     eligible == {s \in ends[i-1] : inv \in Candidates(packet,route,s)}
                 IN UNION {RawTargets(packet,route,s,inv) : s \in eligible}
    IN ends[Len(word)]
MatchingEnds(p,packet,route,word) ==
    /\ RuntimeEnds(packet,route,word) \subseteq RuntimeStates(packet,route)
    /\ ViewImage(packet,route,RuntimeEnds(packet,route,word)) = AuthoredEnds(p,word)

THEOREM InitialAndActionObservationsPreserveFiniteLabeledExecutions ==
    ASSUME InitialObservationHandoff, TargetProjection, DispatchPreservesCompleteSteps,
           NEW p \in Programs, NEW packet, CompileMachine(p,packet),
           NEW route \in MachineRoutes, NEW alphabet, NEW word \in Seq(alphabet)
    PROVE MatchingEnds(p,packet,route,word)
    PROOF
    <1> DEFINE P(n) == \A w \in Seq(alphabet) : Len(w) = n => MatchingEnds(p,packet,route,w)
    <1>1. P(0) BY SMT DEF P, MatchingEnds, InitialObservationHandoff, AuthoredEnds, RuntimeEnds
    <1>2. \A n \in 1..Len(word) : (\A j \in 0..(n-1) : P(j)) => P(n)
        BY SMT DEF P, MatchingEnds, RuntimeEnds, AuthoredEnds, ViewImage,
                   DispatchPreservesCompleteSteps, TargetProjection
    <1> QED BY <1>1, <1>2, FiniteIndexedPrefixProperty, SMT DEF P

\* Infinite runs require a progress-sensitive implementation binding. A run
\* has states and labels indexed from 0; label i leaves state i. A segment
\* consists of silent steps followed by one authored visible step (the
\* instance may use identity cuts on a route without administrative steps).
\* Explicit authored stuttering is a visible invocation in this comparison.
CONSTANTS SourceRuns(_), ProductRuns(_, _), Silent(_, _, _, _), StepFailures(_, _, _, _),
          DecodeLabel(_, _, _), AdminRank(_, _, _), FairObligations(_),
          SourceEnabled(_, _, _), SourceTaken(_, _, _),
          ProductEnabled(_, _, _, _), ProductTaken(_, _, _, _), FairKind(_, _)
SilentProgress(packet,route,run,i) ==
    Silent(packet,route,run,i) =>
       /\ StepFailures(packet,route,run,i) = <<>>
       /\ StateView(packet,route,run.states[i]) = StateView(packet,route,run.states[i+1])
       /\ AdminRank(packet,route,run.states[i]) \in Nat
       /\ AdminRank(packet,route,run.states[i+1]) \in 0..(AdminRank(packet,route,run.states[i])-1)

MatchingVisibleSegments(packet,route,src,run,cut) ==
    /\ cut \in [Nat -> Nat] /\ cut[0] = 0
    /\ \A n \in Nat :
        /\ cut[n] < cut[n+1]
        /\ StateView(packet,route,run.states[cut[n]]) = src.states[n]
        /\ \A j \in cut[n]..(cut[n+1]-2) : Silent(packet,route,run,j)
        /\ ~Silent(packet,route,run,cut[n+1]-1)
        /\ DecodeLabel(packet,route,run.labels[cut[n+1]-1]) = src.labels[n]
    /\ \A i \in Nat : SilentProgress(packet,route,run,i)

InfinitelyOften(bits) == \A i \in Nat : \E j \in Nat : j >= i /\ bits[j]
EventuallyAlways(bits) == \E i \in Nat : \A j \in Nat : j >= i => bits[j]
FairClause(kind,en,taken) ==
    (IF kind = "weak" THEN EventuallyAlways(en) ELSE InfinitelyOften(en)) => InfinitelyOften(taken)
FairObservationAgreement(p,packet,route,src,run) ==
    \A ob \in FairObligations(p) :
        LET se == SourceEnabled(p,ob,src)
            pe == ProductEnabled(packet,route,ob,run)
            st == SourceTaken(p,ob,src)
            pt == ProductTaken(packet,route,ob,run)
        IN /\ FairKind(p,ob) \in {"weak","strong"}
           /\ (InfinitelyOften(st) <=> InfinitelyOften(pt))
           /\ (IF FairKind(p,ob) = "weak"
               THEN EventuallyAlways(se) <=> EventuallyAlways(pe)
               ELSE InfinitelyOften(se) <=> InfinitelyOften(pe))
RunsMatch(p,packet,route,src,run) ==
    /\ \E cut : MatchingVisibleSegments(packet,route,src,run,cut)
    /\ FairObservationAgreement(p,packet,route,src,run)

RunsLiftBothWays(p,packet,route) ==
    /\ \A src \in SourceRuns(p) : \E run \in ProductRuns(packet,route) :
          RunsMatch(p,packet,route,src,run)
    /\ \A run \in ProductRuns(packet,route) : \E src \in SourceRuns(p) :
          RunsMatch(p,packet,route,src,run)
THEOREM RelatedRunsAgreeOnTheSelectedFairnessClause ==
    ASSUME NEW p, NEW packet, NEW route, NEW src, NEW run,
           FairObservationAgreement(p,packet,route,src,run), NEW ob \in FairObligations(p)
    PROVE FairClause(FairKind(p,ob),SourceEnabled(p,ob,src),SourceTaken(p,ob,src))
          <=> FairClause(FairKind(p,ob),ProductEnabled(packet,route,ob,run),
                         ProductTaken(packet,route,ob,run))
    BY SMT DEF FairObservationAgreement, FairClause

CutsTheRun(cut) ==
    /\ cut \in [Nat -> Nat] /\ cut[0] = 0
    /\ \A n \in Nat : cut[n+1] > cut[n]
SegmentPositions(cut,n) == cut[n]..(cut[n+1]-1)
SomeInSegment(cut,bits,n) == \E i \in SegmentPositions(cut,n) : bits[i]
AllInSegment(cut,bits,n) == \A i \in SegmentPositions(cut,n) : bits[i]

THEOREM EveryPositionBelongsToAFiniteVisibleSegment ==
    ASSUME NEW cut, CutsTheRun(cut), NEW i \in Nat
    PROVE /\ cut[i] >= i
          /\ \E n \in 0..i : i \in SegmentPositions(cut,n)
    PROOF
    <1>. DEFINE P(k) == cut[k] >= k
    <1>1. P(0) BY DEF P,CutsTheRun
    <1>2. \A k \in 1..(i+1) : (\A t \in 0..(k-1) : P(t)) => P(k)
        BY SMT DEF P,CutsTheRun
    <1>3. \A k \in 0..(i+1) : P(k) BY <1>1,<1>2,FiniteIndexedPrefixProperty
    <1>. DEFINE Q(k) == cut[k] <= i \/ (\E n \in 0..(k-1) : i \in SegmentPositions(cut,n))
    <1>4. Q(0) BY SMT DEF Q,CutsTheRun
    <1>5. \A k \in 1..(i+1) : (\A t \in 0..(k-1) : Q(t)) => Q(k)
        BY SMT DEF Q,SegmentPositions
    <1>6. Q(i+1) BY <1>4,<1>5,FiniteIndexedPrefixProperty
    <1>. QED BY <1>3,<1>6, SMT DEF Q,P

THEOREM OrderedCutsPreserveTemporalFrequency ==
    ASSUME NEW cut, CutsTheRun(cut), NEW bits \in [Nat -> BOOLEAN]
    PROVE /\ (InfinitelyOften(bits) <=> InfinitelyOften([n \in Nat |-> SomeInSegment(cut,bits,n)]))
          /\ (EventuallyAlways(bits) <=> EventuallyAlways([n \in Nat |-> AllInSegment(cut,bits,n)]))
    PROOF
    <1>. DEFINE P(k) == \A j \in 0..k : cut[j] <= cut[k]
    <1>1. P(0) BY SMT DEF P
    <1>2. \A k \in Nat : P(k) => P(k+1) BY SMT DEF P,CutsTheRun
    <1>3. \A k \in Nat : P(k) BY <1>1,<1>2,NatInduction
    <1>4. \A i \in Nat : \A n \in Nat :
             i >= cut[n] => \E j \in Nat : j >= n /\ i \in SegmentPositions(cut,j)
        BY <1>3,EveryPositionBelongsToAFiniteVisibleSegment, SMT DEF P,SegmentPositions
    <1>5. \A n \in Nat : \A i \in SegmentPositions(cut,n) : i >= n
        BY EveryPositionBelongsToAFiniteVisibleSegment, SMT DEF SegmentPositions
    <1>. QED BY <1>3,<1>4,<1>5, SMT
        DEF P,InfinitelyOften,EventuallyAlways,SomeInSegment,AllInSegment,SegmentPositions,CutsTheRun

SegmentFairness(p,packet,route,src,run,cut) ==
    \A ob \in FairObligations(p) :
      LET pe == ProductEnabled(packet,route,ob,run)
          pt == ProductTaken(packet,route,ob,run)
          weak == FairKind(p,ob) = "weak"
      IN /\ FairKind(p,ob) \in {"strong","weak"} /\ pe \in [Nat -> BOOLEAN] /\ pt \in [Nat -> BOOLEAN]
         /\ SourceTaken(p,ob,src) = [n \in Nat |-> SomeInSegment(cut,pt,n)]
         /\ SourceEnabled(p,ob,src) =
               [n \in Nat |-> IF weak THEN AllInSegment(cut,pe,n) ELSE SomeInSegment(cut,pe,n)]

VisibleRunPair(p,packet,route,src,run) ==
    \E cut : MatchingVisibleSegments(packet,route,src,run,cut) /\ SegmentFairness(p,packet,route,src,run,cut)
LegBoundary(initial,leg,n) ==
    LET boundary[i \in Nat] ==
            IF i = 0 THEN initial ELSE leg[i-1,boundary[i-1]].finish
    IN boundary[n]

THEOREM CompatibleLegsExistAtEveryIndex ==
    ASSUME NEW carriers, NEW initial \in carriers, NEW related,
           NEW legs, related[0,initial],
           \A n \in Nat, s \in carriers : related[n,s] =>
              \E a \in legs[n,s] : a.start = s /\ a.finish \in carriers /\
                   related[n+1,a.finish] /\ Len(a.labels) > 0 /\
                   Len(a.states) = Len(a.labels)+1 /\
                   a.states[1] = s /\ a.states[Len(a.states)] = a.finish
    PROVE \E path : \A n \in Nat :
        /\ path[n] \in legs[n,path[n].start] /\ related[n,path[n].start]
        /\ path[n].states[1] = path[n].start
        /\ path[n].states[Len(path[n].states)] = path[n+1].start
        /\ Len(path[n].states) = Len(path[n].labels)+1 /\ Len(path[n].labels) > 0
        /\ (n = 0 => path[n].start = initial)
    PROOF
    <1>. DEFINE eligible(n,s,a) == a.start = s /\ a.finish \in carriers /\
                       related[n+1,a.finish] /\ Len(a.labels) > 0 /\
                       Len(a.states) = Len(a.labels)+1 /\
                       a.states[1] = s /\ a.states[Len(a.states)] = a.finish
                leg == [n \in Nat,s \in carriers |-> CHOOSE a \in legs[n,s] : eligible(n,s,a)]
                pos(n) == LegBoundary(initial,leg,n)
                P(n) == pos(n) \in carriers /\ related[n,pos(n)]
                path == [n \in Nat |-> leg[n,pos(n)]]
    <1>1. P(0) BY DEF P,pos,LegBoundary
    <1>2. \A n \in Nat : P(n) => P(n+1)
        BY SMT DEF P,pos,LegBoundary,leg,eligible
    <1>3. \A n \in Nat : P(n) BY <1>1,<1>2,NatInduction
    <1>4. \A n \in Nat : path[n] \in legs[n,pos(n)] /\ eligible(n,pos(n),path[n])
        BY <1>3, SMT DEF P,path,leg
    <1>. QED BY <1>3,<1>4, SMT DEF eligible,P,pos,path,LegBoundary

THEOREM DecreasingSilentRanksForceAVisibleStep ==
    ASSUME NEW rank \in [Nat -> Nat], NEW silent \in [Nat -> BOOLEAN],
           \A i \in Nat : silent[i] => rank[i+1] < rank[i],
           NEW start \in Nat
    PROVE \E j \in start..(start+rank[start]) : ~silent[j]
    PROOF
    <1>. SUFFICES ASSUME \A j \in start..(start+rank[start]) : silent[j] PROVE FALSE BY SMT
    <1>. DEFINE P(i) == rank[start+i]+i <= rank[start]
    <1>1. P(0) BY SMT DEF P
    <1>2. \A i \in 1..(rank[start]+1) : (\A j \in 0..(i-1) : P(j)) => P(i)
        BY SMT DEF P
    <1>. QED BY <1>1,<1>2,FiniteIndexedPrefixProperty, SMT DEF P

EndOfLeg(path,n) ==
    LET end[i \in Nat] == IF i=0 THEN 0 ELSE end[i-1]+Len(path[i-1].labels)
    IN end[n]
LegCuts(path) == [n \in Nat |-> EndOfLeg(path,n)]
OwnerOfPosition(cut,i) == CHOOSE n \in 0..i : i \in SegmentPositions(cut,n)
StitchLegs(path) ==
    LET cut == LegCuts(path)
        at(i) == OwnerOfPosition(cut,i)
        slot(i) == 1+i-cut[at(i)]
    IN [states |-> [i \in Nat |-> path[at(i)].states[slot(i)]],
        labels |-> [i \in Nat |-> path[at(i)].labels[slot(i)]]]

ConnectedLegs(path) ==
    \A n \in Nat :
       /\ Len(path[n].labels) \in Nat \ {0}
       /\ Len(path[n].states) = Len(path[n].labels)+1
       /\ path[n].states[Len(path[n].states)] = path[n+1].states[1]

THEOREM StitchingLegsPreservesEveryEdge ==
    ASSUME NEW path, ConnectedLegs(path)
    PROVE LET cuts == LegCuts(path)
              run == StitchLegs(path)
          IN /\ CutsTheRun(cuts)
             /\ \A n \in Nat : \A j \in 1..Len(path[n].labels) :
                  LET i == cuts[n]+j-1
                  IN /\ run.states[i]=path[n].states[j]
                     /\ run.labels[i]=path[n].labels[j]
                     /\ run.states[i+1]=path[n].states[j+1]
    PROOF
    <1>. DEFINE c == LegCuts(path)
                P(n) == c[n] \in Nat /\ c[n]>=n /\ \A k \in 0..(n-1) : c[k]<c[n]
    <1>1. P(0) BY SMT DEF P,c,LegCuts,EndOfLeg
    <1>2. \A n \in Nat : P(n) => P(n+1) BY SMT DEF P,c,LegCuts,EndOfLeg,ConnectedLegs
    <1>3. \A n \in Nat : P(n) BY <1>1,<1>2,NatInduction
    <1>4. \A n \in Nat : \A i \in SegmentPositions(c,n) : OwnerOfPosition(c,i)=n
        BY <1>3, SMT DEF P,OwnerOfPosition,SegmentPositions
    <1>. QED BY <1>3,<1>4, SMT
        DEF P,c,StitchLegs,LegCuts,EndOfLeg,ConnectedLegs,CutsTheRun,SegmentPositions

ReverseCuts(packet,route,run,first) ==
    LET cut[k \in Nat] ==
        IF k=0 THEN first
        ELSE LET i == cut[k-1]
                 last == i+AdminRank(packet,route,run.states[i])
                 next == CHOOSE j \in i..last : ~Silent(packet,route,run,j) /\
                             \A h \in i..(j-1) : Silent(packet,route,run,h)
             IN next+1
    IN cut

THEOREM SilentProgressConstructsTheReverseCuts ==
    ASSUME NEW packet, NEW route, NEW run,
           \A i \in Nat : AdminRank(packet,route,run.states[i]) \in Nat /\ SilentProgress(packet,route,run,i)
    PROVE LET cut == ReverseCuts(packet,route,run,0)
          IN /\ CutsTheRun(cut)
             /\ \A n \in Nat :
                 /\ ~Silent(packet,route,run,cut[n+1]-1)
                 /\ \A i \in cut[n]..(cut[n+1]-2) : Silent(packet,route,run,i)
    PROOF
    <1>. DEFINE rank == [i \in Nat |-> AdminRank(packet,route,run.states[i])]
                bit == [i \in Nat |-> Silent(packet,route,run,i)]
                c(n) == ReverseCuts(packet,route,run,0)[n]
    <1>1. \A i \in Nat : \E j \in i..(i+rank[i]) : ~bit[j]
        BY DecreasingSilentRanksForceAVisibleStep, SMT DEF rank,bit,SilentProgress
    <1>2. \A i \in Nat : \E j \in i..(i+rank[i]) :
                    ~bit[j] /\ (\A k \in i..(j-1) : bit[k])
        BY <1>1,SmallestNatural, SMT
    <1>3. c(0) \in Nat /\ (\A n \in Nat : c(n) \in Nat => c(n+1) \in Nat)
        BY <1>2, SMT DEF c,ReverseCuts,bit,rank
    <1>4. \A n \in Nat : c(n) \in Nat BY <1>3,NatInduction
    <1>. QED BY <1>2,<1>4, SMT DEF c,ReverseCuts,CutsTheRun,rank,bit

BracketedDecorations(ids,steps,frame,s,t) ==
    {<<"action",a>> : a \in {a \in ids : <<s,t>> \in steps[a]}}
    \cup (IF frame[s]=frame[t] THEN {<<"stutter">>} ELSE {})

THEOREM BracketedStepRetainsEveryPossibleInvocation ==
    ASSUME NEW ids, NEW steps, NEW frame, NEW s, NEW t
    PROVE /\ ((\E a \in ids : <<s,t>> \in steps[a]) \/ frame[s]=frame[t])
               <=> BracketedDecorations(ids,steps,frame,s,t)#{}
          /\ \A a \in ids : (<<"action",a>> \in BracketedDecorations(ids,steps,frame,s,t))
                            <=> <<s,t>> \in steps[a]
          /\ (<<"stutter">> \in BracketedDecorations(ids,steps,frame,s,t)) <=> frame[s]=frame[t]
    BY SMT DEF BracketedDecorations

THEOREM ARepeatedStateCannotConsumeAdministrativeRank ==
    ASSUME NEW packet, NEW route, NEW run, NEW i \in Nat, run.states[i]=run.states[i+1],
           SilentProgress(packet,route,run,i)
    PROVE ~Silent(packet,route,run,i)
    BY SMT DEF SilentProgress

PhysicalRunSegmentsCoverBothDirections(p,packet,route) ==
    /\ \A src \in SourceRuns(p) : \E run \in ProductRuns(packet,route) : VisibleRunPair(p,packet,route,src,run)
    /\ \A run \in ProductRuns(packet,route) : \E src \in SourceRuns(p) : VisibleRunPair(p,packet,route,src,run)

CONSTANTS SourceGraph(_), PhysicalGraph(_,_)
RawRuns(g) ==
    {r \in [states:[Nat -> g.states],labels:[Nat -> g.labels]] :
        r.states[0] \in g.starts /\
        \A n \in Nat : <<r.states[n],r.labels[n],r.states[n+1]>> \in g.edges}
LegRecords(g) == [states:Seq(g.states),labels:Seq(g.labels),start:g.states,finish:g.states]
LegEdge(a,i) == <<a.states[i],a.labels[i],a.states[i+1]>>
IsVisibleLeg(g,a) ==
    LET n == Len(a.labels)
    IN /\ a \in LegRecords(g) /\ n>0 /\ Len(a.states)=n+1
       /\ a.start=a.states[1] /\ a.finish=a.states[n+1]
       /\ \A i \in 1..n : LegEdge(a,i) \in g.edges
       /\ \A i \in 1..(n-1) : LegEdge(a,i) \in g.silent
       /\ LegEdge(a,n) \notin g.silent
VisibleEdge(pkg,route,a) ==
    <<StateView(pkg,route,a.start),DecodeLabel(pkg,route,a.labels[Len(a.labels)]),
      StateView(pkg,route,a.finish)>>
RunEdge(r,n) == <<r.states[n],r.labels[n],r.states[n+1]>>
PartOfRun(r,lo,hi) ==
    [start |-> r.states[lo], finish |-> r.states[hi],
     states |-> [j \in 1..(hi-lo+1) |-> r.states[lo+j-1]],
     labels |-> [j \in 1..(hi-lo) |-> r.labels[lo+j-1]]]

RunAndSegmentBindings(p,pkg,route) ==
    LET s == SourceGraph(p)
        g == PhysicalGraph(pkg,route)
    IN /\ SourceRuns(p)=RawRuns(s) /\ ProductRuns(pkg,route)=RawRuns(g)
       /\ s.edges \subseteq s.states \X s.labels \X s.states
       /\ g.edges \subseteq g.states \X g.labels \X g.states
       /\ s.starts={StateView(pkg,route,t) : t \in g.starts}
       /\ s.starts \subseteq s.states /\ g.starts \subseteq g.states
       /\ \A r \in RawRuns(g), n \in Nat :
              /\ Silent(pkg,route,r,n)=(RunEdge(r,n) \in g.silent)
              /\ SilentProgress(pkg,route,r,n) /\ AdminRank(pkg,route,r.states[n]) \in Nat
       /\ \A t \in g.states, e \in s.edges : StateView(pkg,route,t)=e[1] =>
             \E a \in LegRecords(g) : IsVisibleLeg(g,a) /\ a.start=t /\ VisibleEdge(pkg,route,a)=e
       /\ \A a \in LegRecords(g) : IsVisibleLeg(g,a) => VisibleEdge(pkg,route,a) \in s.edges
       /\ \A ob \in FairObligations(p) :
           /\ FairKind(p,ob) \in {"weak","strong"}
           /\ \A r \in RawRuns(s) :
               /\ SourceEnabled(p,ob,r)=[i \in Nat |-> s.enabled[ob,r.states[i]]]
               /\ SourceTaken(p,ob,r)=[i \in Nat |-> s.taken[ob,RunEdge(r,i)]]
           /\ \A r \in RawRuns(g) :
               /\ ProductEnabled(pkg,route,ob,r)=[i \in Nat |-> g.enabled[ob,r.states[i]]]
               /\ ProductTaken(pkg,route,ob,r)=[i \in Nat |-> g.taken[ob,RunEdge(r,i)]]
           /\ g.enabled \in [(FairObligations(p) \X g.states) -> BOOLEAN]
           /\ g.taken \in [(FairObligations(p) \X g.edges) -> BOOLEAN]
           /\ \A a \in LegRecords(g) : IsVisibleLeg(g,a) =>
               /\ s.taken[ob,VisibleEdge(pkg,route,a)]=
                       (\E i \in DOMAIN a.labels : g.taken[ob,LegEdge(a,i)])
               /\ s.enabled[ob,StateView(pkg,route,a.start)]=
                     (IF FairKind(p,ob)="weak"
                      THEN \A i \in DOMAIN a.labels : g.enabled[ob,a.states[i]]
                      ELSE \E i \in DOMAIN a.labels : g.enabled[ob,a.states[i]])

THEOREM FiniteLegObservationsSupplySegmentFairness ==
    ASSUME NEW p, NEW pkg, NEW route, RunAndSegmentBindings(p,pkg,route),
           NEW src \in SourceRuns(p), NEW r \in ProductRuns(pkg,route), NEW cut,
           MatchingVisibleSegments(pkg,route,src,r,cut)
    PROVE SegmentFairness(p,pkg,route,src,r,cut)
    PROOF
    <1>. DEFINE leg(n) == PartOfRun(r,cut[n],cut[n+1])
                g == PhysicalGraph(pkg,route)
    <1>1. \A n \in Nat : IsVisibleLeg(g,leg(n)) /\ VisibleEdge(pkg,route,leg(n))=RunEdge(src,n)
        BY SMT DEF leg,g,PartOfRun,LegEdge,VisibleEdge,RunEdge,IsVisibleLeg,LegRecords,
           MatchingVisibleSegments,RunAndSegmentBindings,RawRuns
    <1>. QED BY <1>1, SMT DEF SegmentFairness,RunAndSegmentBindings,leg,g,LegEdge,VisibleEdge,
           PartOfRun,MatchingVisibleSegments,RunEdge,SomeInSegment,AllInSegment,SegmentPositions,RawRuns

THEOREM FiniteLegRulesConstructBothMatchingRuns ==
    ASSUME NEW p, NEW pkg, NEW route, RunAndSegmentBindings(p,pkg,route)
    PROVE PhysicalRunSegmentsCoverBothDirections(p,pkg,route)
    PROOF
    <1>. DEFINE g == PhysicalGraph(pkg,route)
                s == SourceGraph(p)
    <1>1. ASSUME NEW src \in SourceRuns(p)
          PROVE \E r \in ProductRuns(pkg,route) : VisibleRunPair(p,pkg,route,src,r)
        <2>. DEFINE rel == [n \in Nat,t \in g.states |-> StateView(pkg,route,t)=src.states[n]]
                    legs == [n \in Nat,t \in g.states |-> {a \in LegRecords(g) :
                        IsVisibleLeg(g,a) /\ a.start=t /\ VisibleEdge(pkg,route,a)=RunEdge(src,n)}]
        <2>1. PICK first \in g.starts : rel[0,first]
            BY SMT DEF rel,g,s,RunAndSegmentBindings,RawRuns
        <2>2. PICK z : \A n \in Nat :
                   /\ z[n] \in legs[n,z[n].start] /\ rel[n,z[n].start]
                   /\ z[n].states[1]=z[n].start
                   /\ z[n].states[Len(z[n].states)]=z[n+1].start
                   /\ Len(z[n].states)=Len(z[n].labels)+1 /\ Len(z[n].labels)>0
                   /\ (n=0 => z[n].start=first)
            BY <2>1,CompatibleLegsExistAtEveryIndex, SMT DEF legs,rel,g,s,RawRuns,
                   RunAndSegmentBindings,LegRecords,IsVisibleLeg,RunEdge,VisibleEdge
        <2>3. ConnectedLegs(z) BY <2>2, SMT DEF ConnectedLegs,legs,LegRecords,IsVisibleLeg
        <2>4. StitchLegs(z) \in ProductRuns(pkg,route)
            BY <2>1,<2>2,<2>3,StitchingLegsPreservesEveryEdge,EveryPositionBelongsToAFiniteVisibleSegment, SMT
               DEF RawRuns,RunAndSegmentBindings,legs,g,IsVisibleLeg,LegRecords,LegEdge,SegmentPositions,
                   LegCuts,EndOfLeg,CutsTheRun,StitchLegs
        <2>5. MatchingVisibleSegments(pkg,route,src,StitchLegs(z),LegCuts(z))
            BY <2>2,<2>3,<2>4,StitchingLegsPreservesEveryEdge, SMT DEF MatchingVisibleSegments,
               legs,g,rel,RunAndSegmentBindings,VisibleEdge,IsVisibleLeg,LegEdge,RunEdge,LegCuts,EndOfLeg
        <2>. QED BY <2>4,<2>5,FiniteLegObservationsSupplySegmentFairness DEF VisibleRunPair
    <1>2. ASSUME NEW r \in ProductRuns(pkg,route)
          PROVE \E src \in SourceRuns(p) : VisibleRunPair(p,pkg,route,src,r)
        <2>. DEFINE c == ReverseCuts(pkg,route,r,0)
                    leg(n) == PartOfRun(r,c[n],c[n+1])
                    src == [states |-> [n \in Nat |-> StateView(pkg,route,r.states[c[n]])],
                            labels |-> [n \in Nat |-> DecodeLabel(pkg,route,r.labels[c[n+1]-1])]]
        <2>1. CutsTheRun(c) /\ \A n \in Nat : IsVisibleLeg(g,leg(n))
            BY SilentProgressConstructsTheReverseCuts, SMT DEF c,leg,g,IsVisibleLeg,LegRecords,
                   RunAndSegmentBindings,RawRuns,PartOfRun,LegEdge,RunEdge,CutsTheRun
        <2>2. \A n \in Nat : RunEdge(src,n)=VisibleEdge(pkg,route,leg(n))
            BY <2>1, SMT DEF src,leg,PartOfRun,VisibleEdge,RunEdge,CutsTheRun
        <2>3. src \in SourceRuns(p) /\ MatchingVisibleSegments(pkg,route,src,r,c)
            BY <2>1,<2>2, SMT DEF src,c,leg,g,s,IsVisibleLeg,LegEdge,VisibleEdge,PartOfRun,
                 RunAndSegmentBindings,MatchingVisibleSegments,RunEdge,CutsTheRun,ReverseCuts,RawRuns
        <2>. QED BY <2>3,FiniteLegObservationsSupplySegmentFairness DEF VisibleRunPair
    <1>. QED BY <1>1,<1>2 DEF PhysicalRunSegmentsCoverBothDirections

THEOREM MatchingSegmentsLiftRunsAndTheirSelectedFairness ==
    ASSUME NEW p, NEW packet, NEW route, PhysicalRunSegmentsCoverBothDirections(p,packet,route)
    PROVE RunsLiftBothWays(p,packet,route)
    BY OrderedCutsPreserveTemporalFrequency, SMT
       DEF PhysicalRunSegmentsCoverBothDirections,VisibleRunPair,MatchingVisibleSegments,CutsTheRun,
           SegmentFairness,FairObservationAgreement,RunsLiftBothWays,RunsMatch

CompleteActionAndControlPreservation ==
    /\ \A p \in Programs : \E packet : CompileMachine(p,packet)
    /\ DispatchPreservesCompleteSteps
    /\ PublicSendPreservesAuthoredOutcome
    /\ InitialObservationHandoff
    /\ \A p \in Programs : \A packet : CompileMachine(p,packet) =>
        \A route \in MachineRoutes :
           /\ \A alphabet : \A word \in Seq(alphabet) : MatchingEnds(p,packet,route,word)
           /\ RunsLiftBothWays(p,packet,route)

THEOREM ActionAndControlContractsCompose ==
    ASSUME \A p \in Programs : \E packet : CompileMachine(p,packet),
           ActionQueryCoverage, \A kind \in ActionKinds : ActionConstructorStep(kind),
           CatalogRowsBindProducedBodies, CandidateEnumerationAndLookup, ProducedBodyExecutesItsRoot,
           ActualDispatchRunsTheSelectedBody, PublicVisitorOccurrenceBinding,
           InitialObservationHandoff, TargetProjection,
           \A p \in Programs : \A packet : CompileMachine(p,packet) =>
             \A route \in MachineRoutes : PhysicalRunSegmentsCoverBothDirections(p,packet,route)
    PROVE CompleteActionAndControlPreservation
    BY MatchingSegmentsLiftRunsAndTheirSelectedFairness, CompiledDispatchPreservesLabeledOutcomes,
       PublicSendUsesTheAuthoredInvocationOutcome, InitialAndActionObservationsPreserveFiniteLabeledExecutions
       DEF CompleteActionAndControlPreservation, PublicSendPreservesAuthoredOutcome

THEOREM ActionAndControlLocalOperationsCompose ==
    ASSUME \A p \in Programs : \E packet : CompileMachine(p,packet),
           ActionQueryCoverage, BranchReturnBindings,
           \A kind \in ActionKinds \ BranchConstructors : ActionConstructorStep(kind),
           CatalogRowsBindProducedBodies, CandidateEnumerationAndLookup, ProducedBodyExecutesItsRoot,
           ActualDispatchRunsTheSelectedBody, PublicVisitorOccurrenceBinding,
           InitialObservationHandoff, TargetProjection,
           \A p \in Programs : \A packet : CompileMachine(p,packet) =>
             \A route \in MachineRoutes : RunAndSegmentBindings(p,packet,route)
    PROVE CompleteActionAndControlPreservation
PROOF
<1>constructors. \A kind \in ActionKinds : ActionConstructorStep(kind)
    BY BranchReturnRulesSupplyTheActionInduction
<1>runs. \A p \in Programs : \A packet : CompileMachine(p,packet) =>
             \A route \in MachineRoutes : PhysicalRunSegmentsCoverBothDirections(p,packet,route)
    BY FiniteLegRulesConstructBothMatchingRuns,SMT
<1>. QED BY <1>constructors,<1>runs,ActionAndControlContractsCompose
=============================================================================
