-------------------------- MODULE SeedCompilerPreservation --------------------------
EXTENDS SeedBackendOutputs, SeedPrimitiveBindings

\* Compile the same authored input through the shared production passes.
\* Each backend owns its additional API observations and its own actual return.
THEOREM SharedCompilerSuppliesBackendInputs ==
    ASSUME SharedSeedOperations
    PROVE /\ SeedLoweringCoversInputs /\ SeedIRPreservesAuthoredMeaning
          /\ SharedResolvedOperandBindings /\ ReachedExpressionShape
          /\ SeedRunAndObservationBinding /\ SeedBlockExecution
    BY SharedSeedOperationsSupplyCompilerAndReadContracts,SharedExpressionStructureSuppliesBackendRanks
       DEF SharedResolvedOperandBindings,SharedSeedOperations

THEOREM ConfiguredSeedCompilerPreservesAuthoredMeaning ==
    ASSUME SharedSeedOperations, SeedTLAPhysicalBindings
    PROVE /\ SeedTLATranslationPreservesMeaning /\ ConfiguredTLASelectsRequestedBehavior
          /\ SeedLocatedReadOrigins("tla",EmittedTLA)
PROOF
<1>shared. /\ SeedLoweringCoversInputs /\ SeedIRPreservesAuthoredMeaning
           /\ SharedResolvedOperandBindings /\ ReachedExpressionShape
           /\ SeedRunAndObservationBinding /\ SeedBlockExecution
    BY SharedCompilerSuppliesBackendInputs
<1>tla. /\ BackendCoversLoweredSeed(EmittedTLA) /\ BackendPreservesSeedIR(EmittedTLA,TLAObs)
    BY <1>shared, SeedTLABackendContracts
<1>origin. /\ SeedReadOrigins("tla",EmittedTLA)
           /\ SeedLocatedReadOrigins("tla",EmittedTLA)
    <2>assignment. SeedAssignmentReturn
        BY ONLY SharedSeedOperations,PTL DEF SharedSeedOperations,SeedNonPrimitiveOperations,SeedNonDeclarationOperations
    <2>physical. StaticDeclarationAtOutput("configuredTLA")
        BY DEF SeedTLAPhysicalBindings,SeedRoutePhysicalBindings
    <2>route. "configuredTLA" \in SeedRoutes BY SMT DEF SeedRoutes
    <2>emit. \A p,ir,out : EmittedTLA(p,ir,out)=Emits("configuredTLA",p,ir,out)
        BY SMT DEF Emits
    <2>identity. SeedReadOrigins(OriginSide("configuredTLA"),EmittedTLA)
        BY ONLY <2>route,<2>emit,<2>assignment,<2>physical,EmittedDeclarationHasItsAuthoredOrigin,Isa
    <2>scopes. PhysicalScopedDeclarationsAtOutput("configuredTLA")
        BY ONLY SeedTLAPhysicalBindings DEF SeedTLAPhysicalBindings,SeedRoutePhysicalBindings
    <2>sites. PhysicalDeclarationSitesAtOutput("configuredTLA")
        BY ONLY SeedTLAPhysicalBindings DEF SeedTLAPhysicalBindings,SeedRoutePhysicalBindings
    <2>located. SeedLocatedReadOrigins(OriginSide("configuredTLA"),EmittedTLA)
        BY ONLY <2>route,<2>emit,<2>identity,<2>scopes,<2>sites,EmittedDeclarationHasItsAuthoredLocation,Isa
    <2>. QED BY ONLY <2>identity,<2>located,SMT DEF OriginSide
<1>. QED BY <1>origin,<1>shared,<1>tla,SeedBackendContractsCompose,EmittedCFGSelectsTheIRBehaviorAndChecks
         DEF SeedTLATranslationPreservesMeaning

THEOREM GeneratedSeedCompilerPreservesAuthoredMeaning ==
    ASSUME SharedSeedOperations, SeedSwiftPhysicalBindings
    PROVE /\ SeedSwiftTranslationPreservesMeaning /\ SwiftPublicRoutesPreserveIR
          /\ SeedLocatedReadOrigins("swift",EmittedSwift)
