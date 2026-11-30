---------------------- MODULE WholeLanguagePreservation ----------------------
EXTENDS SeedCompilerPreservation, SeedFrontendRegistration

\* Proof target and composition interface. Constants that interpret production
\* operations still need an actual-source interpretation and proof at Revision.
CONSTANTS Revision, Inputs, FrontendAccepts(_, _), CompilerReturns(_, _, _),
          ActualIR(_, _, _, _), ActualSwift(_, _, _, _), ActualTLAAndCFG(_, _, _, _, _),
          DecodedPacket(_, _, _), SourceJudgments(_), Derivation(_, _),
          ActualAcceptanceCases(_), BoundAcceptanceCase(_, _, _),
          DerivationChildren(_, _), ConstructorRules, RuleAt(_, _), RouteRank(_, _),
          ScopeAndPlacementPreserved(_, _, _)

Accepted == {p \in Inputs : FrontendAccepts(Revision,p)}
Returns(p,packet) == CompilerReturns(Revision,p,packet)
CompilationIsTotal == \A p \in Accepted : \E packet : Returns(p,packet)

\* Each node belongs to the independently described declaration and scope
\* derivation. Synthesized nodes must be owned by the rule that creates them.
AcceptanceDerivation(p,d) ==
    /\ d.root \in d.nodes
    /\ d.nodes = SourceJudgments(p)
    /\ \A q \in d.nodes :
          /\ RouteRank(p,q) \in Nat
          /\ RuleAt(p,q) \in ConstructorRules
          /\ DerivationChildren(p,q) \subseteq d.nodes
          /\ \A child \in DerivationChildren(p,q) : RouteRank(p,child) < RouteRank(p,q)
          /\ ScopeAndPlacementPreserved(p,d,q)
FrontendRoutesCoverAccepted ==
    \A p \in Accepted : \E d, branch :
       /\ branch \in ActualAcceptanceCases(Revision)
       /\ BoundAcceptanceCase(Revision,p,branch)
       /\ Derivation(p,d)
       /\ AcceptanceDerivation(p,d)

\* Membership in Returns comes from the real invocation. Matching bytes
\* alone neither interpret a packet nor identify the configuration selected.
PacketBindsActualProducts(p,packet) ==
    /\ packet.revision = Revision
    /\ ActualIR(Revision,p,packet,packet.ir)
    /\ ActualSwift(Revision,p,packet,packet.swift)
    /\ ActualTLAAndCFG(Revision,p,packet,packet.tla,packet.cfg)
    /\ DecodedPacket(Revision,p,packet)
EveryReturnBindsItsProducts ==
    \A p \in Accepted : \A packet : Returns(p,packet) => PacketBindsActualProducts(p,packet)

CONSTANTS Keys, Values, FailureValues, UpdateValues, NoPropertyHandle,
          ExprQueries(_), Family(_, _), Needs(_, _), Rank(_, _), Meaning(_, _), Observed(_, _, _),
          RankedQueries(_), OtherQueries(_), Modes(_, _), AllowedReports(_, _, _, _),
          ActualReports(_, _, _, _), OperatorAt(_, _), LeftQuery(_, _), RightQuery(_, _, _),
          PhysicalLeftQuery(_, _, _), PhysicalRightQuery(_, _, _, _), SequenceElements,
          FinishPrimitive(_, _, _, _), MinInt, MaxInt, ExpressionPhysicalPrimitive(_, _, _, _),
          SourceEvaluation(_, _), ActualEvaluation(_, _, _), EvaluationRelation(_, _, _, _)
CONSTANTS DivisorQuery(_,_), DividendQuery(_,_,_), OutputDivisor(_,_,_), OutputDividend(_,_,_,_),
          CompletedDivision(_,_,_,_), FiniteBooleanQueries(_), QuantifierDomain(_,_),
          PredicateAt(_,_,_), OutputQuantifierDomain(_,_,_), OutputPredicateAt(_,_,_,_),
          QuantifierMembers(_,_,_), BooleanValues(_), BooleanDomainValues(_),
          FiniteFoldQueries(_), SourceFold(_,_), ReturnedFold(_,_,_), SingleFoldAnswer(_),
          FoldSequenceQuery(_,_), EmittedFoldSequence(_,_,_), FoldBaseQuery(_,_,_), EmittedFoldBase(_,_,_,_),
          FoldCallQuery(_,_,_,_,_), EmittedFoldCall(_,_,_,_,_,_)
\* Absence in the mathematical view of a Swift Optional. Each physical
\* decoder still has to distinguish .none from every returned .some value.
NoFailure == CHOOSE x : x \notin FailureValues
NoInitialSite == CHOOSE x : x \notin Keys

THEOREM OptionalAbsenceIsOutsideThePayloadDomains ==
    /\ NoFailure \notin FailureValues /\ NoInitialSite \notin Keys
    BY NoSetContainsEverything DEF NoFailure, NoInitialSite

Expr == INSTANCE ExpressionConstructorExecution
    WITH Programs <- Accepted, Compile <- Returns, Queries <- ExprQueries,
         PhysicalPrimitive <- ExpressionPhysicalPrimitive

CONSTANTS ArithmeticInputs, Decls(_), ReadsOf(_), EntryOf(_), Ordinal(_, _), EvalAt(_, _, _),
          SelectAt(_, _), ReturnedOrder(_), PhysicalStage(_, _, _), PhysicalResult(_, _),
          HiddenKeys(_), TerminalBranches(_, _), ScheduleTrace(_), LayoutOrder(_),
          RequiredIDs(_, _), RefinedInitializers(_), SlotKey(_, _, _), SlotOrdinal(_, _, _),
          SlotOutcome(_, _, _, _)
CONSTANTS RequirementNodes(_,_), InitialFailureOutput(_), RecordPrefixOrder(_,_), LayoutNames(_),
          RecordSite(_,_), RecordPayload(_,_)
InitializerKeys(p) == {Decls(p)[i] : i \in DOMAIN Decls(p)}
AbsentInitializerSite(p) == CHOOSE x : x \notin InitializerKeys(p)
Init(p) == INSTANCE ArithmeticInitializationPreservation
    WITH Inputs <- {p}, Keys <- InitializerKeys(p), NoInitialSite <- AbsentInitializerSite(p)

THEOREM InitializerAbsenceIsOutsideThisProgram ==
    ASSUME NEW p
    PROVE /\ NoFailure \notin FailureValues /\ AbsentInitializerSite(p) \notin InitializerKeys(p)
    BY ONLY OptionalAbsenceIsOutsideThePayloadDomains,NoSetContainsEverything,Zenon DEF AbsentInitializerSite

ArithmeticInitializationPreserved ==
    \A p \in ArithmeticInputs : Init(p)!ArithmeticInitializationPreserved

