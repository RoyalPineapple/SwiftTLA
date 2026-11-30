------------------- MODULE ArithmeticInitializationPreservation -------------------
EXTENDS InitializationComposition, SequenceTheorems

\* Returns relates an authored input to its compiler-produced IR, Swift machine, module and CFG.
CONSTANTS Inputs, Decls(_), ReadsOf(_), EntryOf(_), Ordinal(_, _),
          EvalAt(_, _, _), SelectAt(_, _), Returns(_, _),
          ReturnedOrder(_), PhysicalStage(_, _, _), PhysicalResult(_, _),
          HiddenKeys(_), TerminalBranches(_, _)

InitializationBackends == {"ir", "swift", "configuredTLA"}

\* The source leaf is either [kind |-> "value", value |-> ...] or
\* [kind |-> "error", payload |-> ...]. Payload retains the expression site,
\* failing operation and ordered operands. Selection returns keep/drop/error.
\* EntryOf contains parameters, initial hidden control and outer bindings.
LiveInitializerBranch(entry, prefix) == [kind |-> "live", entry |-> entry, prefix |-> prefix]
ReachedInitializerError(branch, site, payload) ==
    [kind |-> "error", event |-> [site |-> site, payload |-> payload,
                                  entry |-> branch.entry, before |-> branch.prefix]]

AdvanceInitializer(input, key, branch) ==
    IF branch.kind = "error" THEN branch
    ELSE LET leaf == EvalAt(input, key, branch)
         IN IF leaf.kind = "error"
            THEN ReachedInitializerError(branch, [kind |-> "initializer", ordinal |-> Ordinal(input,key)], leaf.payload)
            ELSE LiveInitializerBranch(branch.entry, Append(branch.prefix, [key |-> key, value |-> leaf.value]))

\* Keys are declaration identities. Entry control can contain an implicit
\* location with no authored initializer. A scheduled control declaration
\* overrides its entry slot; lexical parameters do not become state fields.
WrittenKeys(prefix) == {prefix[i].key : i \in DOMAIN prefix}
LastWrittenValue(prefix,k) ==
    LET i == CHOOSE j \in DOMAIN prefix :
                  /\ prefix[j].key = k
                  /\ \A t \in DOMAIN prefix : prefix[t].key = k => t <= j
    IN prefix[i].value

MaterializedInitialState(input, branch) ==
    LET written == WrittenKeys(branch.prefix)
        hidden == HiddenKeys(input)
        entryControl == branch.entry.control
    IN [fields |-> [k \in written \ hidden |-> LastWrittenValue(branch.prefix,k)],
        control |-> [k \in DOMAIN entryControl \cup (written \cap hidden) |->
                        IF k \in written \cap hidden THEN LastWrittenValue(branch.prefix,k)
                        ELSE entryControl[k]]]

SelectInitialBranch(input, branch) ==
    IF branch.kind = "error" THEN branch
    ELSE LET verdict == SelectAt(input, branch)
         IN CASE verdict.kind = "error" ->
                    ReachedInitializerError(branch, [kind |-> "selectedInvariant", id |-> verdict.id], verdict.payload)
              [] verdict.kind = "keep" -> [kind |-> "state", state |-> MaterializedInitialState(input,branch)]
              [] verdict.kind = "drop" -> [kind |-> "drop"]

\* Stages are ordered sequences. A failed branch stays in place. It cannot
\* acquire a later binding. This permits duplicates across incoming branches.
\* The expression/initializer composition handles member-choice domains.
AdvanceInitializerBranches(input, key, stage) ==
    [j \in 1..Len(stage) |-> AdvanceInitializer(input, key, stage[j])]
AuthoredInitializerPrefix(input, order, i) ==
    LET stages[j \in 0..Len(order)] ==
        IF j = 0 THEN <<LiveInitializerBranch(EntryOf(input), <<>>)>>
        ELSE AdvanceInitializerBranches(input, order[j], stages[j-1])
    IN stages[i]

OrderedInitializationErrors(xs) ==
    LET errors[i \in 1..(Len(xs)+1)] ==
        IF i = Len(xs)+1 THEN <<>>
        ELSE (IF xs[i].kind = "error" THEN <<xs[i].event>> ELSE <<>>) \o errors[i+1]
    IN errors[1]

InitialObservationOfBranches(xs) ==
    LET kept == {j \in DOMAIN xs : xs[j].kind = "state"}
    IN [states |-> {xs[j].state : j \in kept}, failures |-> OrderedInitializationErrors(xs)]

CompleteInitialObservation(input, stage) ==
    InitialObservationOfBranches([j \in 1..Len(stage) |-> SelectInitialBranch(input,stage[j])])

AuthoredInitializerOrder(input, order) ==
    SourceDependencyOrder(Len(Decls(input)), Decls(input), ReadsOf(input), order)

\* ReadsOf excludes parameters already bound at entry.
WellFoundedDeclarationDependencies ==
    \A p \in Inputs :
        /\ InitializationOrder(Len(Decls(p)), Decls(p))
        /\ ReadsOf(p) \in [Keys -> SUBSET Keys]
        /\ \E rank \in [Keys -> Nat] :
              \A k \in Keys : \A dep \in ReadsOf(p)[k] : rank[dep] < rank[k]
ReturnedScheduleUsesDeclaredDependencies ==
    \A p \in Inputs : \A packet : Returns(p,packet) =>
        GeneratedDependencyOrder(Len(Decls(p)), Decls(p), ReadsOf(p), ReturnedOrder(packet))
EveryArithmeticInputCompiles == \A p \in Inputs : \E packet : Returns(p,packet)

CONSTANTS ScheduleTrace(_), LayoutOrder(_), RequiredIDs(_, _), RefinedInitializers(_)
\* Each snapshot is taken after appending the selected pair and erasing its ID.
ScheduleLoopReturns ==
    \A p \in Inputs : \A packet : Returns(p,packet) =>
      LET d == LayoutOrder(packet)
          n == Len(d)
          h == ScheduleTrace(packet)
          typed == RefinedInitializers(packet)
      IN /\ d = Decls(p)
         /\ \A k \in Keys : RequiredIDs(packet,k) \cap Keys = ReadsOf(p)[k]
         /\ DOMAIN h = 0..n /\ h[0].remaining = Keys /\ h[0].order = <<>>
         /\ h[n].remaining = {}
         /\ \A i \in 1..n :
              LET prev == h[i-1]
                  j == h[i].selectedIndex
                  key == d[j]
                  ready(k) == k \in prev.remaining /\ RequiredIDs(packet,k) \cap prev.remaining = {}
              IN /\ j \in 1..n /\ ready(key)
                 /\ \A k \in 1..(j-1) : ~ready(d[k])
                 /\ h[i].order = HistoryAppend(prev.order,i-1,key)
                 /\ h[i].remaining = prev.remaining \ {key}
         /\ DOMAIN typed = 1..n /\ \A i \in 1..n : typed[i].id = h[n].order[i]
         /\ ReturnedOrder(packet) = [i \in 1..n |-> typed[i].id]

