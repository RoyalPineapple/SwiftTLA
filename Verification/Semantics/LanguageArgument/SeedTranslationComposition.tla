---- MODULE SeedTranslationComposition ----
EXTENDS TLAPS, IndexedHistoryRules, Sequences

\* Interface parameters. The production instantiation is an open obligation.
\* Inputs contain authored syntax, context and configuration. SourceObs never
\* receives an IR, emitted program, execution receipt or success witness.
CONSTANTS SeedInputs, SourceObs(_), Lowered(_, _), IRObs(_, _),
          EmittedTLA(_, _, _), TLAObs(_, _), EmittedSwift(_, _, _), SwiftObs(_, _)

SeedLoweringCoversInputs ==
    \A input \in SeedInputs : \E ir : Lowered(input, ir)

SeedIRPreservesAuthoredMeaning ==
    \A input \in SeedInputs : \A ir :
        Lowered(input, ir) => IRObs(input, ir) = SourceObs(input)

BackendCoversLoweredSeed(Emit(_, _, _)) ==
    \A input \in SeedInputs : \A ir : Lowered(input, ir) =>
        \E output : Emit(input, ir, output)

BackendPreservesSeedIR(Emit(_, _, _), Observe(_, _)) ==
    \A input \in SeedInputs : \A ir, output :
        Lowered(input, ir) /\ Emit(input, ir, output) =>
            Observe(input, output) = IRObs(input, ir)

\* Coverage and agreement are separate. Refusing every program cannot pass.
SeedTranslationPreserves(Emit(_, _, _), Observe(_, _)) ==
    /\ \A input \in SeedInputs : \E ir, output :
           Lowered(input, ir) /\ Emit(input, ir, output)
    /\ \A input \in SeedInputs : \A ir, output :
           Lowered(input, ir) /\ Emit(input, ir, output) =>
               Observe(input, output) = SourceObs(input)

EntryDeclaration(k) == <<"entry",k>>
WriteDeclaration(i) == <<"write",i>>

EntryBindings(keys) == [k \in keys |-> EntryDeclaration(k)]
InstallWrite(keys,w,prior,i) ==
    [k \in keys |-> IF k=w[i] THEN WriteDeclaration(i) ELSE prior[k]]
PrefixBindingTable(keys,w) ==
    LET table[i \in 0..Len(w)] ==
        IF i=0 THEN EntryBindings(keys) ELSE InstallWrite(keys,w,table[i-1],i)
    IN table
PrefixBindings(keys,w,n) == PrefixBindingTable(keys,w)[n]

THEOREM PrefixBindingTableFollowsItsWriteRecurrence ==
    ASSUME NEW keys, NEW w, Len(w) \in Nat
    PROVE /\ PrefixBindingTable(keys,w)[0]=EntryBindings(keys)
          /\ \A i \in 1..Len(w) :
               PrefixBindingTable(keys,w)[i]=InstallWrite(keys,w,PrefixBindingTable(keys,w)[i-1],i)
PROOF
<1>. DEFINE table == PrefixBindingTable(keys,w)
            base == EntryBindings(keys)
            step(v,i) == InstallWrite(keys,w,v,i)
<1>hyp. FiniteNatInductiveDefHypothesis(table,base,step,0,Len(w))
    BY DEF FiniteNatInductiveDefHypothesis,table,PrefixBindingTable,base,step
<1>holds. FiniteNatInductiveDefConclusion(table,base,step,0,Len(w))
    BY ONLY <1>hyp,(Len(w) \in Nat),(0 \in Nat),FiniteNatInductiveDef
<1>. QED BY ONLY <1>holds,(Len(w) \in Nat),SMT DEF FiniteNatInductiveDefConclusion,table,step,base

Suppliers(w,n,k) == {j \in 1..n : w[j] = k}
AuthoredDeclaration(w,n,k) ==
    LET js == Suppliers(w,n,k)
    IN IF js = {} THEN EntryDeclaration(k)
       ELSE WriteDeclaration(CHOOSE j \in js : \A h \in js : h <= j)