CONSTANTS AuthoredStates(_), RuntimeStates(_, _), StateView(_, _, _), AuthoredInvocations(_, _),
          AuthoredOwner(_, _), Catalog(_, _), Candidates(_, _, _), SelectedIndex(_, _, _, _),
          ProducedBody(_, _, _), SiteQuery(_, _, _), EntryQuery(_, _, _), Queries(_), Children(_, _),
          QueryRank(_, _), Constructor(_, _), SourceAction(_, _), BodyOutcome(_, _, _, _),
          InterpretNode(_, _, _), RuntimeObservation(_, _, _, _),
          SourceInitial(_), RuntimeInitial(_, _), InitialErrors(_, _), RawTargets(_, _, _, _),
          PublicReply(_, _, _), MachineVisitorYields(_, _, _), AuthoredYields(_, _, _),
          SourceRuns(_), ProductRuns(_, _), Silent(_, _, _, _), StepFailures(_, _, _, _),
          DecodeLabel(_, _, _), AdminRank(_, _, _), FairObligations(_), SourceEnabled(_, _, _),
          SourceTaken(_, _, _), ProductEnabled(_, _, _, _), ProductTaken(_, _, _, _), FairKind(_, _)
CONSTANTS FrameAt(_,_), GuardAt(_,_), CompiledFrameAt(_,_,_), CompiledGuardAt(_,_,_),
          ArmAt(_,_,_), CompiledArmAt(_,_,_,_), SourceGraph(_), PhysicalGraph(_,_)
Machine == INSTANCE ActionControlPreservation
    WITH Programs <- Accepted, CompileMachine <- Returns,
         Invocations <- AuthoredInvocations, VisitorYields <- MachineVisitorYields
Checking == INSTANCE SelectedCheckingPreservation

\* The shared Swift initialization route is only valid if both public
\* dispatch and checker entry use that initialized machine.
Side(route) ==
    IF route \in {"swiftPublicDispatch","swiftCheckerVisitor"} THEN "swift" ELSE route
CONSTANTS RouteUsesInitialization(_, _, _), OtherInitialResult(_, _), InitialUsesArithmetic(_),
          CompleteOtherInitialization(_, _)
ArithmeticDomainMatchesAcceptance ==
    ArithmeticInputs = {p \in Accepted : InitialUsesArithmetic(p)}
ArithmeticEntriesOnTheSameReturn ==
    \A p \in ArithmeticInputs : \A packet : Returns(p,packet) =>
      \A order : Init(p)!AuthoredInitializerOrder(p,order) =>
        /\ SourceInitial(p) =
           Init(p)!CompleteInitialObservation(p,Init(p)!AuthoredInitializerPrefix(p,order,Len(order)))
        /\ \A route \in Machine!MachineRoutes :
          /\ RouteUsesInitialization(packet,route,Side(route))
          /\ RuntimeInitial(packet,route) \subseteq RuntimeStates(packet,route)
          /\ Machine!ViewImage(packet,route,RuntimeInitial(packet,route)) =
                 PhysicalResult(packet,Side(route)).states
          /\ InitialErrors(packet,route) = PhysicalResult(packet,Side(route)).failures

\* M7 must replace CompleteOtherInitialization with a child theorem for each
\* remaining initializer constructor and its reached query environments.
OtherEntriesOnTheSameReturn ==
    \A p \in Accepted \ ArithmeticInputs : \A packet : Returns(p,packet) =>
      /\ CompleteOtherInitialization(p,packet)
      /\ \A route \in Machine!MachineRoutes :
        /\ RouteUsesInitialization(packet,route,Side(route))
        /\ RuntimeInitial(packet,route) \subseteq RuntimeStates(packet,route)
        /\ Machine!ViewImage(packet,route,RuntimeInitial(packet,route)) =
               OtherInitialResult(packet,Side(route)).states
        /\ InitialErrors(packet,route) = OtherInitialResult(packet,Side(route)).failures
        /\ OtherInitialResult(packet,Side(route)) = SourceInitial(p)

THEOREM InitializerRoutesSupplyTheActualMachineEntry ==
    ASSUME ArithmeticDomainMatchesAcceptance, ArithmeticInitializationPreserved,
           ArithmeticEntriesOnTheSameReturn, OtherEntriesOnTheSameReturn
    PROVE Machine!InitialObservationHandoff
PROOF
<1>. SUFFICES ASSUME NEW p \in Accepted, NEW packet, Returns(p,packet), NEW route \in Machine!MachineRoutes
    PROVE /\ RuntimeInitial(packet,route) \subseteq RuntimeStates(packet,route)
          /\ Machine!ViewImage(packet,route,RuntimeInitial(packet,route)) = SourceInitial(p).states
          /\ InitialErrors(packet,route) = SourceInitial(p).failures
    BY DEF Machine!InitialObservationHandoff
<1>arithmetic. CASE p \in ArithmeticInputs
    <2>initial. Init(p)!ArithmeticInitializationPreserved
        BY ONLY <1>arithmetic,ArithmeticInitializationPreserved,SMT DEF ArithmeticInitializationPreserved
    <2>order. PICK order : Init(p)!AuthoredInitializerOrder(p,order)
        BY ONLY <2>initial,SMT DEF Init!ArithmeticInitializationPreserved
    <2>same. LET side == Side(route)
             IN /\ SourceInitial(p)=Init(p)!CompleteInitialObservation(p,Init(p)!AuthoredInitializerPrefix(p,order,Len(order)))
                /\ RuntimeInitial(packet,route) \subseteq RuntimeStates(packet,route)
                /\ Machine!ViewImage(packet,route,RuntimeInitial(packet,route))=PhysicalResult(packet,side).states
                /\ InitialErrors(packet,route)=PhysicalResult(packet,side).failures
        BY ONLY <1>arithmetic,<2>order,Returns(p,packet),(route \in Machine!MachineRoutes),
            ArithmeticEntriesOnTheSameReturn,SMT DEF ArithmeticEntriesOnTheSameReturn
    <2>route. Side(route) \in Init(p)!InitializationBackends
        BY ONLY (route \in Machine!MachineRoutes),SMT DEF Side,Machine!MachineRoutes,Init!InitializationBackends
    <2>. QED BY ONLY <2>initial,<2>order,<2>same,<2>route,Returns(p,packet),
             InitializerAbsenceIsOutsideThisProgram,Init(p)!ReturnedInitialStatesAndFailuresSupplyTheMachineEntry,SMT DEF Machine!ViewImage
<1>other. CASE p \notin ArithmeticInputs
    BY ONLY <1>other,(p \in Accepted),Returns(p,packet),(route \in Machine!MachineRoutes),
        OtherEntriesOnTheSameReturn,SMT DEF OtherEntriesOnTheSameReturn
<1>. QED BY ONLY <1>arithmetic,<1>other,IsaM("blast")