THEOREM ReturnedInitializerPairsHaveTheStableDependencyOrder ==
    ASSUME WellFoundedDeclarationDependencies, ScheduleLoopReturns
    PROVE ReturnedScheduleUsesDeclaredDependencies
    PROOF
    <1>. SUFFICES ASSUME NEW p \in Inputs, NEW packet, Returns(p,packet)
                  PROVE GeneratedDependencyOrder(Len(Decls(p)),Decls(p),ReadsOf(p),ReturnedOrder(packet))
         BY DEF ReturnedScheduleUsesDeclaredDependencies
    <1>. DEFINE d == Decls(p)
                n == Len(d)
                h == ScheduleTrace(packet)
                P(i) == /\ GeneratedDependencyPrefix(n,d,ReadsOf(p),i,h[i].order)
                        /\ h[i].remaining = Keys \ PrefixKeys(h[i].order,i)
    <1>1. P(0) BY SMT DEF P,h,d,n,GeneratedDependencyPrefix,PrefixKeys,ScheduleLoopReturns,
                            WellFoundedDeclarationDependencies,InitializationOrder
    <1>2. \A i \in 1..n : (\A j \in 0..(i-1) : P(j)) => P(i)
        BY AppendingTheFirstReadyKeyExtendsDependencyPrefix, SMT
           DEF P,h,d,n,ScheduleLoopReturns,FirstReadyDeclaration,GeneratedReadyKeys,
               WellFoundedDeclarationDependencies
    <1>3. P(n) BY <1>1,<1>2,FiniteIndexedPrefixProperty DEF n,d,WellFoundedDeclarationDependencies,InitializationOrder
    <1>. QED BY <1>3, SMT DEF P,h,d,n,ScheduleLoopReturns,GeneratedDependencyPrefix,
            GeneratedDependencyOrder,InitializationOrder,PrefixKeys,WellFoundedDeclarationDependencies

\* A failed .first(where:) throws before ordered.append. Keep the successful
\* prefix at that position. Later indices cannot extend the short prefix.
FirstReadyPositions(d,req,prior) ==
    {i \in DOMAIN d : FirstReadyDeclaration(Len(d),d,
        GeneratedReadyKeys(req,Keys \ PrefixKeys(prior,Len(prior))),i)}

AppendFirstReadyID(d,req,prior,k) ==
    LET positions == FirstReadyPositions(d,req,prior)
    IN IF Len(prior)#k-1 \/ positions={} THEN prior
       ELSE Append(prior,d[CHOOSE i \in positions : TRUE])

InitializerScanTable(d,req) ==
    LET scanned[j \in 0..Len(d)] ==
        IF j=0 THEN <<>> ELSE AppendFirstReadyID(d,req,scanned[j-1],j)
    IN scanned

ScannedInitializerIDs(d,req,n) == InitializerScanTable(d,req)[n]

LOCAL InitScanInduction == INSTANCE NaturalsInduction

LOCAL THEOREM InitializerScanEquations ==
    ASSUME NEW d, Len(d) \in Nat, NEW req
    PROVE /\ ScannedInitializerIDs(d,req,0) = <<>>
          /\ \A k \in 1..Len(d) :
              ScannedInitializerIDs(d,req,k) = AppendFirstReadyID(d,req,ScannedInitializerIDs(d,req,k-1),k)
PROOF
<1>. DEFINE table == InitializerScanTable(d,req)
            start == <<>>
            n == Len(d)
            Step(prior,k) == AppendFirstReadyID(d,req,prior,k)
<1>hyp. InitScanInduction!FiniteNatInductiveDefHypothesis(table,start,Step,0,n)
    BY DEF InitScanInduction!FiniteNatInductiveDefHypothesis,table,InitializerScanTable,Step,start,n
<1>bounds. 0 \in Nat /\ n \in Nat
    BY ONLY (Len(d) \in Nat),SMT DEF n
<1>eq. InitScanInduction!FiniteNatInductiveDefConclusion(table,start,Step,0,n)
    BY ONLY <1>hyp,<1>bounds,InitScanInduction!FiniteNatInductiveDef,IsaM("blast"),SMT
<1>. QED BY ONLY <1>eq,(Len(d) \in Nat),SMT
    DEF InitScanInduction!FiniteNatInductiveDefConclusion,table,Step,ScannedInitializerIDs,start,n

ReadsAlreadyInPrefix(req,xs) ==
    \A i \in DOMAIN xs : req[xs[i]] \subseteq PrefixKeys(xs,i-1)

THEOREM EachInitializerAppendUsesOnlyEarlierIDs ==
    ASSUME NEW d, InitializationOrder(Len(d),d), NEW req \in [Keys -> SUBSET Keys]
    PROVE LET out == ScannedInitializerIDs(d,req,Len(d))
          IN out \in Seq(Keys) /\ ReadsAlreadyInPrefix(req,out)
PROOF
<1>. DEFINE scan(k) == ScannedInitializerIDs(d,req,k)
            P(k) == scan(k) \in Seq(Keys) /\ ReadsAlreadyInPrefix(req,scan(k))
<1>n. Len(d) \in Nat BY ONLY InitializationOrder(Len(d),d) DEF InitializationOrder
<1>scan. /\ scan(0) = <<>>
         /\ \A k \in 1..Len(d) : scan(k)=AppendFirstReadyID(d,req,scan(k-1),k)
    BY ONLY <1>n,InitializerScanEquations DEF scan
