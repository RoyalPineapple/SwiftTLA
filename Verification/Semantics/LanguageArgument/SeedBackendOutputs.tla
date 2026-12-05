---- MODULE SeedBackendOutputs ----
EXTENDS SeedSharedCompiler
LOCAL Send == INSTANCE PublicSendSelection

\* The output relations record actual exporter and generator returns.
\* Observe those artifacts and consume the independently authored S4 read postcondition.
CONSTANTS ReadNode(_, _, _, _), ScopeLookup(_, _, _, _), PhysicalRead(_, _, _, _),
          PhysicalExpressionChildren(_, _, _, _), ReturnedBlockFrame(_, _, _, _, _),
          ReadBindingView(_, _, _), PhysicalArithmeticReached(_, _, _, _),
          LiteralResult(_, _, _), ChildRule(_, _, _, _), EvaluateIR(_, _, _),
          EvaluateOutput(_, _, _, _), PhysicalLiteral(_, _, _, _)
CONSTANT PhysicalPrimitive(_, _, _, _, _)

SeedRoutes == {"configuredTLA", "swift"}
Emits(route,input,ir,out) ==
    IF route = "configuredTLA" THEN EmittedTLA(input,ir,out)
    ELSE EmittedSwift(input,ir,out)
Seen(route,input,out) ==
    IF route = "configuredTLA" THEN TLAObs(input,out) ELSE SwiftObs(input,out)

\* This is the exported S4 postcondition at the same returned term. Both
\* products look up the declaration independently in their own actual scopes.
\* The type pair comes from the returned typed operand. The physical equation
\* below must justify how the actual wrapper evaluates, including erasure in
\* TLA when the source and destination representations denote the same value.
SharedResolvedOperandBindings ==
    \A input \in SeedInputs : \A ir : Lowered(input,ir) =>
      \A q \in SeedBlockReadQueries(input,ir) : SeedReadPostcondition(input,ir,q)

PhysicalReadBindings(route) ==
    \A input \in SeedInputs : \A ir,out : Lowered(input,ir) /\ Emits(route,input,ir,out) =>
      \A q \in SeedBlockReadQueries(input,ir) :
        LET node == ReadNode(route,input,out,q)
            binding == ScopeLookup(route,input,out,node)
            ty == SeedReadTypePair(ir,q)
            id == SeedResolvedReadID(ir,q)
            stored == ReadBindingView(route,ty.source,binding.value)
        IN /\ binding.declaration = id
           /\ stored = ObserveIRBinding(IRQueryBindings(ir,q),id)
           /\ PhysicalRead(route,input,out,q) =
                 ConvertReadValue(ty.source,ty.target,stored)
           /\ EvaluateOutput(route,input,out,q) = PhysicalRead(route,input,out,q)
           /\ EvaluateIR(input,ir,q) = ChildResult(ir,q,"ir")

THEOREM PhysicalReadUsesTheSharedResolvedDeclaration ==
    ASSUME SharedResolvedOperandBindings, NEW route \in SeedRoutes,
           PhysicalReadBindings(route), NEW input \in SeedInputs,
           NEW ir, NEW out, Lowered(input,ir), Emits(route,input,ir,out),
           NEW q \in SeedBlockReadQueries(input,ir)
    PROVE /\ ScopeLookup(route,input,out,ReadNode(route,input,out,q)).declaration =
                 SeedReadDeclaration(input,ir,q)
          /\ EvaluateOutput(route,input,out,q) = Good(SeedReadValue(input,q))
          /\ EvaluateOutput(route,input,out,q) = EvaluateIR(input,ir,q)
    BY SMT DEF SharedResolvedOperandBindings,PhysicalReadBindings,SeedReadPostcondition

\* Open: connect the actual TLA range guard and diagnostic operands, or the
\* Swift checked-integer helper and throw, to this same ordered pair.
CheckedAdditionBindings(route) ==
    \A out,site,left,right :
        PhysicalPrimitive(route,out,site,left,right) = AddOutcome(site,left,right)

THEOREM CheckedAdditionKeepsOperandOrderAndChildFailure ==
    ASSUME NEW route, CheckedAdditionBindings(route), NEW out, NEW site,
           NEW left, NEW right
    PROVE /\ (left.kind = "error" =>
                PhysicalPrimitive(route,out,site,left,right) = left)
          /\ (left.kind = "value" /\ right.kind = "error" =>
                PhysicalPrimitive(route,out,site,left,right) = right)
          /\ (left.kind = "value" /\ right.kind = "value" /\
               left.value + right.value \notin ArithmeticMin..ArithmeticMax =>
                PhysicalPrimitive(route,out,site,left,right).payload.operands = <<left.value,right.value>>)
    BY SMT DEF CheckedAdditionBindings,AddOutcome,Overflow

\* Expression queries include the evaluated environment and occurrence.
\* q.kind identifies literal/read/add/conversion/sequence/control forms.
\* Physical constructors supply their actual reached operands. ChildRule is
\* route-independent, including sequence indexing, bounds and conversions.
ExpressionQueries(input,ir) == SeedExpressionQueries(input)
ExpressionRank(input,ir,q) == q.rank
OrderedExpressionChildren(input,ir,q) ==
    IRChildren(ir,q,ReturnedTerm(ir,q,q.occurrence))
ExpressionChildren(input,ir,q) ==
    LET cs == OrderedExpressionChildren(input,ir,q)
    IN {cs[i] : i \in DOMAIN cs}

ReachedExpressionShape ==
    \A input \in SeedInputs : \A ir : Lowered(input,ir) =>
      \A q \in ExpressionQueries(input,ir) :
        /\ ExpressionRank(input,ir,q) \in Nat
        /\ \A c \in ExpressionChildren(input,ir,q) :
               c \in ExpressionQueries(input,ir) /\
               ExpressionRank(input,ir,c) < ExpressionRank(input,ir,q)

THEOREM SharedExpressionStructureSuppliesBackendRanks ==
    ASSUME SeedExpressionStructure
    PROVE ReachedExpressionShape
    BY SMT DEF SeedExpressionStructure,ReachedExpressionShape,ExpressionQueries,
       ExpressionRank,OrderedExpressionChildren,ExpressionChildren

