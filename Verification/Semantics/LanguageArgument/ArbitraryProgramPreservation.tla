----------------------- MODULE ArbitraryProgramPreservation -----------------------
EXTENDS WholeLanguagePreservation

\* A free module constant ranges over all source inputs. Nothing about its
\* declaration count, compiler result, or choice of backend is assumed.
CONSTANT AuthoredInput
DeclarationKeys(input) == {Decls(input)[i] : i \in DOMAIN Decls(input)}
ArithmeticCase == IF FrontendAccepts(Revision,AuthoredInput) /\ InitialUsesArithmetic(AuthoredInput)
                  THEN {AuthoredInput} ELSE {}

Program == INSTANCE WholeLanguagePreservation WITH
    Inputs <- {AuthoredInput}, ArithmeticInputs <- ArithmeticCase,
    InitializationKeys <- DeclarationKeys(AuthoredInput)

THEOREM EachAcceptedInputConsumesItsOwnInitializationDomain ==
    ASSUME RegistrationDeclarationOperations, SeedNonDeclarationOperations,
           SeedPrimitiveConstructorCoverage, SeedPrimitiveAdapterBindings,
           SeedTLAPhysicalBindings, SeedSwiftPhysicalBindings,
           Program!WholeLanguageOperationBindings, FrontendAccepts(Revision,AuthoredInput)
    PROVE /\ AuthoredInput \in Program!Accepted
          /\ Program!ArithmeticDomainMatchesAcceptance
          /\ \E packet : CompilerReturns(Revision,AuthoredInput,packet)
          /\ Program!EveryAcceptedSpecPreservesMeaning
PROOF
<1>input. AuthoredInput \in Program!Accepted
    BY ONLY FrontendAccepts(Revision,AuthoredInput),SMT DEF Program!Accepted
<1>domain. Program!ArithmeticDomainMatchesAcceptance
    BY ONLY SMT DEF Program!ArithmeticDomainMatchesAcceptance,Program!Accepted,ArithmeticCase
<1>bindings. Program!WholeLanguageLocalBindings
    BY ONLY Program!WholeLanguageOperationBindings,<1>domain,PTL DEF Program!WholeLanguageLocalBindings
<1>composition. Program!EveryAcceptedSpecPreservesMeaning
    BY RegistrationDeclarationOperations, SeedNonDeclarationOperations,
       SeedPrimitiveConstructorCoverage, SeedPrimitiveAdapterBindings,
       SeedTLAPhysicalBindings, SeedSwiftPhysicalBindings, <1>bindings,
       Program!CompleteCompilerArgument
<1>return. \E packet : CompilerReturns(Revision,AuthoredInput,packet)
    BY ONLY <1>input,<1>composition,SMT
        DEF Program!EveryAcceptedSpecPreservesMeaning,Program!CompilationIsTotal,Program!Returns
<1>. QED BY ONLY <1>input,<1>domain,<1>return,<1>composition,PTL

=============================================================================
