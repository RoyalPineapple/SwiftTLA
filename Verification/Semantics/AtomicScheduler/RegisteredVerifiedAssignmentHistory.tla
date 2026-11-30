---- MODULE RegisteredVerifiedAssignmentHistory ----
EXTENDS NormalVerifiedAssignmentHistory, ResolverAssignmentEntry

LOCAL LoweredSlot(actions,layout,i,Bindings(_,_),Body(_,_)) ==
    LET id == layout[i].id
    IN [id |-> id, bindings |-> Bindings(actions[i],id), body |-> Body(actions[i],id)]

THEOREM TheRegisteredBlockSuppliesBothCertifiedHistories ==
    ASSUME NEW check, NEW before \in AssignmentBindings, ComparedAssignmentOutputChecks(check,before),
           NEW actions, NEW layout, DOMAIN actions=DOMAIN layout, NEW i \in DOMAIN actions,
           NEW context, context.importCount \in Nat,
           NEW sourceDefs, NEW start \in Nat,
           SourceAssignmentEntry(actions[i].body,sourceDefs,Len(check.rows),start),
           NEW targetIDs, NEW walk, NEW walkSteps,
           ActualReturnedCompiledAction(actions[i],targetIDs,walk,walkSteps,LoweredSlot(actions,layout,i,ResolverBindings,ResolverBody)),
           NEW second, NEW parameters, NEW steps, NEW comparison, NEW observations,
           ActualVerifierNormalReturn(ResolverOriginalActionArguments(actions,layout,ResolverBindings,ResolverBody,context)[i].body,
               second,parameters,steps,comparison,observations,check.definitions)
    PROVE ComparedBlockHistories(check,before,comparison,start)
PROOF
<1>. DEFINE returned == LoweredSlot(actions,layout,i,ResolverBindings,ResolverBody)
            argument == ResolverOriginalActionArguments(actions,layout,ResolverBindings,ResolverBody,context)[i]
<1>same. argument=returned
    BY ONLY (DOMAIN actions=DOMAIN layout),(i \in DOMAIN actions),(context.importCount \in Nat),
        VerifyResolvedReceivesTheActionReturnedAtItsLoweringIndex,Zenon,SMT DEF argument,returned,LoweredSlot
<1>checked. ActualVerifierNormalReturn(returned.body,second,parameters,steps,comparison,observations,check.definitions)
    BY ONLY <1>same,ActualVerifierNormalReturn(ResolverOriginalActionArguments(actions,layout,ResolverBindings,ResolverBody,context)[i].body,
        second,parameters,steps,comparison,observations,check.definitions),SMT DEF argument
<1>. QED BY ONLY <1>checked,(before \in AssignmentBindings),ComparedAssignmentOutputChecks(check,before),
    (start \in Nat),SourceAssignmentEntry(actions[i].body,sourceDefs,Len(check.rows),start),
    ActualReturnedCompiledAction(actions[i],targetIDs,walk,walkSteps,LoweredSlot(actions,layout,i,ResolverBindings,ResolverBody)),
    TheActualComparedBlockSuppliesBothCertifiedHistories,IsaM("blast") DEF returned
====