THEOREM PrefixBindingsSelectLastWrite ==
    ASSUME NEW keys, NEW w \in Seq(keys), NEW n \in 0..Len(w)
    PROVE \A k \in keys : PrefixBindings(keys,w,n)[k] = AuthoredDeclaration(w,n,k)
PROOF
<1>. DEFINE prior == PrefixBindingTable(keys,w)
            start == EntryBindings(keys)
            step(v,i) == InstallWrite(keys,w,v,i)
            P(i) == \A k \in keys : prior[i][k]=AuthoredDeclaration(w,i,k)
<1>length. Len(w) \in Nat BY (w \in Seq(keys)), SMT DEF Seq,Len
<1>hyp. FiniteNatInductiveDefHypothesis(prior,start,step,0,Len(w))
    BY DEF FiniteNatInductiveDefHypothesis,prior,PrefixBindingTable,start,step
<1>table. FiniteNatInductiveDefConclusion(prior,start,step,0,Len(w))
    BY ONLY <1>hyp,<1>length,(0 \in Nat),FiniteNatInductiveDef
<1>base. P(0)
    BY <1>table,<1>length, SMT DEF FiniteNatInductiveDefConclusion,P,start,EntryBindings,
       AuthoredDeclaration,Suppliers
<1>next. ASSUME NEW i \in 1..n, \A j \in 0..(i-1) : P(j)
          PROVE P(i)
    <2>old. P(i-1) BY (i \in 1..n),(n \in 0..Len(w)),(\A j \in 0..(i-1) : P(j)), SMT
    <2>update. prior[i]=step(prior[i-1],i)
        BY <1>table,(i \in 1..n),(n \in 0..Len(w)), SMT DEF FiniteNatInductiveDefConclusion
    <2>stored. ASSUME NEW k \in keys, k=w[i]
               PROVE prior[i][k]=AuthoredDeclaration(w,i,k)
        <3>maximum. /\ i \in Suppliers(w,i,k) /\ \A j \in Suppliers(w,i,k) : j<=i
            BY (k=w[i]),(i \in 1..n),(n \in 0..Len(w)), SMT DEF Suppliers
        <3>. DEFINE js == Suppliers(w,i,k)
                    greatest(j) == \A h \in js : h<=j
                    selected == CHOOSE j \in js : greatest(j)
        <3>exists. \E j \in js : greatest(j) BY ONLY <3>maximum DEF js,greatest
        <3>selected. selected \in js /\ greatest(selected)
            BY ONLY <3>exists DEF selected
        <3>choice. selected=i BY ONLY <3>maximum,<3>selected,(i \in 1..n), SMT DEF js,greatest,Suppliers
        <3>nonempty. js # {}
            BY ONLY <3>maximum, SMT DEF js
        <3>authored. AuthoredDeclaration(w,i,k)=
                       IF js = {} THEN EntryDeclaration(k) ELSE WriteDeclaration(selected)
            BY DEF AuthoredDeclaration,js,selected,greatest
        <3>tag. AuthoredDeclaration(w,i,k)=WriteDeclaration(i)
            BY ONLY <3>nonempty,<3>authored,<3>choice,Zenon,SMT
        <3>value. prior[i][k]=WriteDeclaration(i)
            BY ONLY <2>update,(k \in keys),(k=w[i]), SMT DEF step,InstallWrite
        <3>. QED BY ONLY <3>tag,<3>value
    <2>other. ASSUME NEW k \in keys, k#w[i]
              PROVE prior[i][k]=AuthoredDeclaration(w,i,k)
        <3>same. Suppliers(w,i,k)=Suppliers(w,i-1,k)
            BY (k#w[i]),(i \in 1..n),(n \in 0..Len(w)), SMT DEF Suppliers
        <3>tag. AuthoredDeclaration(w,i,k)=AuthoredDeclaration(w,i-1,k)
            BY ONLY <3>same DEF AuthoredDeclaration
        <3>value. prior[i][k]=prior[i-1][k]
            BY ONLY <2>update,(k \in keys),(k#w[i]), SMT DEF step,InstallWrite
        <3>. QED BY ONLY <3>tag,<3>value,<2>old,(k \in keys) DEF P
    <2>. QED BY <2>stored,<2>other DEF P
<1>. DEFINE Prefix(m) == \A j \in 0..n : j<=m => P(j)
<1>prefixZero. Prefix(0) BY ONLY <1>base,SMT DEF Prefix
<1>prefixStep. ASSUME NEW m \in Nat, Prefix(m) PROVE Prefix(m+1)
    <2>one. ASSUME NEW j \in 0..n, j<=m+1 PROVE P(j)
        <3>old. CASE j<=m BY ONLY <3>old,Prefix(m),(j \in 0..n),SMT DEF Prefix
        <3>new. CASE j>m
            <4>index. j=m+1 /\ j \in 1..n
                BY ONLY <3>new,(m \in Nat),(j \in 0..n),(j<=m+1),SMT
            <4>previous. \A k \in 0..(j-1) : P(k)
                BY ONLY <4>index,Prefix(m),(j \in 0..n),SMT DEF Prefix
            <4>. QED BY ONLY <4>index,<4>previous,<1>next,SMT
        <3>. QED BY ONLY <3>old,<3>new
    <2>. QED BY ONLY <2>one DEF Prefix
<1>all. \A m \in Nat : Prefix(m) BY ONLY <1>prefixZero,<1>prefixStep,NatInduction
<1>. QED BY <1>all,(n \in 0..Len(w)), SMT DEF Prefix,P,prior,PrefixBindings

THEOREM BothSeedOperandsSelectTheAuthoredDeclaration ==
    ASSUME NEW keys, NEW w \in Seq(keys), NEW i \in 1..Len(w), NEW k \in keys,
           NEW swiftDecl, NEW tlaDecl,
           swiftDecl = PrefixBindings(keys,w,i-1)[k], tlaDecl = PrefixBindings(keys,w,i-1)[k]
    PROVE /\ swiftDecl = AuthoredDeclaration(w,i-1,k)
          /\ tlaDecl = AuthoredDeclaration(w,i-1,k)
    BY PrefixBindingsSelectLastWrite, SMT

THEOREM SeedBackendContractsCompose ==
    ASSUME NEW Emit(_, _, _), NEW Observe(_, _),
           SeedLoweringCoversInputs, SeedIRPreservesAuthoredMeaning,
           BackendCoversLoweredSeed(Emit), BackendPreservesSeedIR(Emit, Observe)
    PROVE SeedTranslationPreserves(Emit, Observe)
PROOF
<1>1. \A input \in SeedInputs : \E ir, output :
          Lowered(input, ir) /\ Emit(input, ir, output)
    <2>. TAKE input \in SeedInputs
    <2>1. PICK ir : Lowered(input, ir)
        BY SeedLoweringCoversInputs DEF SeedLoweringCoversInputs
    <2>2. PICK output : Emit(input, ir, output)
        BY <2>1, BackendCoversLoweredSeed(Emit) DEF BackendCoversLoweredSeed
    <2>. QED BY <2>1, <2>2
<1>2. \A input \in SeedInputs : \A ir, output :
          Lowered(input, ir) /\ Emit(input, ir, output) =>
              Observe(input, output) = SourceObs(input)
    BY SeedIRPreservesAuthoredMeaning, BackendPreservesSeedIR(Emit, Observe), SMT
       DEF SeedIRPreservesAuthoredMeaning, BackendPreservesSeedIR
<1>. QED BY <1>1, <1>2 DEF SeedTranslationPreserves

CONSTANTS AuthoredReads(_), SeedFieldKeys(_), OperandReturn(_,_,_)

RouteOperands(side,input,output) == OperandReturn(side,input,output)
ReadScope(input,r) ==
    /\ r.writes \in Seq(SeedFieldKeys(input)) /\ r.key \in SeedFieldKeys(input)
    /\ r.position \in 1..Len(r.writes)

SeedReadOrigins(side,Emit(_,_,_)) ==
    \A input \in SeedInputs : \A ir,output : Lowered(input,ir) /\ Emit(input,ir,output) =>
      LET operands == RouteOperands(side,input,output)
      IN /\ DOMAIN operands = AuthoredReads(input)
         /\ \A r \in DOMAIN operands :
               ReadScope(input,r) /\ operands[r] = AuthoredDeclaration(r.writes,r.position-1,r.key)

RoutedReadsUseIncomingMap(side,Emit(_,_,_)) ==
    \A input \in SeedInputs : \A ir,output : Lowered(input,ir) /\ Emit(input,ir,output) =>
      LET operands == RouteOperands(side,input,output)
      IN /\ DOMAIN operands = AuthoredReads(input)
         /\ \A r \in DOMAIN operands :
               ReadScope(input,r) /\
               operands[r] = PrefixBindings(SeedFieldKeys(input),r.writes,r.position-1)[r.key]

\* r.sites comes from authored occurrence order. decodedSites comes from
\* declaration occurrences in the actual output, with the enclosing owner
\* and selector path retained. A local slot number alone identifies neither.
LocatedReadScope(input,r) ==
    /\ ReadScope(input,r)
    /\ DOMAIN r.sites=DOMAIN r.writes
    /\ \A j \in DOMAIN r.sites : DOMAIN r.sites[j]={"owner","path"}
    /\ \A i,j \in DOMAIN r.sites : r.sites[i]=r.sites[j] => i=j

LocatedDeclaration(r,slot) ==
    IF slot[1]="entry" THEN slot ELSE <<"write",r.sites[slot[2]]>>

DecodedLocatedDeclaration(decodedSites,slot) ==
    IF slot[1]="entry" THEN slot ELSE <<"write",decodedSites[slot[2]]>>

CONSTANT LocatedOperandReturn(_,_,_)

RouteLocatedOperands(side,input,output) == LocatedOperandReturn(side,input,output)

SeedLocatedReadOrigins(side,Emit(_,_,_)) ==
    \A input \in SeedInputs : \A ir,output : Lowered(input,ir) /\ Emit(input,ir,output) =>
      LET operands == RouteLocatedOperands(side,input,output)
      IN /\ DOMAIN operands=AuthoredReads(input)
         /\ \A r \in DOMAIN operands :
              /\ LocatedReadScope(input,r)
              /\ operands[r]=LocatedDeclaration(r,AuthoredDeclaration(r.writes,r.position-1,r.key))

THEOREM BoundedNonemptyIndicesHaveALast ==
    ASSUME NEW n \in Nat, NEW indices, indices \subseteq 1..n, indices # {}
    PROVE \E j \in indices : \A h \in indices : h<=j
PROOF
<1>. DEFINE PresentDistance(d) == n-d \in indices
<1>member. PICK j \in indices : TRUE
    BY ONLY (indices # {}),SMT
<1>distance. /\ n-j \in Nat /\ PresentDistance(n-j)
    BY ONLY (j \in indices),(indices \subseteq 1..n),(n \in Nat),SMT DEF PresentDistance
<1>some. PICK candidate \in Nat : PresentDistance(candidate)
    BY ONLY <1>distance,SMT
<1>. HIDE DEF PresentDistance
<1>least. PICK d \in Nat : /\ PresentDistance(d)
                           /\ \A k \in 0..(d-1) : ~PresentDistance(k)
    BY ONLY <1>some,SmallestNatural
<1>selected. n-d \in indices
    BY ONLY <1>least DEF PresentDistance
<1>last. \A h \in indices : h<=n-d
    <2>. TAKE h \in indices
    <2>. SUFFICES ASSUME h>n-d PROVE FALSE BY SMT
    <2>bounds. h \in 1..n
        BY ONLY (h \in indices),(indices \subseteq 1..n),SMT
    <2>interval. n-h \in 0..(d-1)
        BY ONLY <2>bounds,(h>n-d),(n \in Nat),(d \in Nat),SMT
    <2>difference. n-(n-h)=h
        BY ONLY <2>bounds,(n \in Nat),SMT
    <2>closer. PresentDistance(n-h)
        BY ONLY <2>difference,(h \in indices),Zenon DEF PresentDistance
    <2>. QED BY ONLY <2>interval,<2>closer,<1>least,SMT
<1>. QED BY ONLY <1>selected,<1>last,SMT

THEOREM DecodedOperandNamesItsAuthoredLocation ==
    ASSUME NEW input, NEW r, LocatedReadScope(input,r),
           NEW slot, NEW decodedSites,
           slot=PrefixBindings(SeedFieldKeys(input),r.writes,r.position-1)[r.key],
           \A j \in 1..(r.position-1) : decodedSites[j]=r.sites[j]
    PROVE LET n == r.position-1
              actual == DecodedLocatedDeclaration(decodedSites,slot)
          IN /\ actual=LocatedDeclaration(r,AuthoredDeclaration(r.writes,n,r.key))
             /\ (Suppliers(r.writes,n,r.key)={} => actual=EntryDeclaration(r.key))
             /\ \A j \in Suppliers(r.writes,n,r.key) :
                   (\A h \in Suppliers(r.writes,n,r.key) : h<=j) =>
                     \A otherSite :
                        (otherSite.owner # r.sites[j].owner \/ otherSite.path # r.sites[j].path) =>
                          actual # <<"write",otherSite>>
PROOF
<1>. DEFINE keys == SeedFieldKeys(input)
            n == r.position-1
            suppliers == Suppliers(r.writes,n,r.key)
            actual == DecodedLocatedDeclaration(decodedSites,slot)
<1>read. /\ r.writes \in Seq(keys) /\ r.key \in keys /\ n \in 0..Len(r.writes)
    BY LocatedReadScope(input,r),SMT DEF LocatedReadScope,ReadScope,keys,n
<1>slot. slot=AuthoredDeclaration(r.writes,n,r.key)
    BY <1>read,(slot=PrefixBindings(SeedFieldKeys(input),r.writes,r.position-1)[r.key]),
       PrefixBindingsSelectLastWrite,SMT DEF keys,n
<1>entry. CASE suppliers={}
    BY <1>entry,<1>slot,SMT DEF suppliers,actual,LocatedDeclaration,
       DecodedLocatedDeclaration,AuthoredDeclaration,EntryDeclaration
<1>write. CASE suppliers # {}
    <2>. DEFINE maximum(j) == \A h \in suppliers : h<=j
                writer == CHOOSE j \in suppliers : maximum(j)
    <2>numeric. n \in Nat
        BY <1>read,SMT
    <2>isFinite. suppliers \subseteq 1..n
        BY SMT DEF suppliers,Suppliers
    <2>ranges. \E j \in suppliers : maximum(j)
        BY <1>write,<2>numeric,<2>isFinite,BoundedNonemptyIndicesHaveALast,SMT DEF maximum
    <2>writerMax. writer \in suppliers /\ maximum(writer)
        BY ONLY <2>ranges DEF writer
    <2>chosen. \A j \in suppliers : maximum(j) => writer=j
        <3>. TAKE j \in suppliers
        <3>. SUFFICES ASSUME maximum(j) PROVE writer=j OBVIOUS
        <3>. QED BY <2>writerMax,<2>isFinite,(j \in suppliers),maximum(j),SMT DEF maximum
    <2>prior. writer \in 1..n
        BY ONLY <2>writerMax,<2>isFinite,Zenon,SMT
    <2>selection. slot=WriteDeclaration(writer)
        BY <1>write,<1>slot DEF suppliers,writer,maximum,AuthoredDeclaration
    <2>site. decodedSites[writer]=r.sites[writer]
        BY ONLY <2>prior,(\A j \in 1..(r.position-1) : decodedSites[j]=r.sites[j]),Zenon DEF n
    <2>fields. /\ slot[1]="write" /\ slot[2]=writer
        BY ONLY <2>selection,IsaM("auto"),SMT DEF WriteDeclaration
    <2>physical. actual= <<"write",r.sites[writer]>>
        BY ONLY <2>fields,<2>site,Zenon,SMT DEF actual,DecodedLocatedDeclaration
    <2>located. LocatedDeclaration(r,AuthoredDeclaration(r.writes,n,r.key))=actual
        BY ONLY <2>fields,<2>physical,<1>slot,Zenon,SMT DEF LocatedDeclaration
    <2>elsewhere. \A j \in suppliers : maximum(j) =>
                     \A otherSite :
                        (otherSite.owner # r.sites[j].owner \/ otherSite.path # r.sites[j].path) =>
                          actual # <<"write",otherSite>>
        <3>. TAKE j \in suppliers
        <3>. SUFFICES ASSUME maximum(j) PROVE \A otherSite :
                 (otherSite.owner # r.sites[j].owner \/ otherSite.path # r.sites[j].path) =>
                   actual # <<"write",otherSite>> OBVIOUS
        <3>writer. writer=j BY ONLY <2>chosen,(j \in suppliers),maximum(j),SMT
        <3>. TAKE otherSite
        <3>. SUFFICES ASSUME otherSite.owner # r.sites[j].owner \/ otherSite.path # r.sites[j].path
                      PROVE actual # <<"write",otherSite>> OBVIOUS
        <3>siteDifference. otherSite # r.sites[j]
            BY ONLY (otherSite.owner # r.sites[j].owner \/ otherSite.path # r.sites[j].path),Zenon
        <3>atJ. actual= <<"write",r.sites[j]>>
            BY ONLY <3>writer,<2>physical,Zenon
        <3>. QED BY ONLY <3>atJ,<3>siteDifference,IsaM("auto"),SMT
    <2>. QED BY ONLY <1>write,<2>located,<2>elsewhere,Zenon,SMT
<1>. QED BY <1>entry,<1>write,SMT DEF n,suppliers,actual

SeedTLATranslationPreservesMeaning ==
    SeedTranslationPreserves(EmittedTLA,TLAObs) /\ SeedReadOrigins("tla",EmittedTLA)
SeedSwiftTranslationPreservesMeaning ==
    SeedTranslationPreserves(EmittedSwift,SwiftObs) /\ SeedReadOrigins("swift",EmittedSwift)

THEOREM BothSeedParentsUseAuthoredDeclarationIdentity ==
    ASSUME SeedLoweringCoversInputs, SeedIRPreservesAuthoredMeaning,
           BackendCoversLoweredSeed(EmittedSwift), BackendCoversLoweredSeed(EmittedTLA),
           BackendPreservesSeedIR(EmittedSwift,SwiftObs), BackendPreservesSeedIR(EmittedTLA,TLAObs),
           RoutedReadsUseIncomingMap("swift",EmittedSwift), RoutedReadsUseIncomingMap("tla",EmittedTLA)
    PROVE SeedTLATranslationPreservesMeaning /\ SeedSwiftTranslationPreservesMeaning
    PROOF
    <1>1. SeedReadOrigins("tla",EmittedTLA) /\ SeedReadOrigins("swift",EmittedSwift)
        BY PrefixBindingsSelectLastWrite, SMT DEF SeedReadOrigins,RoutedReadsUseIncomingMap,ReadScope
    <1>. QED BY <1>1,SeedBackendContractsCompose
        DEF SeedTLATranslationPreservesMeaning,SeedSwiftTranslationPreservesMeaning

THEOREM TwoSeedTranslationsAgreeOnTheSameInput ==
    ASSUME SeedTLATranslationPreservesMeaning, SeedSwiftTranslationPreservesMeaning,
           NEW input \in SeedInputs, NEW tlaIR, NEW swiftIR, NEW tla, NEW swift,
           Lowered(input, tlaIR), EmittedTLA(input, tlaIR, tla),
           Lowered(input, swiftIR), EmittedSwift(input, swiftIR, swift)
    PROVE TLAObs(input, tla) = SwiftObs(input, swift)
    BY SeedTLATranslationPreservesMeaning, SeedSwiftTranslationPreservesMeaning, SMT
       DEF SeedTLATranslationPreservesMeaning, SeedSwiftTranslationPreservesMeaning,
           SeedTranslationPreserves
====