LiteralAndConstructorBindings(route) ==
    \A input \in SeedInputs : \A ir,out : Lowered(input,ir) /\ Emits(route,input,ir,out) =>
      \A q \in ExpressionQueries(input,ir) :
        LET cs == OrderedExpressionChildren(input,ir,q)
            ps == PhysicalExpressionChildren(route,input,out,q)
            S == [i \in DOMAIN cs |-> EvaluateIR(input,ir,cs[i])]
            P == [i \in DOMAIN ps |-> EvaluateOutput(route,input,out,ps[i])]
            a == SourceTerm(input,q,q.occurrence)
            r == ReturnedTerm(ir,q,q.occurrence)
        IN /\ ps = cs
           /\ (a.kind="read" /\ q.scopeKind="block" => q \in SeedBlockReadQueries(input,ir))
           /\ (a.kind = "literal" =>
                 /\ PhysicalLiteral(route,input,out,q) = LiteralResult(input,ir,q)
                 /\ EvaluateIR(input,ir,q) = LiteralResult(input,ir,q)
                 /\ EvaluateOutput(route,input,out,q) = PhysicalLiteral(route,input,out,q))
           /\ (a.kind = "add" =>
                 /\ DOMAIN cs = 1..(IF S[1].kind="error" THEN 1 ELSE 2)
                 /\ EvaluateIR(input,ir,q) =
                       IF S[1].kind="error" THEN S[1] ELSE AddOutcome(r.site,S[1],S[2])
                 /\ PhysicalArithmeticReached(route,input,out,q) =
                       (IF P[1].kind="error" THEN FALSE ELSE P[2].kind="value")
                 /\ EvaluateOutput(route,input,out,q) =
                       IF P[1].kind="error" THEN P[1]
                       ELSE IF P[2].kind="error" THEN P[2]
                       ELSE PhysicalPrimitive(route,out,r.site,P[1],P[2]))
           /\ (q \notin SeedBlockReadQueries(input,ir) /\ a.kind \notin {"literal","add"} =>
                 /\ EvaluateIR(input,ir,q) = ChildRule(input,ir,q,S)
                 /\ EvaluateOutput(route,input,out,q) = ChildRule(input,ir,q,P))

ReachedExpressionsAgree(route,input,ir,out) ==
    \A q \in ExpressionQueries(input,ir) :
        EvaluateOutput(route,input,out,q) = EvaluateIR(input,ir,q)

THEOREM ReturnedExpressionsPreserveReachedValuesAndFailures ==
    ASSUME SharedResolvedOperandBindings, ReachedExpressionShape,
           NEW route \in SeedRoutes, PhysicalReadBindings(route),
           CheckedAdditionBindings(route), LiteralAndConstructorBindings(route),
           NEW input \in SeedInputs, NEW ir, NEW out, Lowered(input,ir), Emits(route,input,ir,out)
    PROVE ReachedExpressionsAgree(route,input,ir,out)
PROOF
<1>. SUFFICES ASSUME NEW root \in ExpressionQueries(input,ir)
             PROVE EvaluateOutput(route,input,out,root) = EvaluateIR(input,ir,root)
    BY DEF ReachedExpressionsAgree
<1>. DEFINE P(n) == \A q \in ExpressionQueries(input,ir) :
      ExpressionRank(input,ir,q) < n => EvaluateOutput(route,input,out,q) = EvaluateIR(input,ir,q)
<1>base. P(0) BY SMT DEF P,ReachedExpressionShape
<1>step. \A n \in Nat : P(n) => P(n+1)
    <2>. TAKE n \in Nat
    <2>. SUFFICES ASSUME P(n), NEW q \in ExpressionQueries(input,ir), ExpressionRank(input,ir,q) < n+1
                  PROVE EvaluateOutput(route,input,out,q) = EvaluateIR(input,ir,q)
        BY DEF P
    <2>children. \A c \in ExpressionChildren(input,ir,q) :
                    EvaluateOutput(route,input,out,c) = EvaluateIR(input,ir,c)
        BY SMT DEF P,ReachedExpressionShape
    <2>read. CASE q \in SeedBlockReadQueries(input,ir)
        BY <2>read,PhysicalReadUsesTheSharedResolvedDeclaration,SMT DEF ReachedExpressionShape
    <2>other. CASE q \notin SeedBlockReadQueries(input,ir)
        BY <2>other,<2>children,SMT DEF LiteralAndConstructorBindings,CheckedAdditionBindings,ExpressionChildren,AddOutcome
    <2>. QED BY <2>read,<2>other,PTL
<1>all. \A n \in Nat : P(n) BY <1>base,<1>step,NatInduction
<1>. QED BY <1>all,SMT DEF P,ReachedExpressionShape

\* Product-level observations share one representation. Full callback
\* occurrences are retained in Swift until selection; relation targets are sets.
CONSTANTS InitialQueries(_, _), Branches(_, _, _),
          ReachedStepQueries(_, _, _, _), SourceBranch(_, _, _, _, _),
          ReturnedBranch(_, _, _, _, _, _), IRInitial(_, _), ReturnedInitial(_, _, _),
          IREdges(_, _), ReturnedEdges(_, _, _), IRControl(_, _), ReturnedControl(_, _, _),
          IRReports(_, _), SelectedReports(_, _, _), Projection(_, _, _)

BackendInvocations(input,ir) ==
    UNION {{[entry |-> e,call |-> inv] : inv \in IRCandidates(input,ir,e)} :
               e \in EntryStates(input)}

Successors(stream) ==
    {stream[i].state : i \in {j \in DOMAIN stream : stream[j].kind = "success"}}

Failures(stream) ==
    LET history[k \in 0..Len(stream)] ==
            IF k=0 THEN <<>>
            ELSE IF stream[k].kind="failure" THEN Append(history[k-1],stream[k].event)
                 ELSE history[k-1]
    IN history[Len(stream)]

CommitBranch(frame,updates) ==
    [key \in DOMAIN frame |-> IF key \in DOMAIN updates THEN updates[key] ELSE frame[key]]

FailedBranch(site,operation,operands,prefix) ==
    [kind |-> "failure",event |-> [site |-> site,operation |-> operation,
                                  operands |-> operands,before |-> prefix]]

THEOREM CommittedFrameKeepsEveryOtherValue ==
    ASSUME NEW frame, NEW updates, NEW key \in DOMAIN frame, key \notin DOMAIN updates
    PROVE CommitBranch(frame,updates)[key] = frame[key]
    BY DEF CommitBranch

THEOREM AFailedBranchReturnsItsOrderedPrefixAndNoSuccessor ==
    ASSUME NEW site, NEW operation, NEW operands, NEW prefix
    PROVE LET branch == FailedBranch(site,operation,operands,prefix)
          IN /\ Successors(<<branch>>) = {}
             /\ Failures(<<branch>>) =
                  <<[site |-> site,operation |-> operation,operands |-> operands,before |-> prefix]>>
    BY SMT DEF FailedBranch,Successors,Failures

\* Reuse the shared assignment update and failure record. In the TLA
\* instance the stages come from LET environments and the actual first-failure
\* predicates. In the Swift instance they come from the visitor's local
\* evaluations and caught event. A failed stage is sticky on this branch.
CONSTANTS ActualAssignmentStages(_, _, _, _, _), ActualBlockReturn(_, _, _, _, _)

AssignmentPhysicalBindings(route,input,ir,out,block,entry) ==
    LET src == SourceAssignments(input,block,entry)
        rows == CompiledRows(input,ir,block,entry)
        ih == IRBlockHistory(input,ir,block,entry)
        ph == ActualAssignmentStages(route,input,out,block,entry)
        count == Len(src)
    IN /\ ph[0] = ih[0]
       /\ \A i \in 1..count :
            LET prior == ph[i-1]
            IN /\ (prior.kind="error" => ph[i]=prior)
               /\ (prior.kind="live" =>
                      LET q == BlockQuery(input,block,entry,i,prior)
                      IN /\ q \in ExpressionQueries(input,ir)
                         /\ EvaluateIR(input,ir,q) = ChildResult(ir,q,"ir")
                         /\ ph[i] = AssignmentAdvance(prior,rows[i],
                                           EvaluateOutput(route,input,out,q)))
       /\ ActualBlockReturn(route,input,out,block,entry) = AssignmentObservation(ph[count])