\* M5. The seed relation uses a pinned earlier compiler, not CompilerReturns
\* at Revision. The loaded generated driver must be the one from its verified
\* Swift output. DriverFollowsReferenceSteps is a per-request obligation.
CONSTANTS SeedRevision, SeedCompilerLowered(_, _, _), SeedCompilerTLA(_, _, _, _),
          SeedCompilerSwift(_, _, _, _), SeedQualifiedBefore(_, _),
          SwiftIntMin, SwiftIntMax, Start(_, _), Tick(_), Halted(_), Output(_),
          AtAllocation(_, _, _, _), AtTraversal(_, _, _, _, _), AtReturn(_, _, _, _),
          ProductionRequests(_, _), PassInput(_), ExactProductionInvocation(_, _, _, _),
          ProductionCertificate(_, _, _), ProductionDriverEntry(_, _, _)
FrozenSeedReturns ==
    \A p \in SeedInputs :
       /\ \A ir : Lowered(p,ir) <=> SeedCompilerLowered(SeedRevision,p,ir)
       /\ \A ir,out : EmittedTLA(p,ir,out) <=> SeedCompilerTLA(SeedRevision,p,ir,out)
       /\ \A ir,out : EmittedSwift(p,ir,out) <=> SeedCompilerSwift(SeedRevision,p,ir,out)
Pass == INSTANCE ProductionCertificatePass
ProductionDriverAdapterBinding ==
    /\ SeedRevision # Revision /\ SeedQualifiedBefore(SeedRevision,Revision)
    /\ FrozenSeedReturns
    /\ \A p \in Accepted : \A packet : Returns(p,packet) =>
       \A req \in ProductionRequests(p,packet) :
         /\ PassInput(req) \in SeedInputs
         /\ \E ir,tla,swift :
              LET input == PassInput(req)
              IN /\ Lowered(input,ir)
                 /\ EmittedTLA(input,ir,tla)
                 /\ EmittedSwift(input,ir,swift)
                 /\ ExactProductionInvocation(p,packet,req,swift)
                 /\ ((TLAObs(input,tla) = SourceObs(input) /\ SwiftObs(input,swift) = SourceObs(input)) =>
                       Pass!DriverFollowsReferenceSteps(req.root,req.reads,req.syntax,req.weight))
FixedSeedSuppliesProductionDriver ==
    \A p \in Accepted : \A packet : Returns(p,packet) =>
      \A req \in ProductionRequests(p,packet) :
         Pass!DriverFollowsReferenceSteps(req.root,req.reads,req.syntax,req.weight)

THEOREM SeedObservationsSupplyTheProductionDriver ==
    ASSUME SeedTLATranslationPreservesMeaning, SeedSwiftTranslationPreservesMeaning, ProductionDriverAdapterBinding
    PROVE FixedSeedSuppliesProductionDriver
    BY SMT DEF ProductionDriverAdapterBinding, FixedSeedSuppliesProductionDriver,
               SeedTLATranslationPreservesMeaning, SeedSwiftTranslationPreservesMeaning, SeedTranslationPreserves

ProductionPassInputsAndReturns ==
    \A p \in Accepted : \A packet : Returns(p,packet) =>
       \A req \in ProductionRequests(p,packet) :
         /\ Pass!SupportedAllocationInput(req.root,req.terms,req.syntax,req.weight,req.bound)
         /\ req.weight[req.root] <= SwiftIntMax /\ req.bound \subseteq req.reads /\ req.fallback \in Keys
         /\ ProductionDriverEntry(packet,p,req)=Start(req.root,req.reads)
         /\ \A n \in Nat :
              LET entry == ProductionDriverEntry(packet,p,req)
                  last == Pass!AfterTicks(entry,n)
              IN Pass!Drives(entry,n) /\ Halted(last) => ProductionCertificate(packet,p,req)=Output(last)
ProductionSuppliesExpressionCertificates ==
    \A p \in Accepted : \A packet : Returns(p,packet) =>
       \A req \in ProductionRequests(p,packet) :
         LET r == ProductionCertificate(packet,p,req)
         IN Pass!LiteralReadAddCertificate(Pass!SwiftSourceArrayAsView(r.source),
               Pass!SwiftCertificateArraysAsEmission(r),Pass!SwiftArrayAsHistory(r.indices),req.fallback,req.bound)
THEOREM TheActualM5ReturnSuppliesTheCertificateConsumer ==
    ASSUME FixedSeedSuppliesProductionDriver, ProductionPassInputsAndReturns
    PROVE ProductionSuppliesExpressionCertificates
    BY Pass!ForwardingTheFirstDriverReturnSuppliesTheExpressionCertificate, SMT
       DEF FixedSeedSuppliesProductionDriver, ProductionPassInputsAndReturns, ProductionSuppliesExpressionCertificates

\* Physical consumer locates a reached query by occurrence, declaration and
\* related environment, after resolving the overload and selected operand.
\* Each row must be derived from the actual initializer/action/checking call.
CONSTANTS ReachedConsumerOperands(_, _, _), AuthoredOperand(_, _),
          PhysicalOperand(_, _, _), OperandQuery(_, _), SameOperandOccurrence(_, _, _, _),
          CertificateConsumerOccurrences(_, _), RequestAtOccurrence(_, _, _), ConsumedCertificate(_, _, _)
CertificateConsumersUseProductionReturn ==
    \A p \in Accepted : \A packet : Returns(p,packet) =>
      \A site \in CertificateConsumerOccurrences(p,packet) :
        LET req == RequestAtOccurrence(p,packet,site)
        IN /\ req \in ProductionRequests(p,packet)
           /\ ConsumedCertificate(p,packet,site) = ProductionCertificate(packet,p,req)

ReachedCertificateConsumersReceiveValidCertificates ==
    \A p \in Accepted : \A packet : Returns(p,packet) =>
      \A site \in CertificateConsumerOccurrences(p,packet) :
        LET req == RequestAtOccurrence(p,packet,site)
            r == ConsumedCertificate(p,packet,site)
        IN Pass!LiteralReadAddCertificate(Pass!SwiftSourceArrayAsView(r.source),
               Pass!SwiftCertificateArraysAsEmission(r),Pass!SwiftArrayAsHistory(r.indices),req.fallback,req.bound)

THEOREM ProductionCertificatesReachTheirConsumerOccurrences ==
    ASSUME ProductionSuppliesExpressionCertificates, CertificateConsumersUseProductionReturn
    PROVE ReachedCertificateConsumersReceiveValidCertificates
    BY SMT DEF ProductionSuppliesExpressionCertificates, CertificateConsumersUseProductionReturn,
               ReachedCertificateConsumersReceiveValidCertificates

