----------------------- MODULE ArbitraryProgramPreservation -----------------------
EXTENDS WholeLanguagePreservation

THEOREM EachAcceptedInputConsumesItsOwnInitializationDomain ==
    ASSUME RegistrationDeclarationOperations, SeedNonDeclarationOperations,
           SeedPrimitiveConstructorCoverage, SeedPrimitiveAdapterBindings,
           SeedTLAPhysicalBindings, SeedSwiftPhysicalBindings,
           WholeLanguageOperationBindings, FrontendAccepts(Revision,AuthoredInput)
    PROVE /\ AuthoredInput \in Accepted
          /\ ArithmeticDomainMatchesAcceptance
          /\ \E packet : CompilerReturns(Revision,AuthoredInput,packet)
          /\ EveryAcceptedSpecPreservesMeaning
PROOF
<1>input. AuthoredInput \in Accepted
    BY ONLY FrontendAccepts(Revision,AuthoredInput),SMT DEF Accepted,Inputs
<1>domain. ArithmeticDomainMatchesAcceptance
    BY ONLY IsaM("rule refl") DEF ArithmeticDomainMatchesAcceptance,ArithmeticInputs
<1>bindings. WholeLanguageLocalBindings
    BY ONLY WholeLanguageOperationBindings,<1>domain,PTL DEF WholeLanguageLocalBindings
<1>composition. EveryAcceptedSpecPreservesMeaning
    BY RegistrationDeclarationOperations, SeedNonDeclarationOperations,
       SeedPrimitiveConstructorCoverage, SeedPrimitiveAdapterBindings,
       SeedTLAPhysicalBindings, SeedSwiftPhysicalBindings, <1>bindings,
       CompleteCompilerArgument
<1>return. \E packet : CompilerReturns(Revision,AuthoredInput,packet)
    BY ONLY <1>input,<1>composition,SMT
        DEF EveryAcceptedSpecPreservesMeaning,CompilationIsTotal,Returns
<1>. QED BY ONLY <1>input,<1>domain,<1>return,<1>composition,PTL

=============================================================================