THEOREM ActualReturnedBranchPreservesSuccessAndFirstFailure ==
    ASSUME NEW route \in SeedRoutes, NEW input \in SeedInputs, NEW ir, NEW out,
           Lowered(input,ir), Emits(route,input,ir,out), SeedBlockExecution,
           NEW block \in Blocks(input), NEW entry \in BlockEntry(input,block),
           AssignmentPhysicalBindings(route,input,ir,out,block,entry),
           ReachedExpressionsAgree(route,input,ir,out)
    PROVE ActualBlockReturn(route,input,out,block,entry) = IRBlockObs(ir,block,entry,input)
PROOF
<1>. DEFINE src == SourceAssignments(input,block,entry)
            ph == ActualAssignmentStages(route,input,out,block,entry)
            ih == IRBlockHistory(input,ir,block,entry)
            P(i) == i <= Len(src) => ph[i]=ih[i] /\ ih[i].kind \in {"live","error"}
<1>base. P(0) BY SMT DEF P,src,ph,ih,AssignmentPhysicalBindings,SeedBlockExecution
<1>step. \A i \in Nat : P(i) => P(i+1)
    BY SMT DEF P,src,ph,ih,AssignmentPhysicalBindings,SeedBlockExecution,
               ReachedExpressionsAgree,AssignmentAdvance
<1>all. \A i \in Nat : P(i) BY <1>base,<1>step,NatInduction
<1>. QED BY <1>all,SMT DEF P,src,ph,ih,AssignmentPhysicalBindings,SeedBlockExecution

\* The admissible queries are independent of whether output production returns.
\* Each query map is indexed by the actual operation and incoming context.
\* FinishInitialization accounts for successive states and reached failures.
\* FinishBranch performs the ordered block/control fold over reached queries.
\* The physical calls to these two operators must be proved by inspecting the
\* selected LET/range/primed equations or actual initializer, visitor and catch.
CONSTANTS FinishInitialization(_, _, _), FinishBranch(_, _, _, _, _),
          PhysicalInvocations(_, _, _), PhysicalBranches(_, _, _, _)

InitialAndBranchBindings(route,input,ir,out) ==
    /\ LET qs == InitialQueries(input,ir)
       IN /\ qs \subseteq ExpressionQueries(input,ir)
          /\ IRInitial(input,ir) = FinishInitialization(input,ir,
               [q \in qs |-> EvaluateIR(input,ir,q)])
          /\ ReturnedInitial(route,input,out) = FinishInitialization(input,ir,
               [q \in qs |-> EvaluateOutput(route,input,out,q)])
    /\ \A inv \in BackendInvocations(input,ir) : \A branch \in Branches(input,ir,inv) :
         LET qs == ReachedStepQueries(input,ir,inv,branch)
         IN /\ qs \subseteq ExpressionQueries(input,ir)
            /\ SourceBranch(input,ir,inv,branch,qs) = FinishBranch(input,ir,inv,branch,
                  [q \in qs |-> EvaluateIR(input,ir,q)])
            /\ ReturnedBranch(route,input,out,inv,branch,qs) = FinishBranch(input,ir,inv,branch,
                  [q \in qs |-> EvaluateOutput(route,input,out,q)])

\* These are pointwise coverage and inversion obligations. PhysicalBranches
\* decodes the actual compiled disjuncts or dispatched visitor entry points
\* and their independently established owners. Order is retained where
\* failures are observable. Labels include actual arguments.
CatalogAndEdgeBindings(route,input,ir,out) ==
    /\ PhysicalInvocations(route,input,out) = BackendInvocations(input,ir)
    /\ \A inv \in BackendInvocations(input,ir) :
         PhysicalBranches(route,input,out,inv) = Branches(input,ir,inv)
    /\ IREdges(input,ir) =
         [inv \in BackendInvocations(input,ir) |->
           [branch \in Branches(input,ir,inv) |->
             LET qs == ReachedStepQueries(input,ir,inv,branch)
                 stream == SourceBranch(input,ir,inv,branch,qs)
             IN [successors |-> Successors(stream),failures |-> Failures(stream)]]]
    /\ ReturnedEdges(route,input,out) =
         [inv \in PhysicalInvocations(route,input,out) |->
           [branch \in PhysicalBranches(route,input,out,inv) |->
             LET qs == ReachedStepQueries(input,ir,inv,branch)
                 stream == ReturnedBranch(route,input,out,inv,branch,qs)
             IN [successors |-> Successors(stream),failures |-> Failures(stream)]]]

\* Control comparison includes selected Init/Next or Spec, constants and state
\* constraints, branch continuations, back-edges, stop, permitted stutter,
\* progress of administrative steps and fairness of selected labels.
CONSTANTS IRControlQueries(_, _), ControlQueryIR(_, _, _), ControlQueryOutput(_, _, _, _),
          ControlFromQueries(_, _), ExpectedConfiguration(_), ExportedConfiguration(_),
          ActualCFGReferences(_, _), IRConfigurationReferences(_, _)

ControlAndCheckBindings(route,input,ir,out) ==
    LET qs == IRControlQueries(input,ir)
    IN /\ \A q \in qs : ControlQueryOutput(route,input,out,q) = ControlQueryIR(input,ir,q)
       /\ IRControl(input,ir) = ControlFromQueries(input,[q \in qs |-> ControlQueryIR(input,ir,q)])
       /\ ReturnedControl(route,input,out) =
              ControlFromQueries(input,[q \in qs |-> ControlQueryOutput(route,input,out,q)])
       /\ SelectedReports(route,input,out) = IRReports(input,ir)

CONSTANTS SelectedPredicates(_, _), RequestedPredicates(_),
          PredicateBody(_, _, _), IRPredicateBody(_, _, _)
CFGSelectionBindings(input,ir,out) ==
    /\ ExportedConfiguration(out) = ExpectedConfiguration(input)
    /\ ActualCFGReferences(input,out) = IRConfigurationReferences(input,ir)
    /\ SelectedPredicates(input,out) = RequestedPredicates(input)
    /\ \A name \in SelectedPredicates(input,out) :
         PredicateBody(input,out,name) = IRPredicateBody(input,ir,name)

ConfiguredTLASelectsRequestedBehavior ==
    \A input \in SeedInputs : \A ir,out : Lowered(input,ir) /\ EmittedTLA(input,ir,out) =>
       /\ ExportedConfiguration(out) = ExpectedConfiguration(input)
       /\ ActualCFGReferences(input,out) = IRConfigurationReferences(input,ir)
       /\ SelectedPredicates(input,out) = RequestedPredicates(input)
       /\ \A name \in RequestedPredicates(input) :
            PredicateBody(input,out,name) = IRPredicateBody(input,ir,name)
       /\ ReturnedControl("configuredTLA",input,out) = IRRunObservation(input,ir)
       /\ SelectedReports("configuredTLA",input,out) = IRReports(input,ir)