PROOF
<1>shared. /\ SeedLoweringCoversInputs /\ SeedIRPreservesAuthoredMeaning
           /\ SharedResolvedOperandBindings /\ ReachedExpressionShape
           /\ SeedRunAndObservationBinding /\ SeedBlockExecution
    BY SharedCompilerSuppliesBackendInputs
<1>swift. /\ BackendCoversLoweredSeed(EmittedSwift) /\ BackendPreservesSeedIR(EmittedSwift,SwiftObs)
    BY <1>shared, SeedSwiftBackendContracts
<1>origin. /\ SeedReadOrigins("swift",EmittedSwift)
           /\ SeedLocatedReadOrigins("swift",EmittedSwift)
    <2>assignment. SeedAssignmentReturn
        BY ONLY SharedSeedOperations,PTL DEF SharedSeedOperations,SeedNonPrimitiveOperations,SeedNonDeclarationOperations
    <2>physical. StaticDeclarationAtOutput("swift")
        BY DEF SeedSwiftPhysicalBindings,SeedRoutePhysicalBindings
    <2>route. "swift" \in SeedRoutes BY SMT DEF SeedRoutes
    <2>emit. \A p,ir,out : EmittedSwift(p,ir,out)=Emits("swift",p,ir,out)
        BY SMT DEF Emits
    <2>identity. SeedReadOrigins(OriginSide("swift"),EmittedSwift)
        BY ONLY <2>route,<2>emit,<2>assignment,<2>physical,EmittedDeclarationHasItsAuthoredOrigin,Isa
    <2>scopes. PhysicalScopedDeclarationsAtOutput("swift")
        BY ONLY SeedSwiftPhysicalBindings DEF SeedSwiftPhysicalBindings,SeedRoutePhysicalBindings
    <2>sites. PhysicalDeclarationSitesAtOutput("swift")
        BY ONLY SeedSwiftPhysicalBindings DEF SeedSwiftPhysicalBindings,SeedRoutePhysicalBindings
    <2>located. SeedLocatedReadOrigins(OriginSide("swift"),EmittedSwift)
        BY ONLY <2>route,<2>emit,<2>identity,<2>scopes,<2>sites,EmittedDeclarationHasItsAuthoredLocation,Isa
    <2>. QED BY ONLY <2>identity,<2>located,SMT DEF OriginSide
<1>. QED BY <1>origin,<1>shared,<1>swift,SeedBackendContractsCompose,GeneratedPublicRoutesUseThePreservedVisitorAndCommitPolicy
         DEF SeedSwiftTranslationPreservesMeaning

THEOREM SeedCompilerContractsSupplyBothTranslations ==
    ASSUME SharedSeedOperations, SeedTLAPhysicalBindings, SeedSwiftPhysicalBindings
    PROVE /\ SeedTLATranslationPreservesMeaning /\ SeedSwiftTranslationPreservesMeaning
          /\ ConfiguredTLASelectsRequestedBehavior /\ SwiftPublicRoutesPreserveIR
          /\ SeedLocatedReadOrigins("tla",EmittedTLA) /\ SeedLocatedReadOrigins("swift",EmittedSwift)
    BY ConfiguredSeedCompilerPreservesAuthoredMeaning, GeneratedSeedCompilerPreservesAuthoredMeaning

THEOREM ActualSeedProductsAgreeThroughTheAuthoredInput ==
    ASSUME SharedSeedOperations, SeedTLAPhysicalBindings, SeedSwiftPhysicalBindings,
           NEW input \in SeedInputs, NEW tlaIR, NEW swiftIR, NEW tla, NEW swift,
           Lowered(input,tlaIR), EmittedTLA(input,tlaIR,tla),
           Lowered(input,swiftIR), EmittedSwift(input,swiftIR,swift)
    PROVE TLAObs(input,tla) = SwiftObs(input,swift)
    BY SeedCompilerContractsSupplyBothTranslations,TwoSeedTranslationsAgreeOnTheSameInput
=============================================================================