OperandBindings ==
    \A p \in Accepted : \A packet : Returns(p,packet) =>
      \A route \in Machine!MachineRoutes : \A site \in ReachedConsumerOperands(p,packet,route) :
        LET q == OperandQuery(p,site)
        IN /\ SameOperandOccurrence(p,packet,route,site)
           /\ q \in ExprQueries(p)
           /\ AuthoredOperand(p,site) = Meaning(p,q)
           /\ PhysicalOperand(packet,route,site) = Observed(packet,Side(route),q)
ReachedOperandsPreserved ==
    \A p \in Accepted : \A packet : Returns(p,packet) =>
      \A route \in Machine!MachineRoutes : \A site \in ReachedConsumerOperands(p,packet,route) :
           PhysicalOperand(packet,route,site) = AuthoredOperand(p,site)

THEOREM ExpressionQueriesSupplyTheirActualConsumerOperands ==
    ASSUME Expr!ExpressionTranslationPreservesMeaning, OperandBindings
    PROVE ReachedOperandsPreserved
    BY SMT DEF Expr!ExpressionTranslationPreservesMeaning, Expr!ExpressionOutcomesPreserved,
               Expr!PreservesExpressionAt, Expr!ExpressionBackends, Machine!MachineRoutes,
               OperandBindings, ReachedOperandsPreserved, Side

\* Checking projections use authored labels/arguments and related full states.
\* The configured route reads selection from packet.tla under packet.cfg.
CheckRoutes == {"swiftCheckerVisitor","configuredTLA"}
CONSTANTS ConfigSelectsActualRun(_, _, _, _), CheckRequests(_), DecodedSelection(_, _, _),
          AuthoredSelection(_), AuthoredCheckingModel(_),
          StatesForCheck(_), LabelsForCheck(_), PropertiesForCheck(_), ErrorsForCheck(_),
          AuthoredCheckInputs(_), ActualCheckInputs(_, _, _), ExhaustionReceipt(_, _, _),
          CheckClaimSite(_, _, _), DecodeCheckPredicate(_)

CheckRoutesBindTheSameMachine ==
    \A p \in Accepted : \A packet : Returns(p,packet) => \A route \in CheckRoutes :
      LET a == AuthoredCheckInputs(p)
          b == ActualCheckInputs(p,packet,route)
          m == AuthoredCheckingModel(p)
      IN /\ ConfigSelectsActualRun(p,packet,route,DecodedSelection(p,packet,route))
         /\ DecodedSelection(p,packet,route) = AuthoredSelection(p)
         /\ a.selection = AuthoredSelection(p) /\ b.selection = DecodedSelection(p,packet,route)
         /\ m.request = CheckRequests(p) /\ m.sig = a.selection
         /\ m.states = StatesForCheck(p) /\ m.labels = LabelsForCheck(p)
         /\ m.seeds = a.initial /\ m.raw = a.edges /\ m.claims = a.claims
         /\ m.initialErrors = a.initialErrors /\ m.failures = Checking!ActionFailureEventSet(a.history)
         /\ a.initial = SourceInitial(p).states
         /\ b.initial = Machine!ViewImage(packet,route,RuntimeInitial(packet,route))
         /\ a.initialErrors = Checking!Members(SourceInitial(p).failures)
         /\ b.initialErrors = Checking!Members(InitialErrors(packet,route))
         /\ Machine!ViewImage(packet,route,RuntimeStates(packet,route)) = StatesForCheck(p)
         /\ a.edges = {e \in StatesForCheck(p) \X LabelsForCheck(p) \X StatesForCheck(p) :
                       e[2] \in AuthoredInvocations(p,e[1]) /\ e[3] \in SourceAction(p,SiteQuery(p,e[1],e[2])).successors}
         /\ b.edges = {e \in StatesForCheck(p) \X LabelsForCheck(p) \X StatesForCheck(p) :
                        \E raw \in RuntimeStates(packet,route) :
                          e[1] = StateView(packet,route,raw) /\ e[2] \in Candidates(packet,route,raw) /\
                          e[3] \in RuntimeObservation(packet,route,raw,e[2]).successors}

CONSTANT CheckHistoryOrigins(_, _, _)
\* Decode an event occurrence from a physical expansion and the independent
\* authored event at that occurrence. The index is within one invocation.
IndexedCheckingFailureInputs(p,packet,route) ==
    LET a == AuthoredCheckInputs(p) b == ActualCheckInputs(p,packet,route)
        ex == ExhaustionReceipt(p,packet,route)
        visits == ex.visits
        origins == CheckHistoryOrigins(p,packet,route)
        StateOf(j) == StateView(packet,route,visits[j].raw)
        InvocationOf(j) == visits[j].invocation
        AuthoredFailures(j) == SourceAction(p,SiteQuery(p,StateOf(j),InvocationOf(j))).failures
        ActualFailures(j) == RuntimeObservation(packet,route,visits[j].raw,InvocationOf(j)).failures
        Occurrences == UNION {{<<j,n>> : n \in DOMAIN AuthoredFailures(j)} : j \in DOMAIN visits}
    IN /\ visits \in Seq([raw: RuntimeStates(packet,route), invocation: LabelsForCheck(p)])
       /\ {<<StateOf(j),InvocationOf(j)>> : j \in DOMAIN visits} =
            UNION {{<<s,inv>> : inv \in AuthoredInvocations(p,s)} : s \in ex.expanded}
       /\ DOMAIN origins = DOMAIN a.history /\ DOMAIN origins = DOMAIN b.history
       /\ {origins[i] : i \in DOMAIN origins} = Occurrences
       /\ \A i,k \in DOMAIN origins : i < k =>
              (origins[i][1] < origins[k][1] \/
               (origins[i][1] = origins[k][1] /\ origins[i][2] < origins[k][2]))
       /\ \A i \in DOMAIN origins :
          LET j == origins[i][1] n == origins[i][2]
          IN /\ j \in DOMAIN visits /\ InvocationOf(j) \in AuthoredInvocations(p,StateOf(j))
             /\ n \in DOMAIN AuthoredFailures(j) /\ n \in DOMAIN ActualFailures(j)
             /\ a.history[i] = <<StateOf(j),InvocationOf(j),AuthoredFailures(j)[n]>>
             /\ b.history[i] = <<StateOf(j),InvocationOf(j),ActualFailures(j)[n]>>

TheExhaustiveInputsAgree(p,packet,route) ==
    LET a == AuthoredCheckInputs(p) b == ActualCheckInputs(p,packet,route)
    IN /\ a.initial = b.initial /\ a.initialErrors = b.initialErrors
       /\ a.edges = b.edges /\ a.selection = b.selection
       /\ DOMAIN a.history = DOMAIN b.history
       /\ \A i \in DOMAIN a.history : a.history[i] = b.history[i]