\* IRYields retains authored arm/state occurrences. The visitor records candidate
\* occurrences and delivers the first occurrence of each complete snapshot to send.
CONSTANTS IRYields(_, _, _), VisitorYields(_, _, _), OldState(_, _),
          IRFailures(_, _, _), VisitorFailures(_, _, _), ActualReply(_, _, _),
          RawSnapshotCarrier(_), SeedFailureCarrier(_)

SendResult(before,ys,errors) == Send!Reply(before,Send!Class(Send!AuthoredTargets(ys)),errors)

VisitorAndSendBindings(input,ir,out) ==
    LET View(s) == Projection("swift",out,s)
    IN \A inv \in BackendInvocations(input,ir) :
      LET xs == IRYields(input,ir,inv)
          run == VisitorYields(input,out,inv)
          errors == VisitorFailures(input,out,inv)
      IN /\ Send!InvocationOperations(xs,run,View)
         /\ run["send"].candidates \in Seq(RawSnapshotCarrier(out))
         /\ Send!AuthoredTargets(xs) \subseteq EntryStates(input)
         /\ errors \in Seq(SeedFailureCarrier(input))
         /\ errors=IRFailures(input,ir,inv)
         /\ Send!DecodedInvocation(run["send"],OldState(input,inv),errors,ActualReply(input,out,inv),View)

THEOREM ActualSendPreservesIRSelectionAndCommit ==
    ASSUME NEW input, NEW ir, NEW out, VisitorAndSendBindings(input,ir,out),
           NEW inv \in BackendInvocations(input,ir)
    PROVE /\ ActualReply(input,out,inv) =
                SendResult(OldState(input,inv),IRYields(input,ir,inv),IRFailures(input,ir,inv))
          /\ Send!InvocationObservations(IRYields(input,ir,inv),VisitorYields(input,out,inv),
                                      LAMBDA s : Projection("swift",out,s))
PROOF
<1>. DEFINE xs == IRYields(input,ir,inv)
            run == VisitorYields(input,out,inv)
            View(s) == Projection("swift",out,s)
            errors == VisitorFailures(input,out,inv)
<1>capture. /\ Send!InvocationOperations(xs,run,View) /\ errors=IRFailures(input,ir,inv)
            /\ Send!DecodedInvocation(run["send"],OldState(input,inv),errors,ActualReply(input,out,inv),View)
    BY ONLY VisitorAndSendBindings(input,ir,out),(inv \in BackendInvocations(input,ir)),Zenon DEF VisitorAndSendBindings,xs,run,View,errors
<1>physical. ActualReply(input,out,inv)=Send!Reply(OldState(input,inv),
        Send!MapSelection(run["send"].history[Len(run["send"].candidates)].selection,View),errors)
    BY ONLY <1>capture,Send!TheDecodedCallSelectsFromTheDeliveredCallbacks,SMT
        DEF Send!InvocationOperations,Send!VisitorOperations
<1>observed. Send!InvocationObservations(xs,run,View)
    BY ONLY <1>capture,Send!SendAndTheReportingVisitorUseTheSameAuthoredOutcomes,IsaM("blast")
<1>. QED BY ONLY <1>capture,<1>physical,<1>observed,SMT DEF SendResult,Send!InvocationObservations,Send!PublicObservation,xs

\* Open W3: both public dispatch and the checker recover the visitor emitted
\* for the same source owner and ordered arguments. VisitorOrigin is traced
\* forward during generation; DispatchEntry and CheckerEntry are decoded from
\* the actual call sites. They are not identified by equal output states.
CONSTANTS VisitorOrigin(_, _, _, _), DispatchEntry(_, _, _), CheckerEntry(_, _, _),
          CheckerCandidates(_, _, _), CheckerResult(_, _, _),
          AdmissibleRejectedCalls(_), RejectedReply(_, _, _), IRRejectedReply(_, _)
SwiftEntryBindings(input,ir,out) ==
    /\ \A e \in EntryStates(input) :
         CheckerCandidates(input,out,e) = IRCandidates(input,ir,e)
    /\ \A inv \in BackendInvocations(input,ir) :
         LET origin == VisitorOrigin(input,ir,out,inv)
         IN /\ DispatchEntry(input,out,inv) = origin
            /\ CheckerEntry(input,out,inv) = origin
            /\ CheckerResult(input,out,inv) =
                    [successors |-> {Projection("swift",out,VisitorYields(input,out,inv)["report"].candidates[i]) :
                                       i \in DOMAIN VisitorYields(input,out,inv)["report"].candidates},
                     failures |-> VisitorFailures(input,out,inv)]
    /\ \A inv \in AdmissibleRejectedCalls(input) :
         RejectedReply(input,out,inv) = IRRejectedReply(input,inv)

SwiftPublicRoutesPreserveIR ==
    \A input \in SeedInputs : \A ir,out : Lowered(input,ir) /\ EmittedSwift(input,ir,out) =>
       /\ \A e \in EntryStates(input) :
            CheckerCandidates(input,out,e) = IRCandidates(input,ir,e)
       /\ \A inv \in BackendInvocations(input,ir) :
            LET origin == VisitorOrigin(input,ir,out,inv)
            IN /\ DispatchEntry(input,out,inv) = origin
               /\ CheckerEntry(input,out,inv) = origin
               /\ ActualReply(input,out,inv) =
                     SendResult(OldState(input,inv),IRYields(input,ir,inv),IRFailures(input,ir,inv))
               /\ Send!InvocationObservations(IRYields(input,ir,inv),VisitorYields(input,out,inv),
                                         LAMBDA s : Projection("swift",out,s))
               /\ CheckerResult(input,out,inv) =
                     [successors |-> {IRYields(input,ir,inv)[i].state :
                                         i \in DOMAIN IRYields(input,ir,inv)},
                      failures |-> IRFailures(input,ir,inv)]
       /\ \A inv \in AdmissibleRejectedCalls(input) :
            RejectedReply(input,out,inv) = IRRejectedReply(input,inv)

\* The observer exports the same fields as SeedRunAndObservationBinding.
\* Per-route checking reports stay in the selected checking interface.
CONSTANTS ReturnedCandidates(_, _, _, _), ReturnedStep(_, _, _, _, _),
          RestoreStep(_, _, _, _)

ObservationBindings(route,input,ir,out) ==
    LET n == Len(InitOrder(input))
    IN /\ IRInitial(input,ir) = IRFinalize(input,ir,IRInitAt(input,ir,n))
       /\ \A e \in EntryStates(input) :
            /\ ReturnedCandidates(route,input,out,e) =
                 {inv.call : inv \in {c \in PhysicalInvocations(route,input,out) : c.entry=e}}
            /\ \A inv \in IRCandidates(input,ir,e) :
                 LET call == [entry |-> e,call |-> inv]
                     q == ActionQuery(input,e,inv)
                 IN /\ IRActionAt(input,ir,q) = RestoreStep(input,e,inv,IREdges(input,ir)[call])
                    /\ IF q.kind="block"
                       THEN /\ q.block \in Blocks(input)
                            /\ q.entry \in BlockEntry(input,q.block)
                            /\ IRActionAt(input,ir,q)=SeedBlockIRStep(input,ir,q)
                            /\ LET branch == ActualBlockReturn(route,input,out,q.block,q.entry)
                                   Frame(state) == ReturnedBlockFrame(route,input,out,q,state)
                               IN /\ \A state \in branch.successors :
                                         Frame(state) = IRBlockControlFrame(input,ir,q,state)
                                  /\ ReturnedStep(route,input,out,e,inv) =
                                         BlockStepWithFrame(branch,Frame)
                       ELSE ReturnedStep(route,input,out,e,inv) =
                             RestoreStep(input,e,inv,ReturnedEdges(route,input,out)[call])
       /\ IRControl(input,ir) = IRRunObservation(input,ir)
       /\ BackendInvocations(input,ir) = PhysicalInvocations(route,input,out)
       /\ Seen(route,input,out) =
           [initial |-> ReturnedInitial(route,input,out),
            calls |-> [e \in EntryStates(input) |-> ReturnedCandidates(route,input,out,e)],
            steps |-> [e \in EntryStates(input) |-> [inv \in ReturnedCandidates(route,input,out,e) |->
                          ReturnedStep(route,input,out,e,inv)]],
            runs |-> ReturnedControl(route,input,out)]

