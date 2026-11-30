--------------------------- MODULE SwiftBuilderPreservation ---------------------------
EXTENDS ArbitraryProgramPreservation, SwiftBuilderInvocation

\* For the selected dynamic call, obtain its normal/abrupt observation
\* through the same relation that the arbitrary-input capstone consumes.
SelectedContinuation(input) == [p \in {input} |-> CompilerOutcome(Revision, p)]

THEOREM ReachedBuilderReceiverSuppliesItsAcceptedInput ==
    ASSUME NEW context, NEW builder, NEW assemble, NEW spec,
           builder.kind = "returned",
           assemble[builder.value] = [kind |-> "returned", value |-> spec],
           AuthoredInput = BuilderInput(context, spec),
           RegistrationDeclarationOperations, SeedNonDeclarationOperations,
           SeedPrimitiveConstructorCoverage, SeedPrimitiveAdapterBindings,
           SeedTLAPhysicalBindings, SeedSwiftPhysicalBindings,
           WholeLanguageOperationBindings, FrontendAccepts(Revision, AuthoredInput)
    PROVE LET invocation == BuilderInvocation(context, builder, assemble, SelectedContinuation(AuthoredInput))
              outcome == CompilerOutcome(Revision, AuthoredInput)
          IN /\ invocation = [entries |-> <<AuthoredInput>>, outcome |-> outcome]
             /\ InvocationPackets(invocation) = <<outcome.value>>
             /\ PacketBindsActualProducts(AuthoredInput, outcome.value)
             /\ EveryAcceptedSpecPreservesMeaning
<1> DEFINE invocation == BuilderInvocation(context, builder, assemble, SelectedContinuation(AuthoredInput))
           outcome == CompilerOutcome(Revision, AuthoredInput)
<1>entered. invocation =
                [entries |-> <<AuthoredInput>>, outcome |-> SelectedContinuation(AuthoredInput)[AuthoredInput]]
    BY StrictBuilderCallEntersCompileWithTheReturnedReceiver, SMT DEF invocation
<1>receiver. invocation = [entries |-> <<AuthoredInput>>, outcome |-> outcome]
    BY <1>entered, SMT DEF SelectedContinuation, outcome
<1>preserves. /\ AuthoredInput \in Accepted
              /\ \E packet : CompilerReturns(Revision, AuthoredInput, packet)
              /\ EveryAcceptedSpecPreservesMeaning
    BY EachAcceptedInputConsumesItsOwnInitializationDomain, SMT
<1>returns. outcome.kind = "returned"
    BY <1>preserves, SMT DEF CompilerReturns, outcome
<1>belongs. Returns(AuthoredInput, outcome.value)
    BY <1>returns, SMT DEF Returns, CompilerReturns, outcome
<1>allReturns. EveryReturnBindsItsProducts
    BY ONLY <1>preserves, PTL DEF EveryAcceptedSpecPreservesMeaning
<1>products. PacketBindsActualProducts(AuthoredInput, outcome.value)
    BY ONLY <1>preserves, <1>belongs, <1>allReturns, SMT DEF EveryReturnBindsItsProducts
<1>observed. InvocationPackets(invocation) = <<outcome.value>>
    BY <1>receiver, <1>returns, SMT DEF InvocationPackets
<1>. QED BY <1>receiver, <1>observed, <1>preserves, <1>products DEF invocation, outcome

====