THEOREM TheMachinePreservesTheDecodersCheckingInputs ==
    ASSUME Machine!InitialObservationHandoff, Machine!DispatchPreservesCompleteSteps,
           ReachedOperandsPreserved, CheckRoutesBindTheSameMachine, NEW p \in Accepted, NEW packet, Returns(p,packet),
           NEW route \in CheckRoutes, IndexedCheckingFailureInputs(p,packet,route)
    PROVE TheExhaustiveInputsAgree(p,packet,route)
    BY SMT DEF CheckRoutesBindTheSameMachine, Machine!InitialObservationHandoff,
               Machine!DispatchPreservesCompleteSteps, Machine!MachineRoutes, CheckRoutes,
               IndexedCheckingFailureInputs, TheExhaustiveInputsAgree, Machine!ViewImage

\* Reached failure records and selected predicates still require an indexed
\* decoder. A visit order may supply indexes but may not supply the authored
\* event at an index. This premise is confined to the exhaustive adapter.
ExhaustionBatchesOnReturnedRows(p,packet,route) ==
    LET b == ActualCheckInputs(p,packet,route)
        ex == ExhaustionReceipt(p,packet,route)
    IN IF route="swiftCheckerVisitor"
       THEN /\ Checking!NativeInspectionSource(ex.inspectionBytes)
            /\ ex.usesView \in BOOLEAN
            /\ Checking!NativeCallbackInputs(b.edges,ex.insertions,ex.usesView,ex.callbacks)
            /\ Checking!QueueBatchStorage(StatesForCheck(p),b.initial,ex.batches,ex.insertions,
                    Checking!NativeCallbackEdgeRows(ex.insertions,ex.usesView,ex.callbacks))
       ELSE Checking!QueueBatches(StatesForCheck(p),LabelsForCheck(p),b.initial,b.edges,
                                  ex.batches,ex.insertions,ex.edgeRows)

ExhaustiveAdapterFacts(p,packet,route) ==
    LET a == AuthoredCheckInputs(p) b == ActualCheckInputs(p,packet,route)
        ex == ExhaustionReceipt(p,packet,route)
    IN /\ Checking!InputTypes(StatesForCheck(p),LabelsForCheck(p),PropertiesForCheck(p),ErrorsForCheck(p),a)
       /\ Checking!InputTypes(StatesForCheck(p),LabelsForCheck(p),PropertiesForCheck(p),ErrorsForCheck(p),b)
       /\ IndexedCheckingFailureInputs(p,packet,route)
       /\ \A k \in a.selection.invariants \cup a.selection.reachability, s \in StatesForCheck(p) :
             LET site == CheckClaimSite(p,k,s)
             IN /\ site \in ReachedConsumerOperands(p,packet,route)
                /\ a.claims[k][s] = DecodeCheckPredicate(AuthoredOperand(p,site))
                /\ b.claims[k][s] = DecodeCheckPredicate(PhysicalOperand(packet,route,site))
       /\ ExhaustionBatchesOnReturnedRows(p,packet,route)

SameExhaustiveObservation(p,packet,route) ==
    LET a == AuthoredCheckInputs(p) b == ActualCheckInputs(p,packet,route)
        ex == ExhaustionReceipt(p,packet,route)
    IN Checking!SourceCheckingObservation(StatesForCheck(p),LabelsForCheck(p),a.initial,a.edges,
           a.selection.invariants,a.selection.reachability,a.claims,a.initialErrors,
           Checking!ActionFailureEventSet(a.history),a.selection.deadlock)
       = Checking!GeneratedCheckingObservation(LabelsForCheck(p),b.initial,b.edges,
           Checking!Members(ex.insertions),b.selection.invariants,b.selection.reachability,b.claims,b.initialErrors,
           Checking!ActionFailureEventSet(b.history),b.selection.deadlock)

THEOREM TheMachineInputsSupplyTheExhaustedCheckingParent ==
    ASSUME Machine!InitialObservationHandoff, Machine!DispatchPreservesCompleteSteps,
           ReachedOperandsPreserved, CheckRoutesBindTheSameMachine, NEW p \in Accepted, NEW packet, Returns(p,packet), NEW route \in CheckRoutes,
           ExhaustiveAdapterFacts(p,packet,route)
    PROVE SameExhaustiveObservation(p,packet,route)
PROOF
    <1>. DEFINE a == AuthoredCheckInputs(p)
                b == ActualCheckInputs(p,packet,route)
                ex == ExhaustionReceipt(p,packet,route)
                states == StatesForCheck(p)
                labels == LabelsForCheck(p)
                properties == PropertiesForCheck(p)
                errors == ErrorsForCheck(p)
    <1>facts. /\ a.initial = b.initial /\ a.initialErrors = b.initialErrors /\ a.edges = b.edges
              /\ a.selection = b.selection /\ DOMAIN a.history = DOMAIN b.history
              /\ \A i \in DOMAIN a.history : a.history[i] = b.history[i]
        BY TheMachinePreservesTheDecodersCheckingInputs
           DEF ExhaustiveAdapterFacts,TheExhaustiveInputsAgree,a,b
    <1>inputs. /\ Checking!InputTypes(states,labels,properties,errors,a)
               /\ Checking!InputTypes(states,labels,properties,errors,b)
               /\ ExhaustionBatchesOnReturnedRows(p,packet,route)
        BY ONLY ExhaustiveAdapterFacts(p,packet,route) DEF ExhaustiveAdapterFacts,states,labels,properties,errors,a,b
    <1>route. route \in Machine!MachineRoutes
        BY ONLY (route \in CheckRoutes),SMT DEF CheckRoutes,Machine!MachineRoutes
    <1>claims. \A k \in a.selection.invariants \cup a.selection.reachability, v \in states :
                   a.claims[k][v] = b.claims[k][v]
        <2>. TAKE k \in a.selection.invariants \cup a.selection.reachability, v \in states
        <2>. DEFINE site == CheckClaimSite(p,k,v)
        <2>bindings. /\ site \in ReachedConsumerOperands(p,packet,route)
                     /\ a.claims[k][v] = DecodeCheckPredicate(AuthoredOperand(p,site))
                     /\ b.claims[k][v] = DecodeCheckPredicate(PhysicalOperand(packet,route,site))
            BY ONLY ExhaustiveAdapterFacts(p,packet,route),(k \in a.selection.invariants \cup a.selection.reachability),
                (v \in states),SMT DEF ExhaustiveAdapterFacts,a,b,site,states
        <2>operand. PhysicalOperand(packet,route,site) = AuthoredOperand(p,site)
            BY ONLY ReachedOperandsPreserved,(p \in Accepted),Returns(p,packet),<1>route,<2>bindings,SMT
               DEF ReachedOperandsPreserved
        <2>. QED BY ONLY <2>bindings,<2>operand,SMT
    <1>native. CASE route="swiftCheckerVisitor"
        <2>batches. /\ Checking!NativeInspectionSource(ex.inspectionBytes) /\ ex.usesView \in BOOLEAN
                    /\ Checking!NativeCallbackInputs(b.edges,ex.insertions,ex.usesView,ex.callbacks)
                    /\ Checking!QueueBatchStorage(states,b.initial,ex.batches,ex.insertions,
                            Checking!NativeCallbackEdgeRows(ex.insertions,ex.usesView,ex.callbacks))
            BY ONLY <1>native,<1>inputs,SMT DEF ExhaustionBatchesOnReturnedRows,states,b,ex
        <2>. QED BY ONLY <1>facts,<1>claims,<1>inputs,<2>batches,
             Checking!ExhaustedNativeInspectionSuppliesSelectedCheckingParent,Isa
             DEF SameExhaustiveObservation,states,labels,a,b,ex
    <1>configured. CASE route#"swiftCheckerVisitor"
        <2>batches. Checking!QueueBatches(states,labels,b.initial,b.edges,ex.batches,ex.insertions,ex.edgeRows)
            BY ONLY <1>configured,<1>inputs,SMT DEF ExhaustionBatchesOnReturnedRows,states,labels,b,ex
        <2>. QED BY ONLY <1>facts,<1>claims,<1>inputs,<2>batches,
             Checking!ExhaustedMachineSuppliesSelectedCheckingParent,Isa
             DEF SameExhaustiveObservation,states,labels,a,b,ex
    <1>. QED BY ONLY <1>native,<1>configured,PTL