\* Each named conjunction is an open interface to implementation evidence.
\* Ensure the branch bindings refer to the selected CFG definitions or the
\* dispatched initializer/visitor; an unrelated declaration is insufficient.
PhysicalProductBindings(route,input,ir,out) ==
    /\ \A b \in Blocks(input) : \A e \in BlockEntry(input,b) :
         AssignmentPhysicalBindings(route,input,ir,out,b,e)
    /\ InitialAndBranchBindings(route,input,ir,out)
    /\ CatalogAndEdgeBindings(route,input,ir,out)
    /\ ControlAndCheckBindings(route,input,ir,out)
    /\ ObservationBindings(route,input,ir,out)
    /\ (route = "configuredTLA" => CFGSelectionBindings(input,ir,out))
    /\ (route = "swift" => /\ VisitorAndSendBindings(input,ir,out)
                          /\ SwiftEntryBindings(input,ir,out))

PhysicalEmissionReturns(route) ==
    \A input \in SeedInputs : \A ir : Lowered(input,ir) => \E out : Emits(route,input,ir,out)

\* Emitter progress refers to the actual starting operation, actual loop or
\* recursive step, and actual returned module/CFG pair or Swift machine. A
\* rejection cannot satisfy the successful return equation. The finite rank
\* may combine remaining source work and a finite administrative phase.
CONSTANTS EmitStart(_, _, _), EmitNext(_, _, _, _), EmitRank(_, _),
          EmitDone(_, _), EmitOutput(_, _), ActualEmitStart(_, _, _, _),
          ActualEmitContinue(_, _, _, _, _), ActualEmitFinish(_, _, _, _, _)

EmitAfter(route,input,ir,n) ==
    LET state[k \in Nat] ==
            IF k=0 THEN EmitStart(route,input,ir) ELSE EmitNext(route,input,ir,state[k-1])
    IN state[n]

EmitReached(route,input,ir,state) ==
    \E n \in Nat :
        /\ state = EmitAfter(route,input,ir,n)
        /\ \A j \in 0..(n-1) : ~EmitDone(route,EmitAfter(route,input,ir,j))

PhysicalEmitterOperations(route) ==
    \A input \in SeedInputs : \A ir : Lowered(input,ir) =>
        /\ ActualEmitStart(route,input,ir,EmitStart(route,input,ir))
        /\ \A state : EmitReached(route,input,ir,state) =>
            LET next == EmitNext(route,input,ir,state)
                out == EmitOutput(route,state)
            IN /\ EmitRank(route,state) \in Nat
               /\ (EmitDone(route,state) =>
                       /\ ActualEmitFinish(route,input,ir,state,out)
                       /\ Emits(route,input,ir,out))
               /\ (~EmitDone(route,state) =>
                       /\ ActualEmitContinue(route,input,ir,state,next)
                       /\ EmitRank(route,next) < EmitRank(route,state))

THEOREM ActualEmissionOperationsReachAReturn ==
    ASSUME NEW route \in SeedRoutes, PhysicalEmitterOperations(route)
    PROVE PhysicalEmissionReturns(route)
PROOF
<1>. SUFFICES ASSUME NEW input \in SeedInputs, NEW ir, Lowered(input,ir)
             PROVE \E out : Emits(route,input,ir,out)
    BY DEF PhysicalEmissionReturns
<1>. DEFINE P(k) == \A state : EmitReached(route,input,ir,state) /\ EmitRank(route,state)=k =>
                              \E done : EmitReached(route,input,ir,done) /\ EmitDone(route,done)
<1>step. \A k \in Nat : (\A j \in 0..(k-1) : P(j)) => P(k)
    <2>. SUFFICES ASSUME NEW k \in Nat, \A j \in 0..(k-1) : P(j),
                         NEW state, EmitReached(route,input,ir,state), EmitRank(route,state)=k
                  PROVE \E done : EmitReached(route,input,ir,done) /\ EmitDone(route,done)
        BY DEF P
    <2>done. CASE EmitDone(route,state)
        BY <2>done,EmitReached(route,input,ir,state)
    <2>more. CASE ~EmitDone(route,state)
        <3>next. EmitReached(route,input,ir,EmitNext(route,input,ir,state))
           BY <2>more,EmitReached(route,input,ir,state),SMT DEF EmitReached,EmitAfter
        <3>rank. EmitRank(route,EmitNext(route,input,ir,state)) \in 0..(k-1)
           BY <2>more,<3>next,PhysicalEmitterOperations(route),SMT DEF PhysicalEmitterOperations
        <3>. QED BY <3>next,<3>rank,(\A j \in 0..(k-1) : P(j)),SMT DEF P
    <2>. QED BY <2>done,<2>more
<1>all. \A k \in Nat : P(k) BY <1>step,GeneralNatInduction
<1>start. EmitReached(route,input,ir,EmitStart(route,input,ir))
    BY SMT DEF EmitReached,EmitAfter
<1>halt. PICK done : EmitReached(route,input,ir,done) /\ EmitDone(route,done)
    BY <1>start,<1>all,SMT DEF P,PhysicalEmitterOperations
<1>. QED BY <1>halt,SMT DEF PhysicalEmitterOperations

\* Static occurrence coverage includes RHSs that a particular run never reaches.
\* actualID is read from the output's declaration scope, independently of the
\* expected writer. PhysicalReadBindings handles the reached value and conversion.
CONSTANT StaticOperandDeclaration(_,_,_,_)
OriginSide(route) == IF route="swift" THEN "swift" ELSE "tla"