<1>base. P(0) BY ONLY <1>scan,EmptySeq,SMT DEF P,ReadsAlreadyInPrefix
<1>step. ASSUME NEW k \in 1..Len(d), P(k-1) PROVE P(k)
    <2>. DEFINE prior == scan(k-1)
                positions == FirstReadyPositions(d,req,prior)
    <2>old. prior \in Seq(Keys) /\ ReadsAlreadyInPrefix(req,prior)
        BY ONLY P(k-1) DEF prior,P
    <2>same. CASE Len(prior)#k-1 \/ positions={}
        BY ONLY <1>scan,<2>same,<2>old,(k \in 1..Len(d)),SMT DEF P,prior,positions,AppendFirstReadyID
    <2>append. CASE ~(Len(prior)#k-1 \/ positions={})
        <3>full. Len(prior)=k-1 /\ positions#{}
            BY ONLY <2>append,SMT
        <3>. DEFINE j == CHOOSE i \in positions : TRUE
                    next == d[j]
                    out == Append(prior,next)
        <3>exists. \E i \in positions : TRUE BY ONLY <3>full,SMT
        <3>chosen. j \in positions BY ONLY <3>exists,Zenon DEF j
        <3>. DEFINE ready == GeneratedReadyKeys(req,Keys \ PrefixKeys(prior,Len(prior)))
        <3>first. FirstReadyDeclaration(Len(d),d,ready,j)
            BY ONLY <3>chosen,SMT DEF positions,FirstReadyPositions,ready
        <3>member. next \in ready
            BY ONLY <3>first DEF FirstReadyDeclaration,next
        <3>facts. next \in Keys /\ req[next] \cap (Keys \ PrefixKeys(prior,Len(prior))) = {}
            BY ONLY <3>member,SMT DEF ready,GeneratedReadyKeys
        <3>ready. next \in Keys /\ req[next] \cap (Keys \ PrefixKeys(prior,k-1)) = {}
            BY ONLY <3>facts,<3>full,SMT
        <3>dependencies. req[next] \subseteq PrefixKeys(prior,k-1)
            BY ONLY <3>ready,(req \in [Keys -> SUBSET Keys]),SMT
        <3>shape. /\ out \in Seq(Keys) /\ DOMAIN out=1..k /\ out[k]=next
                   /\ DOMAIN prior=1..(k-1) /\ \A t \in 1..(k-1) : out[t]=prior[t]
            BY ONLY <2>old,<3>full,<3>ready,(k \in 1..Len(d)),AppendProperties,LenProperties,SMT DEF out
        <3>prefixes. \A i \in 1..k : PrefixKeys(out,i-1)=PrefixKeys(prior,i-1)
            BY ONLY <3>shape,SMT DEF PrefixKeys
        <3>reads. ReadsAlreadyInPrefix(req,out)
            BY ONLY <2>old,<3>dependencies,<3>shape,<3>prefixes,SMT DEF ReadsAlreadyInPrefix
        <3>step. scan(k)=AppendFirstReadyID(d,req,prior,k)
            BY ONLY <1>scan,(k \in 1..Len(d)),SMT DEF prior
        <3>append. AppendFirstReadyID(d,req,prior,k)=out
            BY ONLY <3>full,Zenon DEF positions,out,next,j,AppendFirstReadyID
        <3>returned. scan(k)=out BY ONLY <3>step,<3>append,SMT
        <3>. QED BY ONLY <3>returned,<3>shape,<3>reads DEF P
    <2>. QED BY ONLY <2>same,<2>append,PTL
<1>. DEFINE B(k) == k \in 0..Len(d) => P(k)
<1>zero. B(0) BY ONLY <1>base DEF B
<1>succ. ASSUME NEW k \in Nat, B(k) PROVE B(k+1)
    <2>. SUFFICES ASSUME k+1 \in 0..Len(d) PROVE P(k+1)
        BY DEF B
    <2>range. /\ k+1 \in 1..Len(d) /\ k \in 0..Len(d)
        BY ONLY <1>n,(k \in Nat),(k+1 \in 0..Len(d)),IsaM("auto")
    <2>. QED BY <1>step,<2>range,B(k),SMT DEF B
<1>all. \A k \in Nat : B(k)
    BY <1>zero,<1>succ,NatInduction
<1>. QED BY ONLY <1>all,<1>n,SMT DEF B,P,scan

THEOREM ScanningReadyIDsConstructsEachStablePrefix ==
    ASSUME NEW d, NEW req \in [Keys -> SUBSET Keys], NEW order,
           InitializationOrder(Len(d),d), GeneratedDependencyOrder(Len(d),d,req,order)
    PROVE ScannedInitializerIDs(d,req,Len(d)) = order
    PROOF
    <1>. DEFINE scan(k) == ScannedInitializerIDs(d,req,k)
                P(k) == /\ scan(k) \in Seq(Keys) /\ Len(scan(k)) = k
                        /\ \A j \in 1..k : scan(k)[j] = order[j]
    <1>n. Len(d) \in Nat
        BY ONLY InitializationOrder(Len(d),d) DEF InitializationOrder
    <1>scan. /\ scan(0) = <<>>
             /\ \A k \in 1..Len(d) : scan(k)=AppendFirstReadyID(d,req,scan(k-1),k)
        BY ONLY <1>n,InitializerScanEquations DEF scan
    <1>base. P(0) BY ONLY <1>scan,EmptySeq,SMT DEF P
    <1>step. ASSUME NEW k \in 1..Len(d), P(k-1) PROVE P(k)
        <2>. DEFINE old == scan(k-1)
                    ready == GeneratedReadyKeys(req,Keys \ PrefixKeys(old,k-1))
                    positions == FirstReadyPositions(d,req,old)
        <2>old. /\ old \in Seq(Keys) /\ Len(old)=k-1 /\ \A j \in 1..(k-1) : old[j]=order[j]
            BY ONLY P(k-1) DEF old,P
        <2>ready. ready = GeneratedReadyKeys(req,Keys \ PrefixKeys(order,k-1))
            BY ONLY <2>old,SMT DEF ready,PrefixKeys
        <2>first. PICK i \in DOMAIN d : FirstReadyDeclaration(Len(d),d,ready,i) /\ d[i]=order[k]
            BY ONLY <2>ready,(k \in 1..Len(d)),InitializationOrder(Len(d),d),
               GeneratedDependencyOrder(Len(d),d,req,order),SMT DEF GeneratedDependencyOrder,InitializationOrder
        <2>unique. \A j \in DOMAIN d : FirstReadyDeclaration(Len(d),d,ready,j) => j=i
            BY ONLY <2>first,SMT DEF FirstReadyDeclaration
        <2>positions. positions={i}
            BY ONLY <2>first,<2>unique,<2>old,SMT DEF positions,FirstReadyPositions,ready
        <2>choice. (CHOOSE j \in positions : TRUE)=i
            BY ONLY <2>positions,Zenon
        <2>returned. scan(k)=Append(old,order[k])
            BY ONLY <1>scan,<2>first,<2>choice,<2>positions,<2>old,(k \in 1..Len(d)),SMT
                DEF AppendFirstReadyID,old,positions
        <2>new. order[k] \in Keys
            BY ONLY GeneratedDependencyOrder(Len(d),d,req,order),(k \in 1..Len(d)),SMT
                DEF GeneratedDependencyOrder,InitializationOrder
        <2>extended. /\ scan(k) \in Seq(Keys) /\ Len(scan(k))=k /\ scan(k)[k]=order[k]
                     /\ \A j \in 1..(k-1) : scan(k)[j]=old[j]
            BY <2>returned,<2>old,<2>new,AppendProperties,SMT
        <2>. QED BY ONLY <2>extended,<2>old,SMT DEF P
    <1>. DEFINE B(k) == k \in 0..Len(d) => P(k)
    <1>zero. B(0) BY ONLY <1>base DEF B
    <1>succ. ASSUME NEW k \in Nat, B(k) PROVE B(k+1)
        <2>. SUFFICES ASSUME k+1 \in 0..Len(d) PROVE P(k+1)
            BY DEF B
        <2>range. /\ k+1 \in 1..Len(d) /\ k \in 0..Len(d)
            BY ONLY <1>n,(k \in Nat),(k+1 \in 0..Len(d)),IsaM("auto")
        <2>. QED BY <1>step,<2>range,B(k),SMT DEF B
    <1>all. \A k \in Nat : B(k)
        BY <1>zero,<1>succ,NatInduction
    <1>last. P(Len(d)) BY ONLY <1>all,<1>n,SMT DEF B
    <1>. QED BY ONLY <1>last,GeneratedDependencyOrder(Len(d),d,req,order),SeqDef,LenProperties,SMT
        DEF P,scan,GeneratedDependencyOrder,InitializationOrder

RequiredDeclarationIDs(packet) ==
    [k \in Keys |-> RequiredIDs(packet,k) \cap Keys]

ReturnedPairsFromDeclarationScan ==
    \A p \in Inputs : \A packet : Returns(p,packet) =>
        LET d == LayoutOrder(packet)
            req == RequiredDeclarationIDs(packet)
        IN /\ d=Decls(p) /\ req=ReadsOf(p)
           /\ ReturnedOrder(packet)=ScannedInitializerIDs(d,req,Len(d))

ReqState(pending,found) == [pending |-> pending, found |-> found]
RequirementSets(t,i) ==
    LET reads[j \in DOMAIN t] ==
        CASE t[j].tag="literal" -> {}
          [] t[j].tag="read" -> {t[j].id}
          [] OTHER -> reads[t[j].left] \cup reads[t[j].right]
    IN reads[i]
RequirementCost(t,i) ==
    LET cost[j \in DOMAIN t] ==
        IF t[j].tag="add" THEN 1+cost[t[j].left]+cost[t[j].right] ELSE 1
    IN cost[i]
RequirementTree(t) ==
    /\ DOMAIN t=1..Len(t) /\ Len(t)>0
    /\ \A i \in DOMAIN t :
         /\ t[i].tag \in {"literal","read","add"}
         /\ (t[i].tag="add" => t[i].left \in 1..(i-1) /\ t[i].right \in 1..(i-1))
RequirementPop(t,s) ==
    IF s.pending= <<>> THEN s
    ELSE LET i == s.pending[Len(s.pending)]
             rest == SubSeq(s.pending,1,Len(s.pending)-1)
         IN CASE t[i].tag="read" -> ReqState(rest,s.found \cup {t[i].id})
              [] t[i].tag="literal" -> ReqState(rest,s.found)
              [] OTHER -> ReqState(rest \o <<t[i].left,t[i].right>>,s.found)
RequirementPops(t,s,n) ==
    LET pops[j \in Nat] == IF j=0 THEN s ELSE RequirementPop(t,pops[j-1])
    IN pops[n]

THEOREM RequirementPopSegmentsConcatenate ==
    ASSUME NEW t, NEW s, NEW n \in Nat, NEW m \in Nat
    PROVE RequirementPops(t,s,n+m)=RequirementPops(t,RequirementPops(t,s,n),m)
    PROOF
    <1>. DEFINE P(j) == \A start :
           RequirementPops(t,start,j+m)=RequirementPops(t,RequirementPops(t,start,j),m)
    <1>1. P(0) BY DEF P,RequirementPops
    <1>2. \A j \in Nat : P(j) => P(j+1) BY SMT DEF P,RequirementPops
    <1>. QED BY <1>1,<1>2,FiniteIndexedPrefixProperty, SMT DEF P

THEOREM EveryInitializerOccurrenceRestoresThePendingPrefix ==
    ASSUME NEW t, RequirementTree(t), NEW i \in DOMAIN t
    PROVE \A prefix \in Seq(DOMAIN t) : \A found :
        RequirementPops(t,ReqState(Append(prefix,i),found),RequirementCost(t,i))=
        ReqState(prefix,found \cup RequirementSets(t,i))
    PROOF
    <1>. DEFINE P(j) == \A k \in 1..j :
            /\ RequirementCost(t,k) \in Nat \ {0}
            /\ \A rest \in Seq(DOMAIN t) : \A seen :
                  RequirementPops(t,ReqState(Append(rest,k),seen),RequirementCost(t,k))=
                  ReqState(rest,seen \cup RequirementSets(t,k))
    <1>1. P(0) BY SMT DEF P
    <1>2. ASSUME NEW j \in DOMAIN t, P(j-1) PROVE P(j)
        <2>1. CASE t[j].tag="add"
           <3>1. t[j].left \in 1..(j-1) /\ t[j].right \in 1..(j-1)
              BY <2>1 DEF RequirementTree
           <3>. QED BY <2>1,<3>1,RequirementPopSegmentsConcatenate, SMT
                  DEF P,RequirementPops,RequirementCost,RequirementSets,RequirementPop,ReqState,Append,SubSeq
        <2>2. CASE t[j].tag \in {"literal","read"}
            BY <2>2, SMT DEF P,RequirementPops,RequirementCost,RequirementSets,RequirementPop,ReqState,Append,SubSeq
        <2>. QED BY <2>1,<2>2, SMT DEF RequirementTree
    <1>. QED BY <1>1,<1>2,FiniteIndexedPrefixProperty, SMT DEF P,RequirementTree

THEOREM InitializerRootPopsLeaveExactlyItsReads ==
    ASSUME NEW t, RequirementTree(t)
    PROVE RequirementPops(t,ReqState(<<Len(t)>>,{}),RequirementCost(t,Len(t))) =
          ReqState(<<>>,RequirementSets(t,Len(t)))
PROOF
<1>root. Len(t) \in DOMAIN t
    BY ONLY RequirementTree(t),SMT DEF RequirementTree
<1>empty. <<>> \in Seq(DOMAIN t) BY ONLY SMT
<1>result. RequirementPops(t,ReqState(Append(<<>>,Len(t)),{}),RequirementCost(t,Len(t))) =
             ReqState(<<>>,{} \cup RequirementSets(t,Len(t)))
    BY ONLY RequirementTree(t),<1>root,<1>empty,EveryInitializerOccurrenceRestoresThePendingPrefix,SMT
<1>. QED BY ONLY <1>result,SMT

CONSTANT RequirementNodes(_,_)
RequirementAndScheduleOperations ==
    \A p \in Inputs : \A pkg : Returns(p,pkg) =>
        LET decls == LayoutOrder(pkg)
            req == RequiredDeclarationIDs(pkg)
        IN /\ decls=Decls(p) /\ DOMAIN ReadsOf(p)=Keys
           /\ \A k \in Keys :
                 LET t == RequirementNodes(pkg,k)
                     root == Len(t)
                     stop == RequirementPops(t,ReqState(<<root>>,{}),RequirementCost(t,root))
                 IN /\ RequirementTree(t)
                    /\ ReadsOf(p)[k]=RequirementSets(t,root) \cap Keys
                    /\ (stop.pending= <<>> => RequiredIDs(pkg,k)=stop.found)
           /\ ReturnedOrder(pkg)=ScannedInitializerIDs(decls,req,Len(decls))

THEOREM SourceReadsDetermineSchedulerDependencies ==
    ASSUME RequirementAndScheduleOperations
    PROVE ReturnedPairsFromDeclarationScan
    PROOF
    <1>1. \A p \in Inputs : \A pkg : Returns(p,pkg) => \A k \in Keys :
          RequiredIDs(pkg,k) \cap Keys=ReadsOf(p)[k]
        <2>. TAKE p \in Inputs
        <2>. TAKE pkg
        <2>. SUFFICES ASSUME Returns(p,pkg) PROVE \A k \in Keys :
                    RequiredIDs(pkg,k) \cap Keys=ReadsOf(p)[k]
            OBVIOUS
        <2>. TAKE k \in Keys
        <2>. DEFINE t == RequirementNodes(pkg,k)
        <2>tree. RequirementTree(t)
            BY ONLY RequirementAndScheduleOperations,Returns(p,pkg),(p \in Inputs),(k \in Keys),SMT
               DEF RequirementAndScheduleOperations,t
        <2>done. RequirementPops(t,ReqState(<<Len(t)>>,{}),RequirementCost(t,Len(t))) =
                   ReqState(<<>>,RequirementSets(t,Len(t)))
            BY ONLY <2>tree,InitializerRootPopsLeaveExactlyItsReads
        <2>. QED BY ONLY RequirementAndScheduleOperations,Returns(p,pkg),(p \in Inputs),(k \in Keys),
                    <2>done,SMT DEF RequirementAndScheduleOperations,ReqState,t
    <1>. QED BY <1>1, SMT DEF RequirementAndScheduleOperations,ReturnedPairsFromDeclarationScan,RequiredDeclarationIDs

\* Physical part of contract 23. On normal return orderedInitializations
\* has removed each layout ID once. The validator also rejects missing or
\* duplicate IDs. The source/read correspondence comes independently from 24.
ReturnedInitializerIDCoverage ==
    \A p \in Inputs : \A packet : Returns(p,packet) =>
        LET d == LayoutOrder(packet)
        IN /\ InitializationOrder(Len(d),d)
           /\ InitializationOrder(Len(d),ReturnedOrder(packet))

THEOREM ReturnedInitializerIDsDetermineTheSourceReadRank ==
    ASSUME EveryArithmeticInputCompiles, RequirementAndScheduleOperations, ReturnedInitializerIDCoverage
    PROVE WellFoundedDeclarationDependencies
PROOF
<1>. SUFFICES ASSUME NEW p \in Inputs
             PROVE /\ InitializationOrder(Len(Decls(p)),Decls(p))
                   /\ ReadsOf(p) \in [Keys -> SUBSET Keys]
                   /\ \E rank \in [Keys -> Nat] :
                          \A k \in Keys : \A dep \in ReadsOf(p)[k] : rank[dep] < rank[k]
    BY DEF WellFoundedDeclarationDependencies
<1>packet. PICK pkg : Returns(p,pkg)
    BY ONLY (p \in Inputs),EveryArithmeticInputCompiles,Zenon DEF EveryArithmeticInputCompiles
<1>. DEFINE d == LayoutOrder(pkg)
            req == RequiredDeclarationIDs(pkg)
            order == ReturnedOrder(pkg)
            at(k) == CHOOSE i \in 1..Len(d) : order[i]=k
            rank == [k \in Keys |-> at(k)]
<1>matched. /\ d=Decls(p) /\ req=ReadsOf(p) /\ order=ScannedInitializerIDs(d,req,Len(d))
    BY ONLY (p \in Inputs),<1>packet,RequirementAndScheduleOperations,
       SourceReadsDetermineSchedulerDependencies,SMT DEF ReturnedPairsFromDeclarationScan,d,req,order
<1>coverage. /\ InitializationOrder(Len(d),d) /\ InitializationOrder(Len(d),order)
    BY ONLY (p \in Inputs),<1>packet,ReturnedInitializerIDCoverage,SMT DEF ReturnedInitializerIDCoverage,d,order
<1>typed. req \in [Keys -> SUBSET Keys]
    BY ONLY IsaM("auto") DEF req,RequiredDeclarationIDs
<1>prior. ReadsAlreadyInPrefix(req,order)
    BY ONLY <1>coverage,<1>matched,<1>typed,EachInitializerAppendUsesOnlyEarlierIDs
<1>indices. \A k \in Keys : /\ at(k) \in 1..Len(d) /\ order[at(k)]=k
    <2>. TAKE k \in Keys
    <2>exists. \E i \in 1..Len(d) : order[i]=k
        BY ONLY (k \in Keys),<1>coverage,SMT DEF InitializationOrder,PrefixKeys
    <2>. QED BY ONLY <2>exists,Zenon DEF at
<1>type. rank \in [Keys -> Nat]
    BY ONLY <1>indices,SMT DEF rank
<1>decreases. \A k \in Keys : \A dep \in req[k] : rank[dep] < rank[k]
    <2>. TAKE k \in Keys
    <2>. TAKE dep \in req[k]
    <2>key. dep \in Keys BY ONLY <1>typed,(k \in Keys),(dep \in req[k]),SMT
    <2>read. dep \in PrefixKeys(order,at(k)-1)
        BY ONLY <1>indices,<1>coverage,<1>prior,(k \in Keys),(dep \in req[k]),SMT
           DEF InitializationOrder,ReadsAlreadyInPrefix
    <2>index. PICK j \in 1..(at(k)-1) : order[j]=dep
        BY ONLY <2>read,IsaM("auto") DEF PrefixKeys
    <2>unique. j=at(dep)
        BY ONLY <1>coverage,<1>indices,<2>key,<2>index,(k \in Keys),SMT DEF InitializationOrder
    <2>before. at(dep)<at(k)
        BY ONLY <2>index,<2>unique,<1>indices,(k \in Keys),SMT
    <2>slots. /\ rank[dep]=at(dep) /\ rank[k]=at(k)
        BY ONLY <2>key,(k \in Keys),IsaM("simp") DEF rank
    <2>. QED BY ONLY <2>before,<2>slots,SMT
<1>witness. \E r \in [Keys -> Nat] : \A k \in Keys : \A dep \in req[k] : r[dep]<r[k]
    BY ONLY <1>decreases,<1>type,Zenon
<1>. QED BY ONLY <1>matched,<1>coverage,<1>typed,<1>witness,SMT

THEOREM ReconstructedPairOrderSuppliesInitialization ==
    ASSUME WellFoundedDeclarationDependencies, ReturnedPairsFromDeclarationScan
    PROVE ReturnedScheduleUsesDeclaredDependencies
    BY RankedDependenciesConstructACompleteStableOrder,ScanningReadyIDsConstructsEachStablePrefix, SMT
       DEF WellFoundedDeclarationDependencies,ReturnedPairsFromDeclarationScan,ReturnedScheduleUsesDeclaredDependencies

THEOREM AuthoredAndReturnedInitializerSchedulesCoincide ==
    ASSUME WellFoundedDeclarationDependencies, ReturnedScheduleUsesDeclaredDependencies, NEW p \in Inputs,
           NEW packet, Returns(p,packet)
    PROVE /\ \E order : AuthoredInitializerOrder(p,order)
          /\ \A order : AuthoredInitializerOrder(p,order) => order = ReturnedOrder(packet)
    BY RankedDependenciesConstructACompleteStableOrder,
       StableDependencyOrdersHaveTheSamePrefixes
       DEF WellFoundedDeclarationDependencies, ReturnedScheduleUsesDeclaredDependencies, AuthoredInitializerOrder

\* EvalAt evaluates a literal/read/add expression in the reached bindings with left failure priority. SelectAt returns keep, drop or error. PhysicalStage denotes the corresponding Swift or TLA evaluation prefix.
PhysicalInitializerStepsImplementReachedLeaves ==
    \A p \in Inputs : \A packet : Returns(p,packet) =>
        \A side \in InitializationBackends :
            LET order == ReturnedOrder(packet)
            IN /\ PhysicalStage(packet,side,0) = <<LiveInitializerBranch(EntryOf(p), <<>>)>>
               /\ \A i \in 1..Len(order) :
                   PhysicalStage(packet,side,i-1) = AuthoredInitializerPrefix(p,order,i-1) =>
                     PhysicalStage(packet,side,i) =
                         AdvanceInitializerBranches(p,order[i],PhysicalStage(packet,side,i-1))

CONSTANTS SlotKey(_, _, _), SlotOrdinal(_, _, _), SlotOutcome(_, _, _, _)
PhysicalSlotBranch(packet,side,i,b) ==
    IF b.kind = "error" THEN b
    ELSE LET v == SlotOutcome(packet,side,i,b)
         IN IF v.kind = "error"
            THEN [kind |-> "error",event |-> [site |-> [kind |-> "initializer",ordinal |-> SlotOrdinal(packet,side,i)],
                        payload |-> v.payload, entry |-> b.entry, before |-> b.prefix]]
            ELSE [kind |-> "live", entry |-> b.entry,
                  prefix |-> Append(b.prefix,[key |-> SlotKey(packet,side,i),value |-> v.value])]

InitializerSlotEquations ==
    \A p \in Inputs : \A packet : Returns(p,packet) => \A side \in InitializationBackends :
      LET order == ReturnedOrder(packet)
      IN /\ PhysicalStage(packet,side,0) = <<LiveInitializerBranch(EntryOf(p),<<>>)>>
         /\ \A i \in 1..Len(order) :
             LET prev == PhysicalStage(packet,side,i-1)
                 key == order[i]
             IN /\ SlotKey(packet,side,i) = key /\ SlotOrdinal(packet,side,i) = Ordinal(p,key)
                /\ PhysicalStage(packet,side,i) =
                     [j \in 1..Len(prev) |-> PhysicalSlotBranch(packet,side,i,prev[j])]
                /\ \A b \in {prev[j] : j \in DOMAIN prev} :
                     b.kind = "live" => SlotOutcome(packet,side,i,b) = EvalAt(p,key,b)

THEOREM SlotReturnsExtendOnlySuccessfulPrefixes ==
    ASSUME InitializerSlotEquations
    PROVE PhysicalInitializerStepsImplementReachedLeaves
    PROOF
    <1>. SUFFICES ASSUME NEW p \in Inputs, NEW packet, Returns(p,packet), NEW side \in InitializationBackends,
                         NEW i \in 1..Len(ReturnedOrder(packet))
                  PROVE LET prev == PhysicalStage(packet,side,i-1)
                        IN prev = AuthoredInitializerPrefix(p,ReturnedOrder(packet),i-1) =>
                           PhysicalStage(packet,side,i) = AdvanceInitializerBranches(p,ReturnedOrder(packet)[i],prev)
         BY DEF PhysicalInitializerStepsImplementReachedLeaves,InitializerSlotEquations
    <1>. DEFINE order == ReturnedOrder(packet)
                P(k) == \A j \in DOMAIN AuthoredInitializerPrefix(p,order,k) :
                          AuthoredInitializerPrefix(p,order,k)[j].kind \in {"live","error"}
    <1>1. P(0) BY DEF P,AuthoredInitializerPrefix,LiveInitializerBranch
    <1>2. \A k \in 1..(i-1) : (\A t \in 0..(k-1) : P(t)) => P(k)
        BY SMT DEF P,AuthoredInitializerPrefix,AdvanceInitializerBranches,AdvanceInitializer,
                   LiveInitializerBranch,ReachedInitializerError,Len
    <1>3. P(i-1) BY <1>1,<1>2,FiniteIndexedPrefixProperty, SMT
    <1>. QED BY <1>3, SMT DEF P,order,InitializerSlotEquations,AdvanceInitializerBranches,
                 AdvanceInitializer,PhysicalSlotBranch,ReachedInitializerError,LiveInitializerBranch

\* Terminal branches include filtered states and reached failures in encounter order.
TerminalBranchesImplementSelection ==
    \A p \in Inputs : \A packet : Returns(p,packet) =>
        \A side \in InitializationBackends :
            LET stage == PhysicalStage(packet,side,Len(ReturnedOrder(packet)))
                xs == TerminalBranches(packet,side)
            IN /\ xs = [j \in 1..Len(stage) |-> xs[j]]
               /\ \A j \in DOMAIN xs :
                    LET expected == SelectInitialBranch(p,stage[j])
                        actual == xs[j]
                    IN /\ actual.kind = expected.kind
                       /\ (expected.kind = "state" =>
                            /\ actual.state.fields = expected.state.fields
                            /\ actual.state.control = expected.state.control
                            /\ DOMAIN actual.state = {"fields","control"})
                       /\ (expected.kind = "error" => actual.event = expected.event)

PhysicalCollectorRetainsStatesAndOrderedErrors ==
    \A p \in Inputs : \A packet : Returns(p,packet) =>
        \A side \in InitializationBackends :
            PhysicalResult(packet,side) = InitialObservationOfBranches(TerminalBranches(packet,side))

EventMembers(xs) == {xs[i] : i \in 1..Len(xs)}
DecodeSingleEvent(events) ==
    IF events = {} THEN <<>> ELSE <<CHOOSE e \in events : TRUE>>

THEOREM OneReachedBranchDeterminesItsErrorSequence ==
    ASSUME NEW b
    PROVE DecodeSingleEvent(EventMembers(OrderedInitializationErrors(<<b>>))) =
          OrderedInitializationErrors(<<b>>)
    BY SMT DEF DecodeSingleEvent,EventMembers,OrderedInitializationErrors,Head,Tail

HistoriesDistinguishedByEventSet(H) ==
    \A h,g \in H : EventMembers(h) = EventMembers(g) => h = g

THEOREM EventSetDecodesExactlyTheDistinguishedHistories ==
    ASSUME NEW H
    PROVE (\E decode : \A h \in H : decode[EventMembers(h)] = h)
          <=> HistoriesDistinguishedByEventSet(H)
    PROOF
    <1>1. ASSUME \E decode : \A h \in H : decode[EventMembers(h)] = h
          PROVE HistoriesDistinguishedByEventSet(H)
        BY SMT DEF HistoriesDistinguishedByEventSet
    <1>2. ASSUME HistoriesDistinguishedByEventSet(H)
          PROVE \E decode : \A h \in H : decode[EventMembers(h)] = h
        <2>. DEFINE images == {EventMembers(h) : h \in H}
                    d == [s \in images |-> CHOOSE h \in H : EventMembers(h) = s]
        <2>1. \A h \in H : d[EventMembers(h)] = h
            BY SMT DEF images,d,HistoriesDistinguishedByEventSet
        <2>. QED BY <2>1
    <1>. QED BY <1>1,<1>2

THEOREM EventUnionForgetsOrderAndMultiplicity ==
    ASSUME NEW a, NEW b, a # b
    PROVE /\ ~HistoriesDistinguishedByEventSet({<<a,b>>,<<b,a>>})
          /\ ~HistoriesDistinguishedByEventSet({<<a>>,<<a,a>>})
    BY SMT DEF HistoriesDistinguishedByEventSet,EventMembers

NamesInBefore(xs) == {xs[i].name : i \in DOMAIN xs}
PrefixFromBefore(keys,names,xs) ==
    [j \in DOMAIN keys |->
        LET i == CHOOSE i \in DOMAIN xs : xs[i].name=names[keys[j]]
        IN [key |-> keys[j],value |-> xs[i].value]]

THEOREM NamedBeforeEntriesRecoverTheScheduledPrefix ==
    ASSUME NEW keySet, NEW keys \in Seq(keySet), NEW names, NEW prefix, NEW xs,
           prefix=[j \in DOMAIN keys |-> prefix[j]], DOMAIN names=keySet,
           \A j \in DOMAIN keys : prefix[j]=[key |-> keys[j],value |-> prefix[j].value],
           NamesInBefore(xs)={names[keys[j]] : j \in DOMAIN keys},
           \A i,l \in DOMAIN xs : xs[i].name=xs[l].name => i=l,
           \A j \in DOMAIN keys : \E i \in DOMAIN xs :
               xs[i].name=names[keys[j]] /\ xs[i].value=prefix[j].value
    PROVE PrefixFromBefore(keys,names,xs)=prefix
    PROOF
    <1>1. \A j \in DOMAIN keys : PrefixFromBefore(keys,names,xs)[j]=prefix[j]
        BY SMT DEF PrefixFromBefore
    <1>tabulated. PrefixFromBefore(keys,names,xs)=[j \in DOMAIN keys |-> prefix[j]]
        BY ONLY <1>1,SMT DEF PrefixFromBefore
    <1>. QED BY ONLY <1>tabulated,(prefix=[j \in DOMAIN keys |-> prefix[j]]),SMT

\* Projection intentionally ignores any private metadata on a branch record.
CollectorStep(acc,b) ==
    [states |-> IF b.kind="state" THEN acc.states \cup {b.state} ELSE acc.states,
     failures |-> IF b.kind="error" THEN Append(acc.failures,b.event) ELSE acc.failures]
CollectAfter(acc,xs,i) ==
    LET collected[j \in (i-1)..Len(xs)] ==
        IF j=i-1 THEN acc ELSE CollectorStep(collected[j-1],xs[j])
    IN IF i>Len(xs) THEN acc ELSE collected[Len(xs)]
EmptyCollector == [states |-> {},failures |-> <<>>]

THEOREM VisitingTerminalBranchesProducesTheOrderedReturn ==
    ASSUME NEW branches, NEW xs \in Seq(branches)
    PROVE CollectAfter(EmptyCollector,xs,1)=InitialObservationOfBranches(xs)
    PROOF
    <1>. DEFINE P(d) == \A i \in 1..(Len(xs)+1) : Len(xs)+1-i=d =>
              \A acc : LET tail == SubSeq(xs,i,Len(xs))
                           obs == InitialObservationOfBranches(tail)
                       IN CollectAfter(acc,xs,i)=
                          [states |-> acc.states \cup obs.states,failures |-> acc.failures \o obs.failures]
    <1>1. P(0) BY SMT DEF P,CollectAfter,InitialObservationOfBranches,OrderedInitializationErrors,SubSeq
    <1>2. \A d \in 1..Len(xs) : P(d-1) => P(d)
        BY SMT DEF P,CollectAfter,CollectorStep,InitialObservationOfBranches,OrderedInitializationErrors,
                   SubSeq,Head,Tail,Append,\o
    <1>3. P(Len(xs)) BY <1>1,<1>2,FiniteIndexedPrefixProperty, SMT
    <1>. QED BY <1>3, SMT DEF P,EmptyCollector,SubSeq,InitialObservationOfBranches,\o

CONSTANTS InitialFailureOutput(_), RecordPrefixOrder(_,_), LayoutNames(_), RecordSite(_,_), RecordPayload(_,_)

\* Read a physically present operator. A nil aggregate is never interpreted as
\* a negative answer. A noSites result requires the exporter's complete empty catalog.
InitialFailureChannelReady(out) ==
    CASE out.form="events" -> TRUE
      [] out.form="selected" -> out.value=FALSE \/ DOMAIN out.value={"site","kind","operands","before"}
      [] out.form="noSites" -> out.sites= <<>>
      [] OTHER -> FALSE
RawInitialRecords(pkg) ==
    LET out == InitialFailureOutput(pkg)
    IN CASE out.form="events" -> out.value
         [] out.form="selected" -> IF out.value=FALSE THEN {} ELSE {out.value}
         [] out.form="noSites" -> {}
\* The exporter writes the variable ordinal, not its scheduling position.
\* Resolve it against the returned slots before ordering the named before entries.
AdditionSiteSlots(pkg,r) ==
    {i \in DOMAIN ReturnedOrder(pkg) : SlotOrdinal(pkg,"configuredTLA",i)=r.site}
BeforeRecordKeys(pkg,r) ==
    IF r.kind="integerOverflow.addition"
    THEN SubSeq(ReturnedOrder(pkg),1,(CHOOSE i \in AdditionSiteSlots(pkg,r) : TRUE)-1)
    ELSE RecordPrefixOrder(pkg,r)

DecodedInitialRecord(p,packet,r) ==
    LET addition == r.kind="integerOverflow.addition"
    IN [site |-> IF addition THEN [kind |-> "initializer",ordinal |-> r.site] ELSE RecordSite(packet,r),
        payload |-> IF addition THEN <<"integerOverflow","addition",r.operands>> ELSE RecordPayload(packet,r),
        entry |-> EntryOf(p),before |-> PrefixFromBefore(BeforeRecordKeys(packet,r),LayoutNames(packet),r.before)]

DecodedEventMembers(p,pkg) ==
    {DecodedInitialRecord(p,pkg,r) : r \in RawInitialRecords(pkg)}

TerminalCollectorEquations ==
    \A p \in Inputs : \A packet : Returns(p,packet) =>
      \A side \in InitializationBackends :
        LET xs == TerminalBranches(packet,side)
            obs == InitialObservationOfBranches(xs)
        IN IF side = "configuredTLA"
           THEN /\ DecodedEventMembers(p,packet) = EventMembers(obs.failures)
                /\ PhysicalResult(packet,side) =
                   [states |-> obs.states, failures |-> DecodeSingleEvent(DecodedEventMembers(p,packet))]
           ELSE PhysicalResult(packet,side) = obs

RecordDescribesTerminalEvent(p,pkg,r,e) ==
    LET ks == BeforeRecordKeys(pkg,r)
        names == LayoutNames(pkg)
    IN /\ ks \in Seq(Keys) /\ DOMAIN names=Keys /\ e=[site |-> e.site,payload |-> e.payload,entry |-> e.entry,before |-> e.before]
       /\ IF r.kind="integerOverflow.addition"
          THEN /\ \E i \in DOMAIN ReturnedOrder(pkg) : AdditionSiteSlots(pkg,r)={i}
               /\ e.site=[kind |-> "initializer",ordinal |-> r.site]
               /\ DOMAIN r.operands=1..2 /\ e.payload= <<"integerOverflow","addition",r.operands>>
          ELSE /\ RecordSite(pkg,r)=e.site /\ RecordPayload(pkg,r)=e.payload
       /\ EntryOf(p)=e.entry /\ e.before=[j \in DOMAIN ks |-> e.before[j]]
       /\ \A j \in DOMAIN ks : e.before[j]=[key |-> ks[j],value |-> e.before[j].value]
       /\ NamesInBefore(r.before)={names[ks[j]] : j \in DOMAIN ks}
       /\ \A i,l \in DOMAIN r.before : r.before[i].name=r.before[l].name => i=l
       /\ \A j \in DOMAIN ks : \E i \in DOMAIN r.before :
               r.before[i].name=names[ks[j]] /\ r.before[i].value=e.before[j].value

THEOREM MatchedRecordRetainsSiteOperandsAndOrderedPrefix ==
    ASSUME NEW p, NEW pkg, NEW r, NEW e, RecordDescribesTerminalEvent(p,pkg,r,e)
    PROVE DecodedInitialRecord(p,pkg,r)=e
    PROOF
    <1>before. PrefixFromBefore(BeforeRecordKeys(pkg,r),LayoutNames(pkg),r.before)=e.before
        BY NamedBeforeEntriesRecoverTheScheduledPrefix, SMT DEF RecordDescribesTerminalEvent
    <1>shape. /\ e=[site |-> e.site,payload |-> e.payload,entry |-> e.entry,before |-> e.before]
               /\ EntryOf(p)=e.entry
        BY ONLY RecordDescribesTerminalEvent(p,pkg,r,e),PTL DEF RecordDescribesTerminalEvent
    <1>fields. /\ e.site=(IF r.kind="integerOverflow.addition" THEN [kind |-> "initializer",ordinal |-> r.site]
                           ELSE RecordSite(pkg,r))
                /\ e.payload=(IF r.kind="integerOverflow.addition" THEN <<"integerOverflow","addition",r.operands>>
                              ELSE RecordPayload(pkg,r))
        BY ONLY RecordDescribesTerminalEvent(p,pkg,r,e),SMT DEF RecordDescribesTerminalEvent
    <1>. QED BY ONLY <1>before,<1>shape,<1>fields,SMT DEF DecodedInitialRecord

TerminalReturnOperations ==
    \A p \in Inputs : \A pkg : Returns(p,pkg) =>
      \A side \in InitializationBackends :
        LET xs == TerminalBranches(pkg,side)
            events == EventMembers(OrderedInitializationErrors(xs))
            raw == RawInitialRecords(pkg)
        IN /\ xs \in Seq({xs[i] : i \in DOMAIN xs})
           /\ IF side="configuredTLA"
              THEN /\ InitialFailureChannelReady(InitialFailureOutput(pkg))
                   /\ \A r \in raw : \E e \in events : RecordDescribesTerminalEvent(p,pkg,r,e)
                   /\ \A e \in events : \E r \in raw : RecordDescribesTerminalEvent(p,pkg,r,e)
                   /\ PhysicalResult(pkg,side)=[states |-> InitialObservationOfBranches(xs).states,
                          failures |-> DecodeSingleEvent(DecodedEventMembers(p,pkg))]
              ELSE PhysicalResult(pkg,side)=CollectAfter(EmptyCollector,xs,1)

THEOREM TerminalReturnOperationsSupplyTheCollectors ==
    ASSUME TerminalReturnOperations
    PROVE TerminalCollectorEquations
    PROOF
    <1>1. \A p \in Inputs : \A pkg : Returns(p,pkg) =>
             \A r \in RawInitialRecords(pkg) : \A e :
                 RecordDescribesTerminalEvent(p,pkg,r,e) => DecodedInitialRecord(p,pkg,r)=e
        BY MatchedRecordRetainsSiteOperandsAndOrderedPrefix
    <1>. QED BY <1>1,VisitingTerminalBranchesProducesTheOrderedReturn, SMT
        DEF TerminalReturnOperations,TerminalCollectorEquations,InitialObservationOfBranches,DecodedEventMembers

THEOREM MatchingTerminalEventsKeepOrder ==
    ASSUME NEW xs, NEW ys, NEW X, NEW Y, xs \in Seq(X), ys \in Seq(Y),
           Len(xs) = Len(ys),
           \A i \in DOMAIN xs :
             /\ xs[i].kind = ys[i].kind
             /\ (xs[i].kind = "error" => xs[i].event = ys[i].event)
    PROVE OrderedInitializationErrors(xs) = OrderedInitializationErrors(ys)
    PROOF
    <1> DEFINE P(n) == \A a \in Seq(X), b \in Seq(Y) :
            (Len(a) = n /\ Len(b) = n /\
             (\A i \in 1..n : a[i].kind = b[i].kind /\
                   (a[i].kind = "error" => a[i].event = b[i].event))) =>
            OrderedInitializationErrors(a) = OrderedInitializationErrors(b)
    <1>1. P(0) BY SMT DEF P, OrderedInitializationErrors
    <1>2. \A i \in 1..Len(xs) : (\A j \in 0..(i-1) : P(j)) => P(i)
        BY SMT DEF P, OrderedInitializationErrors, Head, Tail
    <1> QED BY <1>1, <1>2, FiniteIndexedPrefixProperty, SMT DEF P

THEOREM MaterializationAndCollectionDetermineThePhysicalReturn ==
    ASSUME NEW p \in Inputs, NEW packet, Returns(p,packet), NEW side \in InitializationBackends,
           TerminalBranchesImplementSelection, PhysicalCollectorRetainsStatesAndOrderedErrors
    PROVE PhysicalResult(packet,side) =
              CompleteInitialObservation(p,PhysicalStage(packet,side,Len(ReturnedOrder(packet))))
    BY MatchingTerminalEventsKeepOrder, SMT
       DEF TerminalBranchesImplementSelection, PhysicalCollectorRetainsStatesAndOrderedErrors,
           CompleteInitialObservation, InitialObservationOfBranches

THEOREM PhysicalInitializerPrefixesFollowTheAuthoredSchedule ==
    ASSUME NEW p \in Inputs, NEW packet, Returns(p,packet),
           NEW side \in InitializationBackends, PhysicalInitializerStepsImplementReachedLeaves,
           Len(ReturnedOrder(packet)) \in Nat
    PROVE \A i \in 0..Len(ReturnedOrder(packet)) :
        PhysicalStage(packet,side,i) = AuthoredInitializerPrefix(p,ReturnedOrder(packet),i)
    PROOF
    <1> DEFINE order == ReturnedOrder(packet)
               P(i) == PhysicalStage(packet,side,i) = AuthoredInitializerPrefix(p,order,i)
    <1>1. P(0) BY PhysicalInitializerStepsImplementReachedLeaves DEF P, order, PhysicalInitializerStepsImplementReachedLeaves, AuthoredInitializerPrefix
    <1>2. \A i \in 1..Len(order) : (\A j \in 0..(i-1) : P(j)) => P(i)
        BY PhysicalInitializerStepsImplementReachedLeaves, SMT DEF P, order, PhysicalInitializerStepsImplementReachedLeaves, AuthoredInitializerPrefix
    <1> QED BY <1>1, <1>2, FiniteIndexedPrefixProperty DEF P, order

THEOREM ArithmeticBranchCollectionPreservesOccurrenceOrder ==
    ASSUME TerminalCollectorEquations, TerminalBranchesImplementSelection,
           PhysicalInitializerStepsImplementReachedLeaves, WellFoundedDeclarationDependencies,
           ReturnedScheduleUsesDeclaredDependencies
    PROVE PhysicalCollectorRetainsStatesAndOrderedErrors
    PROOF
    <1>. SUFFICES ASSUME NEW p \in Inputs, NEW packet, Returns(p,packet), NEW side \in InitializationBackends
                  PROVE PhysicalResult(packet,side) = InitialObservationOfBranches(TerminalBranches(packet,side))
        BY DEF PhysicalCollectorRetainsStatesAndOrderedErrors
    <1>. DEFINE order == ReturnedOrder(packet)
                P(i) == DOMAIN AuthoredInitializerPrefix(p,order,i) = {1}
                xs == TerminalBranches(packet,side)
    <1>1. Len(order) \in Nat BY SMT DEF order,ReturnedScheduleUsesDeclaredDependencies,
                                              GeneratedDependencyOrder,InitializationOrder
    <1>2. P(0) BY DEF P,AuthoredInitializerPrefix
    <1>3. \A i \in 1..Len(order) : (\A j \in 0..(i-1) : P(j)) => P(i)
        BY SMT DEF P,AuthoredInitializerPrefix,AdvanceInitializerBranches,Len
    <1>4. P(Len(order)) BY <1>1,<1>2,<1>3,FiniteIndexedPrefixProperty
    <1>5. xs = <<xs[1]>> BY <1>1,<1>4,PhysicalInitializerPrefixesFollowTheAuthoredSchedule, SMT
        DEF xs,order,P,TerminalBranchesImplementSelection,Len
    <1>. QED BY <1>5,OneReachedBranchDeterminesItsErrorSequence, SMT
        DEF TerminalCollectorEquations,InitialObservationOfBranches,xs

\* Quantify over independently admissible inputs, all actual returns and
\* every source order. Existence prevents vacuous acceptance by rejection.
ArithmeticInitializationPreserved ==
    \A p \in Inputs :
        /\ \E packet : Returns(p,packet)
        /\ \E order : AuthoredInitializerOrder(p,order)
        /\ \A packet, order : Returns(p,packet) /\ AuthoredInitializerOrder(p,order) =>
             \A side \in InitializationBackends :
                PhysicalResult(packet,side) = CompleteInitialObservation(p,AuthoredInitializerPrefix(p,order,Len(order)))

THEOREM CompilerStepsPreserveCompleteArithmeticInitialization ==
    ASSUME EveryArithmeticInputCompiles, WellFoundedDeclarationDependencies, RequirementAndScheduleOperations,
           InitializerSlotEquations, TerminalBranchesImplementSelection,
           TerminalReturnOperations
    PROVE ArithmeticInitializationPreserved
    BY SourceReadsDetermineSchedulerDependencies, TerminalReturnOperationsSupplyTheCollectors, SlotReturnsExtendOnlySuccessfulPrefixes, ArithmeticBranchCollectionPreservesOccurrenceOrder, ReconstructedPairOrderSuppliesInitialization, AuthoredAndReturnedInitializerSchedulesCoincide, PhysicalInitializerPrefixesFollowTheAuthoredSchedule,
       MaterializationAndCollectionDetermineThePhysicalReturn, SMT
       DEF EveryArithmeticInputCompiles, ArithmeticInitializationPreserved,
           AuthoredInitializerOrder, SourceDependencyOrder, InitializationOrder

\* Instantiate for each action runtime entry. Public send and checker use
\* the Swift result when they actually share that initializer. Read runtime
\* state and event observations from that entry, not from an example trace.
THEOREM ReturnedInitialStatesAndFailuresSupplyTheMachineEntry ==
    ASSUME ArithmeticInitializationPreserved, NEW p \in Inputs, NEW packet,
           Returns(p,packet), NEW order, AuthoredInitializerOrder(p,order),
           NEW side \in InitializationBackends, NEW rawInitial, NEW View(_),
           NEW entryFailures,
           {View(s) : s \in rawInitial} = PhysicalResult(packet,side).states,
           entryFailures = PhysicalResult(packet,side).failures
    PROVE LET expected == CompleteInitialObservation(p,AuthoredInitializerPrefix(p,order,Len(order)))
          IN /\ {View(s) : s \in rawInitial} = expected.states
             /\ entryFailures = expected.failures
    BY SMT DEF ArithmeticInitializationPreserved

=============================================================================