\* A return is observed at the actual native or configured checker call,
\* before projecting diagnostics or per-property rows. Required calls and
\* acceptance of a diagnostic come from the independently authored request.
CONSTANTS CheckReturnRequired(_, _), ActualCheckingReturns(_, _, _, _),
          DecodeCheckingReturn(_, _, _, _), DecodesActualCheckingReturn(_, _, _, _),
          IsUnconstrainedExhaustive(_, _, _, _), AllowedActualMode(_, _, _, _), ExhaustionUsesActualReturn(_, _, _, _),
          AuthoredBadCycle(_, _, _), AuthoredCheckEnabled(_, _, _), AuthoredCheckTaken(_, _, _, _, _)

CheckCallCoverage ==
    \A p \in Accepted : \A packet : Returns(p,packet) =>
      \A route \in CheckRoutes :
          CheckReturnRequired(p,route) => \E raw : ActualCheckingReturns(p,packet,route,raw)

\* These are the open mode adapters. An accepted partial return or diagnostic
\* needs evidence from the actual stopping branch; a decoded kind alone
\* cannot justify it. Exhaustion additionally needs the actual frontier.
CheckingModeAdapters ==
    \A p \in Accepted : \A packet : Returns(p,packet) => \A route \in CheckRoutes :
      \A raw : ActualCheckingReturns(p,packet,route,raw) =>
        LET m == AuthoredCheckingModel(p)
            r == DecodeCheckingReturn(p,packet,route,raw)
            Bad(k,w) == AuthoredBadCycle(p,k,w)
            En(ob,s) == AuthoredCheckEnabled(p,ob,s)
            Hit(ob,s,inv,t) == AuthoredCheckTaken(p,ob,s,inv,t)
        IN /\ DecodesActualCheckingReturn(p,packet,route,raw)
           /\ AllowedActualMode(p,packet,route,raw)
           /\ (IsUnconstrainedExhaustive(p,packet,route,raw) =>
                    /\ ExhaustionUsesActualReturn(p,packet,route,raw)
                    /\ ExhaustiveAdapterFacts(p,packet,route))
           /\ r.kind \in {"report","diagnostic"}
           /\ (r.kind = "report" =>
                 /\ Checking!ReportRows(m.request,r.rows)
                 /\ \A i \in DOMAIN r.rows :
                        Checking!SelectedClaim(m,r.rows[i].key,r.rows[i].evidence,r.rows[i].verdict,Bad,En,Hit))
           /\ (r.kind = "diagnostic" =>
                 /\ ~m.requiresReport
                 /\ <<r.stage,r.reason>> \in m.allowedDiagnostics
                 /\ <<r.stage,r.reason>> \in r.encountered)

CheckingReturnPreservesRequest(p,packet,route,raw) ==
    LET m == AuthoredCheckingModel(p)
        r == DecodeCheckingReturn(p,packet,route,raw)
        Bad(k,w) == AuthoredBadCycle(p,k,w)
        En(ob,s) == AuthoredCheckEnabled(p,ob,s)
        Hit(ob,s,inv,t) == AuthoredCheckTaken(p,ob,s,inv,t)
    IN /\ DecodesActualCheckingReturn(p,packet,route,raw)
       /\ Checking!CheckingReturn(m,r,Bad,En,Hit)
       /\ (r.kind = "report" =>
            /\ Checking!SelectedReportContract(m,Checking!DecodedReportVerdicts(m.request,r.rows),
                                                Checking!DecodedReportEvidence(m.request,r.rows),Bad,En,Hit)
            /\ \A i \in DOMAIN r.rows :
                Checking!DecodedReportVerdicts(m.request,r.rows)[r.rows[i].key] = r.rows[i].verdict)
       /\ (IsUnconstrainedExhaustive(p,packet,route,raw) => SameExhaustiveObservation(p,packet,route))

AllCheckingReturnsPreserved ==
    /\ CheckCallCoverage
    /\ \A p \in Accepted : \A packet : Returns(p,packet) => \A route \in CheckRoutes :
         \A raw : ActualCheckingReturns(p,packet,route,raw) =>
                    CheckingReturnPreservesRequest(p,packet,route,raw)

THEOREM SelectedCheckingUsesTheAuthoredMachine ==
    ASSUME Machine!CompleteActionAndControlPreservation, ReachedOperandsPreserved,
           CheckRoutesBindTheSameMachine, CheckCallCoverage, CheckingModeAdapters
    PROVE AllCheckingReturnsPreserved
    BY TheMachineInputsSupplyTheExhaustedCheckingParent, Checking!SelectedRowsComposeForTheWholeProgram, SMT
       DEF Machine!CompleteActionAndControlPreservation, CheckingModeAdapters,
           AllCheckingReturnsPreserved, CheckingReturnPreservesRequest, Checking!CheckingReturn

\* The acceptance derivation owns the scope at which each child is invoked.
\* Structural initialization/checking nodes include synthesized declarations
\* whose owner is an authored rule, not an emitter traversal index.
CONSTANTS ExpressionJudgment(_, _), ActionJudgment(_, _), InitializationJudgments(_),
          CheckingJudgment(_, _), ActivatesChildRule(_, _, _), RequiredCertificateSites(_)