StaticDeclarationAtOutput(route) ==
    \A p \in SeedInputs : \A ir,out : Lowered(p,ir) /\ Emits(route,p,ir,out) =>
      LET tags == RouteOperands(OriginSide(route),p,out)
      IN /\ DOMAIN tags=AuthoredReads(p)
         /\ \A r \in AuthoredReads(p) :
              LET b == r.block  e == r.blockEntry  i == r.position
                  src == SourceAssignments(p,b,e)
                  rows == CompiledRows(p,ir,b,e)
                  keys == ReadKeys(p,b,e)
                  entry == EntryIDs(p,ir,b,e)
                  tag == tags[r]
                  actualID == StaticOperandDeclaration(route,p,out,r)
              IN /\ b \in Blocks(p) /\ e \in BlockEntry(p,b)
                 /\ r.writes=[j \in 1..Len(src) |-> src[j].target]
                 /\ ReadScope(p,r) /\ r.key \in keys
                 /\ r.occurrence \in Occurrences(src[i].rhs)
                 /\ TermAt(src[i].rhs,r.occurrence).kind="read"
                 /\ TermAt(src[i].rhs,r.occurrence).key=r.key
                 /\ actualID=ResolvedRead(rows[i].rhs,r.occurrence)
                 /\ (\/ \E k \in keys : tag=EntryDeclaration(k) /\ actualID=entry[k]
                     \/ \E j \in 1..Len(rows) : tag=WriteDeclaration(j) /\ actualID=rows[j].binder)

THEOREM EmittedDeclarationHasItsAuthoredOrigin ==
    ASSUME NEW route \in SeedRoutes, NEW Emit(_,_,_),
           \A p,ir,out : Emit(p,ir,out)=Emits(route,p,ir,out),
           SeedAssignmentReturn, StaticDeclarationAtOutput(route)
    PROVE SeedReadOrigins(OriginSide(route),Emit)
PROOF
<1>. SUFFICES ASSUME NEW p \in SeedInputs, NEW ir, NEW out, Lowered(p,ir), Emit(p,ir,out)
              PROVE LET tags == RouteOperands(OriginSide(route),p,out)
                    IN /\ DOMAIN tags=AuthoredReads(p)
                       /\ \A r \in DOMAIN tags :
                             ReadScope(p,r) /\ tags[r]=AuthoredDeclaration(r.writes,r.position-1,r.key)
     BY DEF SeedReadOrigins
<1>emission. Emits(route,p,ir,out)
    BY ONLY Emit(p,ir,out),(\A p,ir,out : Emit(p,ir,out)=Emits(route,p,ir,out)),Isa
<1>all. DOMAIN RouteOperands(OriginSide(route),p,out)=AuthoredReads(p)
    BY ONLY <1>emission,(p \in SeedInputs),Lowered(p,ir),StaticDeclarationAtOutput(route),SMT
       DEF StaticDeclarationAtOutput
<1>one. ASSUME NEW r \in AuthoredReads(p)
        PROVE ReadScope(p,r) /\ RouteOperands(OriginSide(route),p,out)[r]=AuthoredDeclaration(r.writes,r.position-1,r.key)
    <2>. DEFINE b == r.block
                e == r.blockEntry
                i == r.position
                src == SourceAssignments(p,b,e)
                rows == CompiledRows(p,ir,b,e)
                h == SchedulerTrace(p,ir,b,e)
                keys == ReadKeys(p,b,e)
                entry == EntryIDs(p,ir,b,e)
                tag == RouteOperands(OriginSide(route),p,out)[r]
                id == StaticOperandDeclaration(route,p,out,r)
                j == LatestWriter(rows,i,r.key)
    <2>physical. /\ b \in Blocks(p) /\ e \in BlockEntry(p,b)
                  /\ r.writes=[k \in 1..Len(src) |-> src[k].target]
                  /\ ReadScope(p,r) /\ r.key \in keys
                  /\ r.occurrence \in Occurrences(src[i].rhs)
                  /\ TermAt(src[i].rhs,r.occurrence).kind="read"
                  /\ TermAt(src[i].rhs,r.occurrence).key=r.key
                  /\ id=ResolvedRead(rows[i].rhs,r.occurrence)
                  /\ (\/ \E k \in keys : tag=EntryDeclaration(k) /\ id=entry[k]
                      \/ \E k \in 1..Len(rows) : tag=WriteDeclaration(k) /\ id=rows[k].binder)
        BY ONLY (p \in SeedInputs),Lowered(p,ir),<1>emission,(r \in AuthoredReads(p)),
                StaticDeclarationAtOutput(route),SMT DEF StaticDeclarationAtOutput,b,e,i,src,rows,keys,entry,id,tag
    <2>shape. /\ Len(r.writes) \in Nat /\ i \in 1..Len(r.writes) /\ i-1 \in Nat
              /\ DOMAIN r.writes=1..Len(r.writes) /\ DOMAIN r.writes=1..Len(src)
        BY ONLY <2>physical,LenProperties,SMT DEF ReadScope,i,src
    <2>schedule. /\ Len(rows)=Len(src) /\ DOMAIN entry=keys /\ h[0].lookup=entry
                  /\ \A x,y \in keys : entry[x]=entry[y] => x=y
                  /\ \A k \in 1..Len(src) :
                       /\ rows[k].target=src[k].target /\ rows[k].target \in keys
                       /\ rows[k].binder \notin {entry[x] : x \in keys}
                       /\ \A l \in 1..(k-1) : rows[k].binder#rows[l].binder
                       /\ h[k].lookup=[h[k-1].lookup EXCEPT ![rows[k].target]=rows[k].binder]
        BY ONLY SeedAssignmentReturn,(p \in SeedInputs),Lowered(p,ir),<2>physical,SMT
           DEF SeedAssignmentReturn,b,e,src,rows,h,keys,entry
    <2>occurrence. id=h[i-1].lookup[r.key]
        BY ONLY SeedAssignmentReturn,(p \in SeedInputs),Lowered(p,ir),<2>physical,<2>shape,SMT
           DEF SeedAssignmentReturn,b,e,i,src,rows,h,id
    <2>earlier. 1..(i-1) \subseteq 1..Len(src)
        BY ONLY <2>shape,SMT
    <2>freshness. \A k \in 1..Len(src) : \A l \in 1..(k-1) : rows[k].binder#rows[l].binder
        BY ONLY SeedAssignmentReturn,(p \in SeedInputs),Lowered(p,ir),<2>physical,SMT
           DEF SeedAssignmentReturn,b,e,src,rows
    <2>steps. \A k \in 1..(i-1) :
                   /\ rows[k].target \in keys
                   /\ h[k].lookup=[h[k-1].lookup EXCEPT ![rows[k].target]=rows[k].binder]
        <3>. TAKE k \in 1..(i-1)
        <3>bounds. k \in 1..Len(src)
            BY ONLY <2>earlier,(k \in 1..(i-1)),SMT
        <3>. QED BY ONLY SeedAssignmentReturn,(p \in SeedInputs),Lowered(p,ir),<2>physical,<3>bounds,SMT
                    DEF SeedAssignmentReturn,b,e,src,rows,h,keys
    <2>lookups. \A k \in 1..((i-1)+1) : \A x \in keys :
                   h[k-1].lookup[x]=SelectedID(entry,rows,LatestWriter(rows,k,x),x)
        BY ONLY <2>shape,<2>schedule,<2>steps,LookupUsesLatestStrictlyEarlierWrite,SMT
    <2>selected. id=SelectedID(entry,rows,j,r.key)
        BY ONLY <2>shape,<2>physical,<2>occurrence,<2>lookups,SMT DEF j
    <2>targets. \A k \in 1..(i-1) : r.writes[k]=rows[k].target
        BY ONLY <2>earlier,<2>physical,<2>schedule,SMT
    <2>authored. /\ (j=0 \/ j \in 1..(i-1))
                 /\ AuthoredDeclaration(r.writes,i-1,r.key)=
                      IF j=0 THEN EntryDeclaration(r.key) ELSE WriteDeclaration(j)
        BY ONLY <2>shape,<2>targets,LatestWriterNamesAuthoredDeclaration,SMT DEF j
    <2>matched. tag=AuthoredDeclaration(r.writes,i-1,r.key)
        <3>entry. CASE j=0
            <4>field. id=entry[r.key]
                BY ONLY <3>entry,<2>selected,SMT DEF SelectedID
            <4>. QED BY ONLY <3>entry,<4>field,<2>physical,<2>schedule,<2>authored,SMT
        <3>write. CASE j#0
            <4>index. j \in 1..Len(rows)
                BY ONLY <3>write,<2>authored,<2>shape,<2>schedule,SMT
            <4>binding. id=rows[j].binder
                BY ONLY <3>write,<2>selected,SMT DEF SelectedID
            <4>same. \A k \in 1..Len(rows) : rows[k].binder=rows[j].binder => k=j
                <5>. TAKE k \in 1..Len(rows)
                <5>integers. /\ j \in 1..Len(src) /\ k \in 1..Len(src) /\ j \in Nat /\ k \in Nat
                    BY ONLY <4>index,<2>shape,<2>schedule,(k \in 1..Len(rows)),SMT
                <5>smaller. CASE k<j
                    <6>bound. k \in 1..(j-1) BY ONLY <5>smaller,<5>integers,<2>shape,SMT
                    <6>fresh. \A l \in 1..(j-1) : rows[j].binder#rows[l].binder
                        BY ONLY <2>freshness,<5>integers,SMT
                    <6>. QED BY ONLY <6>bound,<6>fresh,Zenon
                <5>larger. CASE j<k
                    <6>bound. j \in 1..(k-1) BY ONLY <5>larger,<5>integers,<2>shape,SMT
                    <6>fresh. \A l \in 1..(k-1) : rows[k].binder#rows[l].binder
                        BY ONLY <2>freshness,<5>integers,SMT
                    <6>. QED BY ONLY <6>bound,<6>fresh,Zenon
                <5>equal. CASE k=j BY ONLY <5>equal
                <5>. QED BY ONLY <5>smaller,<5>larger,<5>equal,<5>integers,SMT
            <4>. QED BY ONLY <3>write,<4>index,<4>binding,<4>same,<2>physical,<2>schedule,<2>authored,SMT
        <3>. QED BY ONLY <3>entry,<3>write
    <2>. QED BY ONLY <2>physical,<2>matched DEF tag,i
<1>. QED BY ONLY <1>all,<1>one

\* This still needs a production binding for each renderer and generator
\* operation that creates a declaration or introduces a branch scope. The
\* column must come from the actual declaration owner and branch path in
\* the returned output, independently of the authored occurrence.
CONSTANT StaticDeclarationSites(_,_,_,_)

PhysicalScopedDeclarationsAtOutput(route) ==
    \A p \in SeedInputs : \A ir,out : Lowered(p,ir) /\ Emits(route,p,ir,out) =>
      LET side == OriginSide(route)
          slots == RouteOperands(side,p,out)
          located == RouteLocatedOperands(side,p,out)
      IN /\ DOMAIN located=AuthoredReads(p)
         /\ \A r \in AuthoredReads(p) :
              located[r]=DecodedLocatedDeclaration(StaticDeclarationSites(route,p,out,r),slots[r])

PhysicalDeclarationSitesAtOutput(route) ==
    \A p \in SeedInputs : \A ir,out : Lowered(p,ir) /\ Emits(route,p,ir,out) =>
      \A r \in AuthoredReads(p) :
          /\ LocatedReadScope(p,r)
          /\ \A j \in 1..(r.position-1) :
                StaticDeclarationSites(route,p,out,r)[j]=r.sites[j]

THEOREM EmittedDeclarationHasItsAuthoredLocation ==
    ASSUME NEW route \in SeedRoutes, NEW Emit(_,_,_),
           \A p,ir,out : Emit(p,ir,out)=Emits(route,p,ir,out),
           SeedReadOrigins(OriginSide(route),Emit),
           PhysicalScopedDeclarationsAtOutput(route), PhysicalDeclarationSitesAtOutput(route)
    PROVE SeedLocatedReadOrigins(OriginSide(route),Emit)
PROOF
<1>. SUFFICES ASSUME NEW p \in SeedInputs, NEW ir, NEW out, Lowered(p,ir), Emit(p,ir,out)
              PROVE LET operands == RouteLocatedOperands(OriginSide(route),p,out)
                    IN /\ DOMAIN operands=AuthoredReads(p)
                       /\ \A r \in DOMAIN operands :
                            /\ LocatedReadScope(p,r)
                            /\ operands[r]=LocatedDeclaration(r,AuthoredDeclaration(r.writes,r.position-1,r.key))
    BY DEF SeedLocatedReadOrigins
<1>. DEFINE side == OriginSide(route)
            slots == RouteOperands(side,p,out)
            locations == RouteLocatedOperands(side,p,out)
<1>emission. Emits(route,p,ir,out)
    BY ONLY Emit(p,ir,out),(\A p,ir,out : Emit(p,ir,out)=Emits(route,p,ir,out)),Isa
<1>domain. /\ DOMAIN slots=AuthoredReads(p) /\ DOMAIN locations=AuthoredReads(p)
    BY ONLY SeedReadOrigins(OriginSide(route),Emit),PhysicalScopedDeclarationsAtOutput(route),
        (p \in SeedInputs),Lowered(p,ir),Emit(p,ir,out),<1>emission,SMT
        DEF SeedReadOrigins,PhysicalScopedDeclarationsAtOutput,slots,locations,side
<1>identity. \A r \in AuthoredReads(p) :
        /\ LocatedReadScope(p,r)
        /\ locations[r]=LocatedDeclaration(r,AuthoredDeclaration(r.writes,r.position-1,r.key))
    <2>. TAKE r \in AuthoredReads(p)
    <2>. DEFINE keys == SeedFieldKeys(p)
                n == r.position-1
                sites == StaticDeclarationSites(route,p,out,r)
    <2>sites. /\ LocatedReadScope(p,r) /\ \A j \in 1..n : sites[j]=r.sites[j]
        BY ONLY PhysicalDeclarationSitesAtOutput(route),<1>emission,Lowered(p,ir),(p \in SeedInputs),
            (r \in AuthoredReads(p)),SMT DEF PhysicalDeclarationSitesAtOutput,sites,n
    <2>decoded. locations[r]=DecodedLocatedDeclaration(sites,slots[r])
        BY ONLY PhysicalScopedDeclarationsAtOutput(route),<1>emission,Lowered(p,ir),(p \in SeedInputs),
            (r \in AuthoredReads(p)),SMT DEF PhysicalScopedDeclarationsAtOutput,locations,slots,side,sites
    <2>slot. slots[r]=AuthoredDeclaration(r.writes,n,r.key)
        BY ONLY SeedReadOrigins(OriginSide(route),Emit),<1>domain,Emit(p,ir,out),Lowered(p,ir),
            (p \in SeedInputs),(r \in AuthoredReads(p)),SMT DEF SeedReadOrigins,slots,side,n
    <2>valid. /\ r.writes \in Seq(keys) /\ n \in 0..Len(r.writes) /\ r.key \in keys
        BY ONLY <2>sites,SMT DEF LocatedReadScope,ReadScope,keys,n
    <2>prefix. slots[r]=PrefixBindings(keys,r.writes,n)[r.key]
        BY ONLY <2>valid,<2>slot,PrefixBindingsSelectLastWrite,SMT
    <2>location. DecodedLocatedDeclaration(sites,slots[r])=
                    LocatedDeclaration(r,AuthoredDeclaration(r.writes,n,r.key))
        BY ONLY <2>sites,<2>prefix,DecodedOperandNamesItsAuthoredLocation,SMT DEF keys,n
    <2>. QED BY ONLY <2>sites,<2>decoded,<2>location,SMT DEF n