AcceptanceRoutesFeedTheMilestones ==
    \A p \in Accepted : \A d : Derivation(p,d) /\ AcceptanceDerivation(p,d) =>
      /\ \A q \in ExprQueries(p) :
           LET j == ExpressionJudgment(p,q)
           IN /\ j \in d.nodes /\ ActivatesChildRule(p,j,Family(p,q))
      /\ \A q \in Queries(p) :
           LET j == ActionJudgment(p,q)
           IN /\ j \in d.nodes /\ ActivatesChildRule(p,j,Constructor(p,q))
      /\ InitializationJudgments(p) \subseteq d.nodes
      /\ \A check \in CheckRequests(p) : CheckingJudgment(p,check) \in d.nodes
      /\ \A packet : Returns(p,packet) =>
            CertificateConsumerOccurrences(p,packet) = RequiredCertificateSites(p)

\* M10 target. Component results quantify over the same Accepted and
\* Returns operators by substitution, except for the explicit M6 subset.
WholeLanguageObservation ==
    /\ Expr!ExpressionTranslationPreservesMeaning
    /\ ReachedOperandsPreserved
    /\ ReachedCertificateConsumersReceiveValidCertificates
    /\ Machine!CompleteActionAndControlPreservation
    /\ AllCheckingReturnsPreserved

EveryAcceptedSpecPreservesMeaning ==
    /\ FrontendRoutesCoverAccepted
    /\ AcceptanceRoutesFeedTheMilestones
    /\ CompilationIsTotal
    /\ EveryReturnBindsItsProducts
    /\ WholeLanguageObservation

\* M6 consumes the decoded value returned at the actual scheduled slot.
\* The structural prefix and physical slot writes are proved separately.
InitOperandRoute(side) == IF side = "swift" THEN "swiftPublicDispatch" ELSE side
CONSTANTS InitializerOperandSite(_, _, _, _, _), DecodeInitializerOperand(_)
PhysicalInitializerSlotBindings ==
    \A p \in ArithmeticInputs : \A packet : Returns(p,packet) =>
      \A side \in Init(p)!InitializationBackends :
        LET order == ReturnedOrder(packet)
            route == InitOperandRoute(side)
        IN /\ PhysicalStage(packet,side,0) = <<Init(p)!LiveInitializerBranch(EntryOf(p),<<>>)>>
           /\ \A i \in 1..Len(order) :
               LET prev == PhysicalStage(packet,side,i-1)
                   key == order[i]
               IN /\ SlotKey(packet,side,i) = key
                  /\ SlotOrdinal(packet,side,i) = Ordinal(p,key)
                  /\ PhysicalStage(packet,side,i) =
                       [j \in 1..Len(prev) |-> Init(p)!PhysicalSlotBranch(packet,side,i,prev[j])]
                  /\ \A b \in {prev[j] : j \in DOMAIN prev} :
                       b.kind = "live" =>
                         LET site == InitializerOperandSite(p,packet,side,i,b)
                         IN /\ site \in ReachedConsumerOperands(p,packet,route)
                            /\ EvalAt(p,key,b) = DecodeInitializerOperand(AuthoredOperand(p,site))
                            /\ SlotOutcome(packet,side,i,b) =
                                 DecodeInitializerOperand(PhysicalOperand(packet,route,site))

THEOREM ReachedInitializerOperandsDetermineTheActualSlots ==
    ASSUME ArithmeticDomainMatchesAcceptance, ReachedOperandsPreserved, PhysicalInitializerSlotBindings
    PROVE \A p \in ArithmeticInputs : Init(p)!InitializerSlotEquations
    BY SMT DEF ArithmeticDomainMatchesAcceptance, ReachedOperandsPreserved, PhysicalInitializerSlotBindings,
               Init!InitializerSlotEquations, Init!InitializationBackends, InitOperandRoute, Machine!MachineRoutes

\* M8 compares one physical node with the authored constructor for the same
\* frame and ordered operand/child occurrences. Child histories are not
\* supplied by the emitter. The local equations must account for the actual
\* binding, chosen branches, write merges and continuation operations.
CONSTANTS ActionOperandOrder(_, _), ActionChildOrder(_, _), AuthoredActionFrame(_, _),
          PhysicalActionFrame(_, _, _), PhysicalActionKind(_, _, _), ApplyActionRule(_, _, _, _)
PhysicalActionConstructorBindings ==
    \A p \in Accepted : \A packet : Returns(p,packet) => \A route \in Machine!MachineRoutes :
      \A q \in Queries(p) :
        LET operandSites == ActionOperandOrder(p,q)
            childSites == ActionChildOrder(p,q)
            srcOperands == [i \in DOMAIN operandSites |-> AuthoredOperand(p,operandSites[i])]
            outOperands == [i \in DOMAIN operandSites |-> PhysicalOperand(packet,route,operandSites[i])]
            srcChildren == [i \in DOMAIN childSites |-> SourceAction(p,childSites[i])]
            outChildren == [i \in DOMAIN childSites |-> InterpretNode(packet,route,childSites[i])]
        IN /\ \A i \in DOMAIN operandSites : operandSites[i] \in ReachedConsumerOperands(p,packet,route)
           /\ {childSites[i] : i \in DOMAIN childSites} = Children(p,q)
           /\ PhysicalActionKind(packet,route,q) = Constructor(p,q)
           /\ PhysicalActionFrame(packet,route,q) = AuthoredActionFrame(p,q)
           /\ SourceAction(p,q) =
                ApplyActionRule(Constructor(p,q),AuthoredActionFrame(p,q),srcOperands,srcChildren)
           /\ InterpretNode(packet,route,q) =
                ApplyActionRule(PhysicalActionKind(packet,route,q),PhysicalActionFrame(packet,route,q),
                                outOperands,outChildren)

THEOREM ReachedActionOperandsAndChildrenDetermineTheActualNode ==
    ASSUME ReachedOperandsPreserved, PhysicalActionConstructorBindings
    PROVE \A kind \in Machine!ActionKinds : Machine!ActionConstructorStep(kind)
    BY SMT DEF ReachedOperandsPreserved, PhysicalActionConstructorBindings, Machine!ActionConstructorStep