<1>. QED BY ONLY <1>domain,<1>identity,SMT DEF locations,side

SeedRoutePhysicalBindings(route) ==
    /\ StaticDeclarationAtOutput(route)
    /\ PhysicalScopedDeclarationsAtOutput(route)
    /\ PhysicalDeclarationSitesAtOutput(route)
    /\ PhysicalEmitterOperations(route)
    /\ PhysicalReadBindings(route)
    /\ CheckedAdditionBindings(route)
    /\ LiteralAndConstructorBindings(route)
    /\ \A input \in SeedInputs : \A ir,out :
          Lowered(input,ir) /\ Emits(route,input,ir,out) =>
            PhysicalProductBindings(route,input,ir,out)

SeedTLAPhysicalBindings == SeedRoutePhysicalBindings("configuredTLA")
SeedSwiftPhysicalBindings == SeedRoutePhysicalBindings("swift")

THEOREM RelatedPhysicalProductHasIRObservation ==
    ASSUME NEW route \in SeedRoutes, NEW input \in SeedInputs, NEW ir, NEW out,
           Lowered(input,ir), Emits(route,input,ir,out), PhysicalProductBindings(route,input,ir,out),
           SeedRunAndObservationBinding, SeedBlockExecution, ReachedExpressionsAgree(route,input,ir,out)
    PROVE Seen(route,input,out) = IRObs(input,ir)
PROOF
<1>init. ReturnedInitial(route,input,out)=IRInitial(input,ir)
    BY SMT DEF PhysicalProductBindings,InitialAndBranchBindings,ReachedExpressionsAgree
<1>edges. ReturnedEdges(route,input,out)=IREdges(input,ir)
    BY SMT DEF PhysicalProductBindings,InitialAndBranchBindings,CatalogAndEdgeBindings,ReachedExpressionsAgree
<1>controls. /\ ReturnedControl(route,input,out)=IRControl(input,ir)
              /\ SelectedReports(route,input,out)=IRReports(input,ir)
    BY SMT DEF PhysicalProductBindings,ControlAndCheckBindings
<1>calls. \A e \in EntryStates(input) :
                ReturnedCandidates(route,input,out,e) = IRCandidates(input,ir,e)
    BY SMT DEF PhysicalProductBindings,ObservationBindings,BackendInvocations
<1>steps. \A e \in EntryStates(input) : \A inv \in IRCandidates(input,ir,e) :
                ReturnedStep(route,input,out,e,inv) = IRActionAt(input,ir,ActionQuery(input,e,inv))
    BY <1>edges,ActualReturnedBranchPreservesSuccessAndFirstFailure,SMT
       DEF PhysicalProductBindings,ObservationBindings,SeedBlockIRStep,BlockStepWithFrame
<1>. QED BY <1>init,<1>steps,<1>controls,<1>calls,SMT
       DEF PhysicalProductBindings,ObservationBindings,SeedRunAndObservationBinding

THEOREM SeedRouteContracts ==
    ASSUME NEW route \in SeedRoutes, SharedResolvedOperandBindings,
           ReachedExpressionShape, SeedRunAndObservationBinding, SeedBlockExecution, SeedRoutePhysicalBindings(route)
    PROVE /\ PhysicalEmissionReturns(route)
          /\ \A input \in SeedInputs : \A ir,out : Lowered(input,ir) /\ Emits(route,input,ir,out)
                    => Seen(route,input,out) = IRObs(input,ir)
PROOF
<1>covers. PhysicalEmissionReturns(route)
    BY ActualEmissionOperationsReachAReturn DEF SeedRoutePhysicalBindings
<1>matches. \A input \in SeedInputs : \A ir,out : Lowered(input,ir) /\ Emits(route,input,ir,out)
                    => Seen(route,input,out) = IRObs(input,ir)
    BY ReturnedExpressionsPreserveReachedValuesAndFailures,RelatedPhysicalProductHasIRObservation,SMT
       DEF SeedRoutePhysicalBindings
<1>. QED BY <1>covers,<1>matches

THEOREM SeedTLABackendContracts ==
    ASSUME SharedResolvedOperandBindings, ReachedExpressionShape, SeedRunAndObservationBinding, SeedBlockExecution, SeedTLAPhysicalBindings
    PROVE /\ BackendCoversLoweredSeed(EmittedTLA)
          /\ BackendPreservesSeedIR(EmittedTLA,TLAObs)
    BY SeedRouteContracts,SMT DEF SeedTLAPhysicalBindings,SeedRoutes,
       BackendCoversLoweredSeed,BackendPreservesSeedIR,Emits,Seen,PhysicalEmissionReturns

THEOREM EmittedCFGSelectsTheIRBehaviorAndChecks ==
    ASSUME SeedTLAPhysicalBindings
    PROVE ConfiguredTLASelectsRequestedBehavior
    BY SMT DEF ConfiguredTLASelectsRequestedBehavior,SeedTLAPhysicalBindings,SeedRoutePhysicalBindings,
       PhysicalProductBindings,CFGSelectionBindings,ControlAndCheckBindings,ObservationBindings,Emits

THEOREM SeedSwiftBackendContracts ==
    ASSUME SharedResolvedOperandBindings, ReachedExpressionShape, SeedRunAndObservationBinding, SeedBlockExecution, SeedSwiftPhysicalBindings
    PROVE /\ BackendCoversLoweredSeed(EmittedSwift)
          /\ BackendPreservesSeedIR(EmittedSwift,SwiftObs)
    BY SeedRouteContracts,SMT DEF SeedSwiftPhysicalBindings,SeedRoutes,
       BackendCoversLoweredSeed,BackendPreservesSeedIR,Emits,Seen,PhysicalEmissionReturns

THEOREM GeneratedPublicRoutesUseThePreservedVisitorAndCommitPolicy ==
    ASSUME SeedSwiftPhysicalBindings
    PROVE SwiftPublicRoutesPreserveIR
    BY ActualSendPreservesIRSelectionAndCommit,SMT
       DEF SwiftPublicRoutesPreserveIR,SeedSwiftPhysicalBindings,SeedRoutePhysicalBindings,
           PhysicalProductBindings,SwiftEntryBindings,VisitorAndSendBindings,Emits,
           Send!InvocationObservations,Send!PublicObservation,Send!Image,Send!AuthoredTargets,Send!Targets,Range
====