\* Conditional composition is not implementation closure. These obligations
\* are intentionally theorem premises so a missing constructor cannot be
\* declared proved by the capstone instance.
WholeLanguageLocalBindings ==
    /\ FrontendRoutesCoverAccepted
    /\ AcceptanceRoutesFeedTheMilestones
    /\ CompilationIsTotal
    /\ EveryReturnBindsItsProducts
    /\ ProductionDriverAdapterBinding
    /\ ProductionPassInputsAndReturns
    /\ CertificateConsumersUseProductionReturn
    /\ Expr!AcceptedExpressionsCovered
    /\ Expr!ShortCircuitBindings
    /\ Expr!StrictOperatorBindings
    /\ Expr!DivisorFirstBindings /\ Expr!FiniteQuantifierBindings /\ Expr!FiniteFoldBindings
    /\ Expr!ConstructorExecutionBindings
    /\ Expr!ExecutionReportsRespectMode
    /\ OperandBindings
    /\ ArithmeticDomainMatchesAcceptance
    /\ \A p \in ArithmeticInputs : Init(p)!WellFoundedDeclarationDependencies
    /\ \A p \in ArithmeticInputs : Init(p)!RequirementAndScheduleOperations
    /\ \A p \in ArithmeticInputs : Init(p)!TerminalReturnOperations
    /\ ArithmeticEntriesOnTheSameReturn
    /\ PhysicalInitializerSlotBindings
    /\ \A p \in ArithmeticInputs : Init(p)!TerminalBranchesImplementSelection
    /\ OtherEntriesOnTheSameReturn
    /\ PhysicalActionConstructorBindings
    /\ Machine!BranchReturnBindings
    /\ Machine!ActionQueryCoverage
    /\ Machine!CatalogRowsBindProducedBodies
    /\ Machine!CandidateEnumerationAndLookup
    /\ Machine!ProducedBodyExecutesItsRoot
    /\ Machine!ActualDispatchRunsTheSelectedBody
    /\ Machine!PublicVisitorOccurrenceBinding
    /\ Machine!TargetProjection
    /\ \A p \in Accepted : \A packet : Returns(p,packet) => \A route \in Machine!MachineRoutes :
             Machine!RunAndSegmentBindings(p,packet,route)
    /\ CheckRoutesBindTheSameMachine
    /\ CheckCallCoverage
    /\ CheckingModeAdapters

THEOREM BoundMilestonesSupplyWholeLanguagePreservation ==
    ASSUME WholeLanguageLocalBindings,
           SeedTLATranslationPreservesMeaning, SeedSwiftTranslationPreservesMeaning
    PROVE EveryAcceptedSpecPreservesMeaning
PROOF
<1>. USE DEF WholeLanguageLocalBindings
<1>seed. FixedSeedSuppliesProductionDriver
    BY SeedObservationsSupplyTheProductionDriver
<1>productionCertificates. ProductionSuppliesExpressionCertificates
    BY <1>seed, TheActualM5ReturnSuppliesTheCertificateConsumer
<1>certificates. ReachedCertificateConsumersReceiveValidCertificates
    BY <1>productionCertificates, ProductionCertificatesReachTheirConsumerOccurrences
<1>expressions. Expr!ExpressionTranslationPreservesMeaning
    BY OptionalAbsenceIsOutsideThePayloadDomains, Expr!CompilerExpressionExecutionContractsCompose
<1>operands. ReachedOperandsPreserved
    BY <1>expressions, OperandBindings, ExpressionQueriesSupplyTheirActualConsumerOperands
<1>slots. \A p \in ArithmeticInputs : Init(p)!InitializerSlotEquations
    BY <1>operands, ReachedInitializerOperandsDetermineTheActualSlots
<1>constructors. \A kind \in Machine!ActionKinds : Machine!ActionConstructorStep(kind)
    BY <1>operands, ReachedActionOperandsAndChildrenDetermineTheActualNode
<1>compileInit. \A p \in ArithmeticInputs : Init(p)!EveryArithmeticInputCompiles
    BY SMT DEF Init!EveryArithmeticInputCompiles, CompilationIsTotal, ArithmeticDomainMatchesAcceptance
<1>init. ArithmeticInitializationPreserved
    <2>. SUFFICES ASSUME NEW p \in ArithmeticInputs PROVE Init(p)!ArithmeticInitializationPreserved
        BY DEF ArithmeticInitializationPreserved
    <2>absence. /\ NoFailure \notin FailureValues /\ AbsentInitializerSite(p) \notin InitializerKeys(p)
        BY ONLY InitializerAbsenceIsOutsideThisProgram
    <2>bindings. /\ Init(p)!EveryArithmeticInputCompiles /\ Init(p)!InitializerSlotEquations
                 /\ Init(p)!WellFoundedDeclarationDependencies /\ Init(p)!RequirementAndScheduleOperations
                 /\ Init(p)!TerminalBranchesImplementSelection /\ Init(p)!TerminalReturnOperations
        BY <1>compileInit,<1>slots,(p \in ArithmeticInputs),IsaM("blast")
    <2>. QED BY ONLY <2>absence,<2>bindings,Init(p)!CompilerStepsPreserveCompleteArithmeticInitialization,PTL
<1>entry. Machine!InitialObservationHandoff
    BY <1>init, InitializerRoutesSupplyTheActualMachineEntry
<1>machine. Machine!CompleteActionAndControlPreservation
    BY OptionalAbsenceIsOutsideThePayloadDomains, <1>entry, <1>constructors, Machine!ActionAndControlLocalOperationsCompose, SMT DEF CompilationIsTotal
<1>reports. AllCheckingReturnsPreserved
    BY <1>machine, <1>operands, SelectedCheckingUsesTheAuthoredMachine
<1>. QED BY <1>certificates, <1>expressions, <1>operands, <1>machine, <1>reports
    DEF EveryAcceptedSpecPreservesMeaning, WholeLanguageObservation

\* The earlier compiler is justified by its own local-operation contracts.
\* FrozenSeedReturns then identifies those same relations at the M5 call.
THEOREM CompleteCompilerArgument ==
    ASSUME RegistrationDeclarationOperations, SeedNonDeclarationOperations,
           SeedPrimitiveConstructorCoverage, SeedPrimitiveAdapterBindings,
           SeedTLAPhysicalBindings, SeedSwiftPhysicalBindings,
           WholeLanguageLocalBindings
    PROVE /\ EveryAcceptedSpecPreservesMeaning
          /\ SeedTLATranslationPreservesMeaning /\ SeedSwiftTranslationPreservesMeaning
          /\ ConfiguredTLASelectsRequestedBehavior /\ SwiftPublicRoutesPreserveIR
          /\ SeedLocatedReadOrigins("tla",EmittedTLA) /\ SeedLocatedReadOrigins("swift",EmittedSwift)
PROOF
<1>registrations. SeedNonPrimitiveOperations BY SeedRegistrationSuppliesNonPrimitiveOperations
<1>shared. SharedSeedOperations BY <1>registrations,SeedOperationsFromPrimitiveAdapters
<1>seed. /\ SeedTLATranslationPreservesMeaning /\ SeedSwiftTranslationPreservesMeaning
         /\ ConfiguredTLASelectsRequestedBehavior /\ SwiftPublicRoutesPreserveIR
         /\ SeedLocatedReadOrigins("tla",EmittedTLA) /\ SeedLocatedReadOrigins("swift",EmittedSwift)
    BY <1>shared, SeedCompilerContractsSupplyBothTranslations
<1>. QED BY <1>seed, BoundMilestonesSupplyWholeLanguagePreservation

====================
