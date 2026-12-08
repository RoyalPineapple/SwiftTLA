---- MODULE SeedSharedCompiler ----
EXTENDS SeedTranslationComposition, SequenceTheorems, Integers, NaturalsInduction

\* Production bindings are obligations. SeedInputs, the source syntax and
\* SourceObs are fixed independently of the compiler and its result.
CONSTANTS CompilerStart(_), CompilerNext(_,_), CompilerDone(_), CompilerRank(_),
          CompilerIR(_), ActualCompilerStart(_,_,_), ActualCompilerStep(_,_,_,_)

CompilerAfter(p,s,n) ==
    LET states[i \in 0..n] == IF i = 0 THEN s ELSE CompilerNext(p,states[i-1])
    IN states[n]

CompilerStateReached(p,s) ==
    \E n \in Nat :
        /\ s = CompilerAfter(p,CompilerStart(p),n)
        /\ \A j \in 0..(n-1) : ~CompilerDone(CompilerAfter(p,CompilerStart(p),j))

\* Cover actual driver branches from the real entry. A rejected or stuck
\* state must not be classified as a successful terminal configuration.
SeedCompilerExecution ==
    \A p \in SeedInputs :
        /\ \A s : CompilerStateReached(p,s) => CompilerRank(s) \in Nat
        /\ \A s : CompilerStateReached(p,s) /\ ~CompilerDone(s) =>
               /\ ActualCompilerStep(p,s,CompilerNext(p,s),"continue")
               /\ CompilerRank(CompilerNext(p,s)) < CompilerRank(s)
        /\ ActualCompilerStart(p,CompilerStart(p),"lower")
        /\ \A s : CompilerStateReached(p,s) /\ CompilerDone(s) =>
               /\ ActualCompilerStep(p,s,CompilerIR(s),"return")
               /\ Lowered(p,CompilerIR(s))

THEOREM SeedCompilerReachesAnActualReturn ==
    ASSUME SeedCompilerExecution
    PROVE SeedLoweringCoversInputs
PROOF
<1>. TAKE p \in SeedInputs
<1>. DEFINE start == CompilerStart(p)
            P(k) == \A s : CompilerStateReached(p,s) /\ CompilerRank(s)=k =>
                        \E t : CompilerStateReached(p,t) /\ CompilerDone(t)
<1>step. \A k \in Nat : (\A j \in 0..(k-1) : P(j)) => P(k)
    <2>. SUFFICES ASSUME NEW k \in Nat, \A j \in 0..(k-1) : P(j),
                         NEW s, CompilerStateReached(p,s), CompilerRank(s)=k
                  PROVE \E t : CompilerStateReached(p,t) /\ CompilerDone(t)
        BY DEF P
    <2>done. CASE CompilerDone(s)
        BY <2>done, CompilerStateReached(p,s)
    <2>more. CASE ~CompilerDone(s)
        <3>index. PICK n \in Nat :
            /\ s=CompilerAfter(p,start,n)
            /\ \A j \in 0..(n-1) : ~CompilerDone(CompilerAfter(p,start,j))
            BY CompilerStateReached(p,s) DEF CompilerStateReached,start
        <3>next. CompilerStateReached(p,CompilerNext(p,s))
            BY <3>index,<2>more,SMT DEF CompilerStateReached,CompilerAfter,start
        <3>rank. CompilerRank(CompilerNext(p,s)) \in 0..(k-1)
            BY <2>more,<3>next,SeedCompilerExecution,SMT
               DEF SeedCompilerExecution
        <3>. QED BY <3>rank,<3>next,(\A j \in 0..(k-1) : P(j)),SMT DEF P
    <2>. QED BY <2>done,<2>more
<1>base. CompilerStateReached(p,start)
    BY SMT DEF CompilerStateReached,CompilerAfter,start
<1>all. \A k \in Nat : P(k)
    BY <1>step, GeneralNatInduction
<1>halt. PICK t : CompilerStateReached(p,t) /\ CompilerDone(t)
    BY <1>base,<1>all,SeedCompilerExecution, SMT DEF P,SeedCompilerExecution
<1>. QED BY <1>halt,SeedCompilerExecution DEF SeedCompilerExecution,SeedLoweringCoversInputs

\* S1. Occurrences in source declaration order include their scope/owner.
\* A declaration row cannot identify itself by its generated spelling.
CONSTANTS Declarations(_), ReturnedDeclarations(_), DeclaredAt(_,_,_),
          InitialNames(_), ScopeRebase(_,_,_,_), BinderAvailable(_,_,_,_),
          DeclarationTrace(_,_,_)

SeedDeclarationReturn ==
    \A p \in SeedInputs : \A ir : Lowered(p,ir) =>
        LET ds == Declarations(p)
            rs == ReturnedDeclarations(ir)
            tr == DeclarationTrace(p,ir,ds)
        IN /\ Len(rs)=Len(ds)
           /\ DOMAIN tr=0..Len(ds)
           /\ tr[0]=InitialNames(p)
           /\ \A i \in 1..Len(ds) :
               /\ DeclaredAt(p,ds[i],rs[i].id)
               /\ rs[i].owner=ds[i].owner
               /\ BinderAvailable(p,tr[i-1],ds[i],rs[i].id)
               /\ tr[i]=ScopeRebase(p,tr[i-1],ds[i],rs[i].id)
               /\ \A j \in 1..(i-1) : rs[j].id # rs[i].id

\* S2/S3/S4. Terms encode occurrence IDs, not structural equality. A source
\* read receives selected declaration identity independently of the RHS emit.
CONSTANTS Blocks(_), BlockEntry(_,_), SourceAssignments(_,_,_),
          SchedulerTrace(_,_,_,_), CompiledRows(_,_,_,_), ResolvedRead(_,_),
          ActualLetAt(_,_,_,_,_), ActualLoweredDefineAt(_,_,_,_,_),
          ActualRetriedRhsAt(_,_,_,_,_), ActualResolvedRhsAt(_,_,_,_,_),
          EntryIDs(_,_,_,_), AssignmentEntryScope(_,_,_), ReadKeys(_,_,_), WellBound(_,_,_),
          Occurrences(_), TermAt(_,_), CompiledAt(_,_),
          ArithmeticMin, ArithmeticMax

LatestWriter(rows,i,key) ==
    LET prior == {j \in 1..(i-1) : rows[j].target=key}
    IN IF prior={} THEN 0 ELSE CHOOSE j \in prior : \A k \in prior : k<=j

SelectedID(entryIDs,rows,j,k) == IF j=0 THEN entryIDs[k] ELSE rows[j].binder

SeedAssignmentReturn ==
    \A p \in SeedInputs : \A ir : Lowered(p,ir) =>
      \A b \in Blocks(p) : \A e \in BlockEntry(p,b) :
        LET src == SourceAssignments(p,b,e)
            rows == CompiledRows(p,ir,b,e)
            h == SchedulerTrace(p,ir,b,e)
            keys == ReadKeys(p,b,e)
            entry == EntryIDs(p,ir,b,e)
            bound == WellBound(p,b,e)
            ds == Declarations(p)
            scope == AssignmentEntryScope(p,b,e)
            visible == DeclarationTrace(p,ir,ds)[scope]
        IN /\ scope \in 0..Len(ds)
           /\ DOMAIN entry=keys /\ keys \subseteq DOMAIN visible
           /\ \A key \in keys : entry[key]=visible[key]
           /\ \A x,y \in keys : entry[x]=entry[y] => x=y
           /\ Len(rows)=Len(src)
           /\ DOMAIN h=0..Len(src)
           /\ h[0].lookup=entry
           /\ h[0].saved = <<>>
           /\ \A i \in 1..Len(src) :
               LET row == rows[i]
                   st == src[i]
                   pre == h[i-1]
               IN /\ st.target \in keys
                  /\ row.target=st.target /\ row.site=st.site
                  /\ row.binder \notin bound \cup {entry[k] : k \in keys} \cup {rows[j].binder : j \in 1..(i-1)}
                  /\ ActualLetAt(p,ir,b,i,row)
                  /\ ActualLoweredDefineAt(p,ir,b,i,row)
                  /\ ActualRetriedRhsAt(p,ir,b,i,row)
                  /\ ActualResolvedRhsAt(p,ir,b,i,row)
                  /\ h[i].lookup=[pre.lookup EXCEPT ![st.target]=row.binder]
                  /\ h[i].saved=Append(pre.saved,row)
                  /\ \A o \in Occurrences(st.rhs) :
                       LET t == TermAt(st.rhs,o)
                       IN t.kind="read" =>
                            /\ t.key \in keys
                            /\ ResolvedRead(row.rhs,o)=pre.lookup[t.key]
           /\ h[Len(src)].saved=rows

THEOREM LatestWriterNamesAuthoredDeclaration ==
    ASSUME NEW rows, NEW w, NEW i, i-1 \in Nat, NEW key,
           \A j \in 1..(i-1) : w[j]=rows[j].target
    PROVE LET j == LatestWriter(rows,i,key)
          IN /\ (j=0 \/ j \in 1..(i-1))
             /\ AuthoredDeclaration(w,i-1,key)=
                  IF j=0 THEN EntryDeclaration(key) ELSE WriteDeclaration(j)
PROOF
<1>. DEFINE js == Suppliers(w,i-1,key)
            previous == {j \in 1..(i-1) : rows[j].target=key}
            writer == CHOOSE j \in js : \A k \in js : k<=j
<1>suppliers. js=previous /\ js \subseteq 1..(i-1)
    BY ONLY (\A j \in 1..(i-1) : w[j]=rows[j].target),SMT DEF js,Suppliers,previous
<1>tag. AuthoredDeclaration(w,i-1,key)=
         IF js={} THEN EntryDeclaration(key) ELSE WriteDeclaration(writer)
    BY DEF AuthoredDeclaration,js,writer
<1>index. LatestWriter(rows,i,key)=IF js={} THEN 0 ELSE writer
    BY ONLY <1>suppliers DEF LatestWriter,previous,writer
<1>entry. CASE js={}
    BY ONLY <1>entry,<1>tag,<1>index,Zenon,SMT
<1>write. CASE js#{}
    <2>exists. \E j \in js : \A k \in js : k<=j
        BY ONLY <1>write,<1>suppliers,(i-1 \in Nat),BoundedNonemptyIndicesHaveALast,SMT
    <2>chosen. writer \in js BY ONLY <2>exists DEF writer
    <2>chosenIndex. PICK j \in js : j=writer
        BY ONLY <2>chosen,Zenon
    <2>bounds. j \in 1..(i-1) /\ j#0
        BY ONLY (j \in js),<1>suppliers,(i-1 \in Nat),SMT
    <2>. QED BY ONLY <1>write,<1>tag,<1>index,<2>bounds,<2>chosenIndex,Zenon,SMT
<1>. QED BY ONLY <1>entry,<1>write

THEOREM LookupUsesLatestStrictlyEarlierWrite ==
    ASSUME NEW rows, NEW h, NEW entryIDs, NEW keys, NEW n \in Nat,
           DOMAIN entryIDs=keys, h[0].lookup=entryIDs,
           \A i \in 1..n :
               /\ rows[i].target \in keys
               /\ h[i].lookup=[h[i-1].lookup EXCEPT ![rows[i].target]=rows[i].binder]
    PROVE \A i \in 1..(n+1) : \A key \in keys :
                 h[i-1].lookup[key] = SelectedID(entryIDs,rows,LatestWriter(rows,i,key),key)
PROOF
<1>. DEFINE targets == [i \in 1..n |-> rows[i].target]
            prior == PrefixBindingTable(keys,targets)
            start == EntryBindings(keys)
            step(v,i) == InstallWrite(keys,targets,v,i)
            decode(id) == IF id[1]="entry" THEN entryIDs[id[2]] ELSE rows[id[2]].binder
            P(k) == /\ DOMAIN h[k].lookup=keys
                    /\ \A key \in keys : h[k].lookup[key]=decode(prior[k][key])
<1>typed. targets \in Seq(keys) /\ Len(targets)=n
    <2>fun. targets \in [1..n -> keys]
        BY SMT DEF targets
    <2>seq. targets \in Seq(keys)
        BY <2>fun, SeqDef, (n \in Nat), SMT
    <2>. QED BY <2>fun, <2>seq, LenProperties, (n \in Nat), SMT
<1>length. Len(targets) \in Nat BY ONLY <1>typed,(n \in Nat),SMT
<1>table. /\ prior[0]=start /\ \A i \in 1..n : prior[i]=step(prior[i-1],i)
    BY ONLY <1>length,<1>typed,PrefixBindingTableFollowsItsWriteRecurrence,SMT DEF prior,start,step
<1>base. P(0)
    BY <1>table,(n \in Nat),(DOMAIN entryIDs=keys),(h[0].lookup=entryIDs),SMT
       DEF P,start,EntryBindings,EntryDeclaration,decode
<1>next. ASSUME NEW i \in 1..n, P(i-1)
          PROVE P(i)
    <2>update. prior[i]=step(prior[i-1],i)
        BY <1>table,(i \in 1..n),SMT
    <2>lookup. h[i].lookup=[h[i-1].lookup EXCEPT ![rows[i].target]=rows[i].binder]
        BY (i \in 1..n),SMT
    <2>domain. DOMAIN h[i].lookup=keys
        BY <2>lookup,P(i-1),SMT DEF P
    <2>keys. \A key \in keys : h[i].lookup[key]=decode(prior[i][key])
        <3>. TAKE key \in keys
        <3>stored. CASE key=rows[i].target
            BY <3>stored,<2>lookup,<2>update,P(i-1),(key \in keys),(i \in 1..n),SMT
               DEF step,InstallWrite,targets,P,decode,WriteDeclaration
        <3>kept. CASE key#rows[i].target
            BY <3>kept,<2>lookup,<2>update,P(i-1),(key \in keys),(i \in 1..n),SMT
               DEF step,InstallWrite,targets,P
        <3>. QED BY <3>stored,<3>kept
    <2>. QED BY <2>domain,<2>keys DEF P
<1>. DEFINE Within(k) == k \in 0..n => P(k)
<1>initial. Within(0) BY ONLY <1>base DEF Within
<1>advance. ASSUME NEW k \in Nat, Within(k) PROVE Within(k+1)
    <2>. SUFFICES ASSUME k+1 \in 0..n PROVE P(k+1) BY DEF Within
    <2>prior. P(k) /\ k+1 \in 1..n
        BY ONLY (k \in Nat),Within(k),(k+1 \in 0..n),SMT DEF Within
    <2>. QED BY ONLY <2>prior,<1>next,SMT
<1>all. \A k \in Nat : Within(k) BY ONLY <1>initial,<1>advance,NatInduction
<1>scope. \A i \in 0..n : P(i)
    BY ONLY <1>all,(n \in Nat),SMT DEF Within
<1>. TAKE i \in 1..(n+1)
<1>. TAKE key \in keys
<1>index. i-1 \in 0..n
    BY (i \in 1..(n+1)),(n \in Nat),SMT
<1>projected. prior[i-1][key]=AuthoredDeclaration(targets,i-1,key)
    BY <1>index,<1>typed,(key \in keys),PrefixBindingsSelectLastWrite,SMT DEF PrefixBindings,prior
<1>targets. \A j \in 1..(i-1) : targets[j]=rows[j].target
    BY ONLY <1>index,SMT DEF targets
<1>tag. AuthoredDeclaration(targets,i-1,key)=
         IF LatestWriter(rows,i,key)=0 THEN EntryDeclaration(key)
         ELSE WriteDeclaration(LatestWriter(rows,i,key))
    BY ONLY <1>index,(n \in Nat),<1>targets,LatestWriterNamesAuthoredDeclaration,SMT
<1>choice. decode(AuthoredDeclaration(targets,i-1,key))=
            SelectedID(entryIDs,rows,LatestWriter(rows,i,key),key)
    BY ONLY <1>tag,SMT DEF decode,SelectedID,EntryDeclaration,WriteDeclaration
<1>. QED BY <1>index,<1>scope,<1>projected,<1>choice,(key \in keys),SMT DEF P

Good(v) == [kind |-> "value", value |-> v]
Overflow(site,x,y) ==
    [kind |-> "error", payload |-> [site |-> site, operation |-> "add", operands |-> <<x,y>>]]
AddOutcome(site,l,r) ==
    IF l.kind="error" THEN l
    ELSE IF r.kind="error" THEN r
    ELSE LET total == l.value+r.value
         IN IF total \in ArithmeticMin..ArithmeticMax THEN Good(total)
            ELSE Overflow(site,l.value,r.value)

\* ReadConversion records an independently interpreted source/destination
\* pair. Comparison uses its value on the selected child, never a declaration
\* chosen by the output. Here only total observations from the seed are used.
CONSTANTS ExprCases, SourcePrimitive(_,_,_), IRPrimitive(_,_,_),
          SourceChildren(_,_,_), IRChildren(_,_,_), SourceExprValue(_,_,_),
          IRExprValue(_,_,_), SourceTerm(_,_,_),
          ReturnedTerm(_,_,_), SeedExpressionQueries(_), ChildResult(_,_,_)

\* Query records identify a source occurrence and its authored context.
\* The actual returned typed expression and IR environment are observed
\* separately at each return. The physical binding must derive the child
\* list from both trees and bind every runtime read.
SeedExpressionStructure ==
    \A p \in SeedInputs : \A ir : Lowered(p,ir) =>
      LET qs == SeedExpressionQueries(p)
      IN \A q \in qs :
          LET a == SourceTerm(p,q,q.occurrence)
              r == ReturnedTerm(ir,q,q.occurrence)
          IN /\ q.rank \in Nat
             /\ a.site=r.site /\ a.kind \in ExprCases
             /\ SourceChildren(p,q,a)=IRChildren(ir,q,r)
             /\ \A j \in DOMAIN SourceChildren(p,q,a) :
                    LET c == SourceChildren(p,q,a)[j] IN c \in qs /\ c.rank<q.rank

\* The remaining operation obligations consume ordered corresponding child
\* results. Read shape/type and identity are bound by the scheduler/compared
\* return; this formula still needs the actual read evaluator and conversion.
SeedExpressionEvaluationBindings ==
    \A p \in SeedInputs : \A ir : Lowered(p,ir) =>
      \A q \in SeedExpressionQueries(p) :
        LET a == SourceTerm(p,q,q.occurrence)
            r == ReturnedTerm(ir,q,q.occurrence)
            cs == SourceChildren(p,q,a)
        IN CASE a.kind="literal" ->
                  /\ SourceExprValue(p,q,a)=Good(a.value)
                  /\ r.kind="literal" /\ r.value=a.value
                  /\ IRExprValue(ir,q,r)=Good(r.value)
                [] a.kind="read" ->
                  SourceExprValue(p,q,a)=Good(q.entry[a.key])
                [] a.kind="add" ->
                   LET sl == ChildResult(p,cs[1],"source")
                       il == ChildResult(ir,cs[1],"ir")
                   IN /\ r.kind="add"
                      /\ Len(cs)=(IF sl.kind="error" THEN 1 ELSE 2)
                      /\ (sl.kind=il.kind =>
                           /\ SourceExprValue(p,q,a)=(IF sl.kind="error" THEN sl ELSE
                                  AddOutcome(a.site,sl,ChildResult(p,cs[2],"source")))
                           /\ IRExprValue(ir,q,r)=(IF il.kind="error" THEN il ELSE
                                  AddOutcome(r.site,il,ChildResult(ir,cs[2],"ir"))))
                [] OTHER ->
                   /\ SourceExprValue(p,q,a)=SourcePrimitive(p,q,
                          [i \in DOMAIN cs |-> ChildResult(p,cs[i],"source")])
                   /\ IRExprValue(ir,q,r)=IRPrimitive(ir,q,
                          [i \in DOMAIN cs |-> ChildResult(ir,cs[i],"ir")])

SourcePrimitiveInputs(p,q) ==
    LET cs == SourceChildren(p,q,SourceTerm(p,q,q.occurrence))
    IN [i \in DOMAIN cs |-> ChildResult(p,cs[i],"source")]

IRPrimitiveInputs(p,ir,q) ==
    LET cs == SourceChildren(p,q,SourceTerm(p,q,q.occurrence))
    IN [i \in DOMAIN cs |-> ChildResult(ir,cs[i],"ir")]

SeedReachedExpressionPrimitiveLaws ==
    \A p \in SeedInputs : \A ir : Lowered(p,ir) =>
      \A q \in SeedExpressionQueries(p) :
        LET vals == SourcePrimitiveInputs(p,q)
        IN (SourceTerm(p,q,q.occurrence).kind \notin {"literal","read","add"} /\
             vals=IRPrimitiveInputs(p,ir,q)) =>
                  SourcePrimitive(p,q,vals)=IRPrimitive(ir,q,vals)

SeedExpressionOperations ==
    SeedExpressionEvaluationBindings /\ SeedReachedExpressionPrimitiveLaws

SeedChildResultBinding ==
    \A p \in SeedInputs : \A ir : Lowered(p,ir) => \A q \in SeedExpressionQueries(p) :
        /\ ChildResult(p,q,"source")=SourceExprValue(p,q,SourceTerm(p,q,q.occurrence))
        /\ ChildResult(ir,q,"ir")=IRExprValue(ir,q,ReturnedTerm(ir,q,q.occurrence))

\* S5. The live prefix is ordered by evaluations, even if multiple entries
\* write the same target or identical values. A failure is absorbing.
AssignmentAdvance(before,row,val) ==
    IF before.kind="error" THEN before
    ELSE IF val.kind="error" THEN
        [kind |-> "error", assignment |-> row.site, payload |-> val.payload,
         prior |-> before.writes]
    ELSE [kind |-> "live", values |-> [before.values EXCEPT ![row.target]=val.value],
          writes |-> Append(before.writes,[site |-> row.site, target |-> row.target, value |-> val.value])]

AssignmentObservation(out) ==
    IF out.kind="error" THEN [successors |-> {}, failures |-> <<out>>]
    ELSE [successors |-> {out.values}, failures |-> <<>>]

CONSTANTS SourceBlockHistory(_,_,_), IRBlockHistory(_,_,_,_), BlockQuery(_,_,_,_,_),
          SourceBlockObs(_,_,_), IRBlockObs(_,_,_,_), AuthoredEntryValues(_,_,_)

\* In both history equations the evaluator is applied only to a live
\* incoming branch. Scope binding is at index i-1: h[i] is too late.
SeedBlockExecution ==
    \A p \in SeedInputs : \A ir : Lowered(p,ir) =>
      \A b \in Blocks(p) : \A e \in BlockEntry(p,b) :
        LET src == SourceAssignments(p,b,e)
            rows == CompiledRows(p,ir,b,e)
            sh == SourceBlockHistory(p,b,e)
            ih == IRBlockHistory(p,ir,b,e)
            initial == [kind |-> "live", values |-> AuthoredEntryValues(p,b,e), writes |-> <<>>]
        IN /\ DOMAIN initial.values=ReadKeys(p,b,e)
           /\ sh[0]=initial /\ ih[0]=initial
           /\ \A i \in 1..Len(src) :
               /\ (sh[i-1].kind="error" => sh[i]=sh[i-1])
               /\ (ih[i-1].kind="error" => ih[i]=ih[i-1])
               /\ (sh[i-1].kind="live" =>
                      LET q == BlockQuery(p,b,e,i,sh[i-1])
                      IN /\ q \in SeedExpressionQueries(p)
                         /\ q.scopeKind="block" /\ q.block=b /\ q.blockEntry=e /\ q.assignment=i
                         /\ q.occurrence=src[i].rhsRoot
                         /\ SourceTerm(p,q,q.occurrence)=TermAt(src[i].rhs,q.occurrence)
                         /\ sh[i]=AssignmentAdvance(sh[i-1],src[i],ChildResult(p,q,"source")))
               /\ (ih[i-1].kind="live" =>
                      LET q == BlockQuery(p,b,e,i,ih[i-1])
                      IN /\ q.occurrence=src[i].rhsRoot
                         /\ ReturnedTerm(ir,q,q.occurrence)=CompiledAt(rows[i].rhs,q.occurrence)
                         /\ ih[i]=AssignmentAdvance(ih[i-1],rows[i],ChildResult(ir,q,"ir")))
           /\ SourceBlockObs(p,b,e)=AssignmentObservation(sh[Len(src)])
           /\ IRBlockObs(ir,b,e,p)=AssignmentObservation(ih[Len(src)])

\* Derived shared read route for reached branches. Query entry is authored
\* independently. The physical valuation is read at the actual IR prefix.
CONSTANTS SeedBlockReadQueries(_,_), IRQueryBindings(_,_), ObserveIRBinding(_,_), ResolvedReadTypes(_),
          ConvertReadValue(_,_,_), FormalReadValue(_,_), ReadStorageType(_,_,_)

SeedReadSourceKey(p,q) == SourceTerm(p,q,q.occurrence).key
SeedReadWriter(p,q) ==
    LatestWriter(SourceAssignments(p,q.block,q.blockEntry),q.assignment,SeedReadSourceKey(p,q))
SeedReadDeclaration(p,ir,q) ==
    SelectedID(EntryIDs(p,ir,q.block,q.blockEntry),CompiledRows(p,ir,q.block,q.blockEntry),
               SeedReadWriter(p,q),SeedReadSourceKey(p,q))
SeedResolvedReadTerm(ir,q) == ReturnedTerm(ir,q,q.occurrence)
SeedResolvedReadID(ir,q) == ResolvedRead(SeedResolvedReadTerm(ir,q),q.occurrence)
SeedReadTypePair(ir,q) == ResolvedReadTypes(SeedResolvedReadTerm(ir,q))
SeedReadValue(p,q) == q.entry[SeedReadSourceKey(p,q)]

SeedReadPostcondition(p,ir,q) ==
    LET term == SeedResolvedReadTerm(ir,q)
        id == SeedResolvedReadID(ir,q)
        ty == SeedReadTypePair(ir,q)
        repr == ObserveIRBinding(IRQueryBindings(ir,q),id)
    IN /\ id=SeedReadDeclaration(p,ir,q)
       /\ FormalReadValue(ty.source,repr)=SeedReadValue(p,q)
       /\ ConvertReadValue(ty.source,ty.target,repr)=Good(SeedReadValue(p,q))
       /\ ChildResult(ir,q,"ir")=Good(SeedReadValue(p,q))

SeedReachedReadBinding ==
    \A p \in SeedInputs : \A ir : Lowered(p,ir) =>
      \A q \in SeedBlockReadQueries(p,ir) :
        LET b == q.block
            e == q.blockEntry
            i == q.assignment
            k == SeedReadSourceKey(p,q)
            src == SourceAssignments(p,b,e)
            rows == CompiledRows(p,ir,b,e)
            sh == SourceBlockHistory(p,b,e)
            ih == IRBlockHistory(p,ir,b,e)
            entry == EntryIDs(p,ir,b,e)
            term == SeedResolvedReadTerm(ir,q)
            ty == SeedReadTypePair(ir,q)
        IN /\ q.scopeKind="block"
           /\ b \in Blocks(p) /\ e \in BlockEntry(p,b)
           /\ i \in 1..Len(src) /\ k \in ReadKeys(p,b,e)
           /\ q \in SeedExpressionQueries(p)
           /\ q.occurrence \in Occurrences(src[i].rhs)
           /\ SourceTerm(p,q,q.occurrence)=TermAt(src[i].rhs,q.occurrence)
           /\ SourceTerm(p,q,q.occurrence).kind="read"
           /\ term=CompiledAt(rows[i].rhs,q.occurrence)
           /\ SeedResolvedReadID(ir,q)=ResolvedRead(rows[i].rhs,q.occurrence)
           /\ sh[i-1].kind="live" /\ q.entry=sh[i-1].values
           /\ (ih[i-1].kind="live" =>
                /\ \A field \in DOMAIN entry :
                     FormalReadValue(ReadStorageType(ir,q,entry[field]),ObserveIRBinding(IRQueryBindings(ir,q),entry[field])) =
                        AuthoredEntryValues(p,b,e)[field]
                /\ \A j \in 1..(i-1) :
                     FormalReadValue(ReadStorageType(ir,q,rows[j].binder),ObserveIRBinding(IRQueryBindings(ir,q),rows[j].binder)) =
                        ih[i-1].writes[j].value)
           /\ ty.source=ReadStorageType(ir,q,SeedResolvedReadID(ir,q))
           /\ LET repr == ObserveIRBinding(IRQueryBindings(ir,q),SeedResolvedReadID(ir,q))
              IN /\ ConvertReadValue(ty.source,ty.target,repr)=Good(FormalReadValue(ty.source,repr))
                 /\ ChildResult(ir,q,"ir")=ConvertReadValue(ty.source,ty.target,repr)

\* Every successful history row makes exactly one update and append.
\* This lemma is about source execution and has no compiler-valued inputs.
THEOREM AuthoredPrefixLookupUsesItsLastWrite ==
    ASSUME NEW rows, NEW initial, NEW h, NEW n \in Nat,
           h[0]=[kind |-> "live",values |-> initial,writes |-> <<>>],
           \A i \in 1..n :
                \E val : h[i]=AssignmentAdvance(h[i-1],rows[i],val),
           \A i \in 1..n : rows[i].target \in DOMAIN initial
    PROVE \A i \in 0..n : h[i].kind="live" => \A key \in DOMAIN initial :
      LET j == LatestWriter(rows,i+1,key)
      IN h[i].values[key] = IF j=0 THEN initial[key] ELSE h[i].writes[j].value
PROOF
<1>. DEFINE P(i) == i>n \/ (h[i].kind="live" =>
                  /\ Len(h[i].writes)=i
                  /\ \A j \in 1..i : h[i].writes[j].target=rows[j].target
                  /\ \A key \in DOMAIN initial :
                       LET j == LatestWriter(rows,i+1,key)
                       IN h[i].values[key]=IF j=0 THEN initial[key] ELSE h[i].writes[j].value)
<1>base. P(0) BY SMT DEF P,LatestWriter
<1>step. \A i \in Nat : P(i) => P(i+1)
    BY AppendProperties, SMT DEF P,LatestWriter,AssignmentAdvance
<1>. QED BY <1>base,<1>step,NatInduction,SMT DEF P


\* Alternative nonblock queries reach the S1 scope at a concrete index and
\* read the declared runtime entry. The value relation is a relation on the
\* entire incoming environment; evaluation and selected declaration remain
\* separate obligations.
SeedNonblockReadScopes ==
    \A p \in SeedInputs : \A ir : Lowered(p,ir) =>
      \A q \in SeedExpressionQueries(p) :
        LET ds == Declarations(p)
            h == DeclarationTrace(p,ir,ds)
            t == SourceTerm(p,q,q.occurrence)
            ty == SeedReadTypePair(ir,q)
            id == h[q.scopeIndex][t.key]
            rep == ObserveIRBinding(IRQueryBindings(ir,q),id)
        IN (q.scopeKind # "block" /\ t.kind="read") =>
             /\ q.scopeIndex \in 0..Len(ds)
             /\ t.key \in DOMAIN q.entry /\ t.key \in DOMAIN h[q.scopeIndex]
             /\ SeedResolvedReadID(ir,q)=id
             /\ ty.source=ReadStorageType(ir,q,id)
             /\ \A k \in DOMAIN q.entry \cap DOMAIN h[q.scopeIndex] :
                  LET slot == h[q.scopeIndex][k]
                  IN FormalReadValue(ReadStorageType(ir,q,slot),ObserveIRBinding(IRQueryBindings(ir,q),slot))=q.entry[k]
             /\ ConvertReadValue(ty.source,ty.target,rep)=Good(FormalReadValue(ty.source,rep))
             /\ ChildResult(ir,q,"ir")=ConvertReadValue(ty.source,ty.target,rep)

QueryScopeReady(p,ir,q) ==
    IF q.scopeKind="block"
    THEN LET sh == SourceBlockHistory(p,q.block,q.blockEntry)
             ih == IRBlockHistory(p,ir,q.block,q.blockEntry)
             i == q.assignment
         IN sh[i-1].kind="live" /\ sh[i-1]=ih[i-1]
    ELSE TRUE

\* For literals/reads/adds each child remains at the same prefix. For
\* reached binding, sequence and selection queries follow the actual child
\* context. The binding must cover every reached read under that context.
SeedExpressionScopeTransitions ==
    \A p \in SeedInputs : \A ir : Lowered(p,ir) =>
      \A q \in SeedExpressionQueries(p) : QueryScopeReady(p,ir,q) =>
        LET term == SourceTerm(p,q,q.occurrence)
            cs == SourceChildren(p,q,term)
        IN /\ (q.scopeKind="block" /\ term.kind="read" => q \in SeedBlockReadQueries(p,ir))
           /\ \A j \in DOMAIN cs : QueryScopeReady(p,ir,cs[j])

THEOREM RelatedReadPrefixDeterminesTheReturnedOperand ==
    ASSUME SeedAssignmentReturn, SeedBlockExecution, SeedReachedReadBinding
    PROVE \A p \in SeedInputs : \A ir : Lowered(p,ir) =>
              \A q \in SeedBlockReadQueries(p,ir) : QueryScopeReady(p,ir,q) => SeedReadPostcondition(p,ir,q)
PROOF
<1>. SUFFICES ASSUME NEW p \in SeedInputs, NEW ir, Lowered(p,ir),
                    NEW q \in SeedBlockReadQueries(p,ir), QueryScopeReady(p,ir,q)
              PROVE SeedReadPostcondition(p,ir,q)
    BY SMT
<1>. DEFINE b == q.block
            e == q.blockEntry
            i == q.assignment
            key == SeedReadSourceKey(p,q)
            sh == SourceBlockHistory(p,b,e)
            ih == IRBlockHistory(p,ir,b,e)
            src == SourceAssignments(p,b,e)
            rows == CompiledRows(p,ir,b,e)
            h == SchedulerTrace(p,ir,b,e)
<1>declaration. SeedResolvedReadID(ir,q)=SeedReadDeclaration(p,ir,q)
    BY SeedAssignmentReturn,SeedReachedReadBinding,LookupUsesLatestStrictlyEarlierWrite,SMT
       DEF b,e,i,key,src,rows,h,SeedReadDeclaration,SeedReadWriter,SeedAssignmentReturn,SeedReachedReadBinding,LatestWriter
<1>prefix. /\ ih[i-1]=sh[i-1] /\ ih[i-1].kind="live"
    BY QueryScopeReady(p,ir,q),SeedReachedReadBinding,SMT DEF QueryScopeReady,SeedReachedReadBinding,b,e,i,src,sh,ih
<1>authored. SeedReadValue(p,q)=
      IF SeedReadWriter(p,q)=0 THEN AuthoredEntryValues(p,b,e)[key]
      ELSE sh[i-1].writes[SeedReadWriter(p,q)].value
    BY SeedReachedReadBinding,SeedAssignmentReturn,SeedBlockExecution,AuthoredPrefixLookupUsesItsLastWrite,SMT
       DEF SeedReachedReadBinding,SeedAssignmentReturn,SeedBlockExecution,b,e,i,key,sh,src,
           SeedReadValue,SeedReadWriter,AssignmentAdvance
<1>. QED BY <1>declaration,<1>prefix,<1>authored,SeedReachedReadBinding,SMT
    DEF SeedReachedReadBinding, SeedReadPostcondition,SeedReadDeclaration,SelectedID,
        SeedReadWriter,LatestWriter,b,e,i,key,sh,ih,src,rows

THEOREM CheckedSeedExpressionQueriesPreserveTheirResults ==
    ASSUME SeedExpressionStructure, SeedExpressionOperations, SeedChildResultBinding,
           SeedAssignmentReturn, SeedBlockExecution, SeedReachedReadBinding,
           SeedNonblockReadScopes, SeedExpressionScopeTransitions
    PROVE \A p \in SeedInputs : \A ir : Lowered(p,ir) =>
             \A q \in SeedExpressionQueries(p) :
                 QueryScopeReady(p,ir,q) => ChildResult(p,q,"source")=ChildResult(ir,q,"ir")
PROOF
<1>. SUFFICES ASSUME NEW p \in SeedInputs, NEW ir, Lowered(p,ir)
              PROVE \A q \in SeedExpressionQueries(p) : QueryScopeReady(p,ir,q) => ChildResult(p,q,"source")=ChildResult(ir,q,"ir")
    BY SMT
<1>. DEFINE P(k) == \A q \in SeedExpressionQueries(p) : (q.rank=k /\ QueryScopeReady(p,ir,q)) =>
                              ChildResult(p,q,"source")=ChildResult(ir,q,"ir")
<1>step. \A k \in Nat : (\A j \in 0..(k-1) : P(j)) => P(k)
    BY SeedExpressionStructure,SeedExpressionOperations,SeedChildResultBinding,
       RelatedReadPrefixDeterminesTheReturnedOperand,SeedNonblockReadScopes,SeedExpressionScopeTransitions,SMT
       DEF P,SeedExpressionStructure,SeedExpressionOperations,SeedExpressionEvaluationBindings,
           SeedReachedExpressionPrimitiveLaws,SourcePrimitiveInputs,IRPrimitiveInputs,SeedChildResultBinding,
           SeedNonblockReadScopes,SeedExpressionScopeTransitions,SeedReadPostcondition,SeedReadValue,SeedReadSourceKey
<1>. QED BY <1>step,GeneralNatInduction,SeedExpressionStructure,SMT DEF P,SeedExpressionStructure

THEOREM ReturnedSeedBlockPreservesEveryReachedPrefix ==
    ASSUME SeedAssignmentReturn, SeedBlockExecution,
           SeedExpressionStructure, SeedExpressionOperations, SeedChildResultBinding,
           SeedReachedReadBinding, SeedNonblockReadScopes, SeedExpressionScopeTransitions,
           NEW p \in SeedInputs, NEW ir, Lowered(p,ir),
           NEW b \in Blocks(p), NEW e \in BlockEntry(p,b)
    PROVE /\ \A i \in 0..Len(SourceAssignments(p,b,e)) :
                    SourceBlockHistory(p,b,e)[i]=IRBlockHistory(p,ir,b,e)[i]
          /\ IRBlockObs(ir,b,e,p)=SourceBlockObs(p,b,e)
PROOF
<1>. DEFINE src == SourceAssignments(p,b,e)
            sh == SourceBlockHistory(p,b,e)
            ih == IRBlockHistory(p,ir,b,e)
            P(k) == k>Len(src) \/ (sh[k]=ih[k] /\ sh[k].kind \in {"live","error"})
<1>base. P(0)
    BY SeedBlockExecution,SMT DEF SeedBlockExecution,P,sh,ih
<1>step. \A k \in Nat : P(k) => P(k+1)
    BY SeedBlockExecution,SeedAssignmentReturn,CheckedSeedExpressionQueriesPreserveTheirResults,SMT
       DEF SeedBlockExecution,SeedAssignmentReturn,QueryScopeReady,P,src,sh,ih,AssignmentAdvance
<1>. QED BY <1>base,<1>step,NatInduction,SeedBlockExecution,SMT
       DEF SeedBlockExecution,P,src,sh,ih



THEOREM ReturnedSeedReadsUseTheLatestAuthoredDeclarationAndValue ==
    ASSUME SeedAssignmentReturn, SeedBlockExecution, SeedReachedReadBinding,
           SeedExpressionStructure, SeedExpressionOperations, SeedChildResultBinding,
           SeedNonblockReadScopes, SeedExpressionScopeTransitions
    PROVE \A p \in SeedInputs : \A ir : Lowered(p,ir) =>
              \A q \in SeedBlockReadQueries(p,ir) : SeedReadPostcondition(p,ir,q)
    BY ReturnedSeedBlockPreservesEveryReachedPrefix,RelatedReadPrefixDeterminesTheReturnedOperand,
       SeedReachedReadBinding,SMT DEF SeedReachedReadBinding,QueryScopeReady

\* S6. Expose initial histories and observations of actual IR actions.
\* Each action query binds one invocation and one related entry state. This
\* interface deliberately names residual constructor/control obligations.
CONSTANTS InitOrder(_), SourceInitAt(_,_), IRInitAt(_,_,_), InitEntry(_),
          SourceInitBranch(_,_), IRInitBranch(_,_,_), InitQuery(_,_,_,_),
          InitAppend(_,_,_), SourceFinalize(_,_), IRFinalize(_,_,_),
          SourceInitVerdict(_,_), IRInitVerdict(_,_,_),
          AuthoredMaterializedInit(_,_), ReturnedMaterializedInit(_,_,_),
          EntryStates(_), Invocations(_,_), IRCandidates(_,_,_),
          ActionQuery(_,_,_), SourceActionAt(_,_), IRActionAt(_,_,_),
          SourceBlockControlFrame(_,_,_), IRBlockControlFrame(_,_,_,_),
          SourceRunObservation(_), IRRunObservation(_,_)


InitialSelected(branch,verdict,state) ==
    IF branch.kind="error" THEN branch
    ELSE CASE verdict.kind="keep" -> [kind |-> "state", value |-> state]
           [] verdict.kind="drop" -> [kind |-> "drop"]
           [] OTHER -> [kind |-> "error", site |-> verdict.site, payload |-> verdict.payload,
                        entry |-> branch.entry, before |-> branch.prefix]

InitialFailures(xs) ==
    LET failures[i \in 0..Len(xs)] ==
        IF i=0 THEN <<>>
        ELSE IF xs[i].kind="error" THEN Append(failures[i-1],xs[i]) ELSE failures[i-1]
    IN failures[Len(xs)]
InitialSummary(xs) ==
    [states |-> {xs[i].value : i \in {j \in DOMAIN xs : xs[j].kind="state"}},
     failures |-> InitialFailures(xs)]

SeedInitOperations ==
    \A p \in SeedInputs : \A ir : Lowered(p,ir) =>
      LET order == InitOrder(p)
      IN /\ SourceInitAt(p,0)=InitEntry(p) /\ IRInitAt(p,ir,0)=InitEntry(p)
         /\ \A i \in 1..Len(order) : \A stage :
              (stage=SourceInitAt(p,i-1) /\ stage=IRInitAt(p,ir,i-1)) =>
                /\ SourceInitAt(p,i)=[j \in DOMAIN stage |->
                       IF stage[j].kind="error" THEN stage[j]
                       ELSE LET q == InitQuery(p,order[i],stage[j],i)
                            IN InitAppend(stage[j],order[i],ChildResult(p,q,"source"))]
                /\ IRInitAt(p,ir,i)=[j \in DOMAIN stage |->
                       IF stage[j].kind="error" THEN stage[j]
                       ELSE LET q == InitQuery(p,order[i],stage[j],i)
                            IN InitAppend(stage[j],order[i],ChildResult(ir,q,"ir"))]
                /\ \A j \in DOMAIN stage : stage[j].kind#"error" =>
                           LET q == InitQuery(p,order[i],stage[j],i)
                           IN q \in SeedExpressionQueries(p) /\ q.scopeKind # "block"
         /\ \A stage : stage=SourceInitAt(p,Len(order)) /\ stage=IRInitAt(p,ir,Len(order)) =>
               /\ \A j \in DOMAIN stage :
                      LET branch == stage[j]
                      IN branch.kind # "error" =>
                         /\ IRInitVerdict(p,ir,branch)=SourceInitVerdict(p,branch)
                         /\ (SourceInitVerdict(p,branch).kind="keep" =>
                                ReturnedMaterializedInit(p,ir,branch)=AuthoredMaterializedInit(p,branch))
               /\ SourceFinalize(p,stage)=InitialSummary(
                    [j \in DOMAIN stage |->
                         InitialSelected(stage[j],SourceInitVerdict(p,stage[j]),AuthoredMaterializedInit(p,stage[j]))])
               /\ IRFinalize(p,ir,stage)=InitialSummary(
                    [j \in DOMAIN stage |->
                         InitialSelected(stage[j],IRInitVerdict(p,ir,stage[j]),ReturnedMaterializedInit(p,ir,stage[j]))])


\* A block history records tentative writes. Its enclosing invocation
\* controls the actual commit and continuation. A failing history never
\* invokes this frame projection, including when the action moves the PC.
BlockStepWithFrame(obs, Frame(_)) ==
    [successors |-> {Frame(s) : s \in obs.successors}, failures |-> obs.failures]
SeedBlockSourceStep(p,q) ==
    LET Frame(s) == SourceBlockControlFrame(p,q,s)
    IN BlockStepWithFrame(SourceBlockObs(p,q.block,q.entry),Frame)
SeedBlockIRStep(p,ir,q) ==
    LET Frame(s) == IRBlockControlFrame(p,ir,q,s)
    IN BlockStepWithFrame(IRBlockObs(ir,q.block,q.entry,p),Frame)

SeedMachineActionEvaluationBindings ==
    \A p \in SeedInputs : \A ir : Lowered(p,ir) =>
      \A e \in EntryStates(p) :
        /\ IRCandidates(p,ir,e)=Invocations(p,e)
        /\ \A inv \in Invocations(p,e) :
         LET q == ActionQuery(p,e,inv)
         IN CASE q.kind="block" ->
                   /\ q.block \in Blocks(p) /\ q.entry \in BlockEntry(p,q.block)
                   /\ SourceActionAt(p,q)=SeedBlockSourceStep(p,q)
                   /\ IRActionAt(p,ir,q)=SeedBlockIRStep(p,ir,q)
                   /\ \A s \in SourceBlockObs(p,q.block,q.entry).successors :
                        IRBlockControlFrame(p,ir,q,s)=SourceBlockControlFrame(p,q,s)
               [] OTHER ->
                   /\ SourceActionAt(p,q)=SourcePrimitive(p,q,q.children)
                   /\ IRActionAt(p,ir,q)=IRPrimitive(ir,q,q.children)

SeedReachedControlPrimitiveLaws ==
    \A p \in SeedInputs : \A ir : Lowered(p,ir) =>
      \A e \in EntryStates(p) : \A inv \in Invocations(p,e) :
         LET q == ActionQuery(p,e,inv)
         IN q.kind # "block" =>
               SourcePrimitive(p,q,q.children)=IRPrimitive(ir,q,q.children)

SeedMachineActionOperations ==
    SeedMachineActionEvaluationBindings /\ SeedReachedControlPrimitiveLaws

\* For conditional/loop/termination/call sites, bind the physical selected
\* child, guard, continuation and frame here. For infinite observations,
\* separately supply both directions with progress-sensitive silent cuts.
SeedRunAndObservationBinding ==
    \A p \in SeedInputs : \A ir : Lowered(p,ir) =>
      LET n == Len(InitOrder(p))
      IN /\ SourceObs(p) =
          [initial |-> SourceFinalize(p,SourceInitAt(p,n)),
           calls |-> [e \in EntryStates(p) |-> Invocations(p,e)],
           steps |-> [e \in EntryStates(p) |-> [inv \in Invocations(p,e) |->
                         SourceActionAt(p,ActionQuery(p,e,inv))]],
           runs |-> SourceRunObservation(p)]
         /\ IRObs(p,ir) =
          [initial |-> IRFinalize(p,ir,IRInitAt(p,ir,n)),
           calls |-> [e \in EntryStates(p) |-> IRCandidates(p,ir,e)],
           steps |-> [e \in EntryStates(p) |-> [inv \in IRCandidates(p,ir,e) |->
                         IRActionAt(p,ir,ActionQuery(p,e,inv))]],
           runs |-> IRRunObservation(p,ir)]


\* Finite traces use the empty word and one actual labelled edge at a
\* time. Initial closure and every target's canonical view are obligations.
CONSTANTS SeedAlphabet(_), SourceFollow(_,_,_), IRFollow(_,_,_,_),
          SourceInfinite(_), IRInfinite(_,_), IRVisibleCuts(_,_,_),
          CanonicalRun(_,_,_), SourceFair(_,_), IRFair(_,_,_)

SourceEnds(p,initial,word) ==
    LET ends[i \in 0..Len(word)] ==
        IF i=0 THEN initial ELSE UNION {SourceFollow(p,e,word[i]) : e \in ends[i-1]}
    IN ends[Len(word)]
IREnds(p,ir,initial,word) ==
    LET ends[i \in 0..Len(word)] ==
        IF i=0 THEN initial ELSE UNION {IRFollow(p,ir,e,word[i]) : e \in ends[i-1]}
    IN ends[Len(word)]

SeedRunEdgesAndCuts ==
    \A p \in SeedInputs : \A ir : Lowered(p,ir) =>
      LET n == Len(InitOrder(p))
          si == SourceFinalize(p,SourceInitAt(p,n)).states
          ii == IRFinalize(p,ir,IRInitAt(p,ir,n)).states
      IN /\ si \subseteq EntryStates(p) /\ ii \subseteq EntryStates(p)
         /\ \A e \in EntryStates(p) : \A label \in SeedAlphabet(p) :
              LET q == ActionQuery(p,e,label)
              IN /\ SourceFollow(p,e,label) =
                      (IF label \in Invocations(p,e) THEN SourceActionAt(p,q).successors ELSE {})
                 /\ IRFollow(p,ir,e,label) =
                      (IF label \in IRCandidates(p,ir,e) THEN IRActionAt(p,ir,q).successors ELSE {})
                 /\ SourceFollow(p,e,label) \cup IRFollow(p,ir,e,label) \subseteq EntryStates(p)
         /\ SourceRunObservation(p) =
              [finite |-> [word \in Seq(SeedAlphabet(p)) |-> SourceEnds(p,si,word)],
               infinite |-> {a \in SourceInfinite(p) : SourceFair(p,a)}]
         /\ IRRunObservation(p,ir) =
              [finite |-> [word \in Seq(SeedAlphabet(p)) |-> IREnds(p,ir,ii,word)],
               infinite |-> {CanonicalRun(p,ir,r) : r \in {run \in IRInfinite(p,ir) : IRFair(p,ir,run)}}]

\* A cut indexed by Nat must reach every visible step in order, have no
\* extra visible steps, and give the actual related hidden/control states.
\* The reverse obligation supplies one coherent infinite lift. Independently
\* matching each finite prefix does not supply a single infinite run.
SeedInfiniteProgressAndFairness ==
    \A p \in SeedInputs : \A ir : Lowered(p,ir) =>
        /\ \A r \in IRInfinite(p,ir) :
                /\ IRVisibleCuts(p,ir,r)
                /\ CanonicalRun(p,ir,r) \in SourceInfinite(p)
                /\ (IRFair(p,ir,r) <=> SourceFair(p,CanonicalRun(p,ir,r)))
        /\ \A a \in SourceInfinite(p) :
                \E r \in IRInfinite(p,ir) :
                    IRVisibleCuts(p,ir,r) /\ CanonicalRun(p,ir,r)=a

THEOREM SharedSeedRunObservationsFollowEdgesAndCuts ==
    ASSUME SeedRunEdgesAndCuts, SeedInfiniteProgressAndFairness,
           NEW p \in SeedInputs, NEW ir, Lowered(p,ir),
           NEW initial,
           initial=SourceFinalize(p,SourceInitAt(p,Len(InitOrder(p)))),
           initial=IRFinalize(p,ir,IRInitAt(p,ir,Len(InitOrder(p)))),
           \A e \in EntryStates(p) :
              /\ IRCandidates(p,ir,e)=Invocations(p,e)
              /\ \A inv \in Invocations(p,e) :
                   SourceActionAt(p,ActionQuery(p,e,inv))=IRActionAt(p,ir,ActionQuery(p,e,inv))
    PROVE SourceRunObservation(p)=IRRunObservation(p,ir)
PROOF
<1>. DEFINE P(n) == \A w \in Seq(SeedAlphabet(p)) : Len(w)=n =>
                  /\ SourceEnds(p,initial.states,w)=IREnds(p,ir,initial.states,w)
                  /\ SourceEnds(p,initial.states,w) \subseteq EntryStates(p)
<1>base. P(0)
    BY SeedRunEdgesAndCuts,SMT DEF P,SeedRunEdgesAndCuts,SourceEnds,IREnds
<1>step. \A n \in Nat : P(n) => P(n+1)
    BY SeedRunEdgesAndCuts,SMT DEF P,SeedRunEdgesAndCuts,SourceEnds,IREnds
<1>words. \A n \in Nat : P(n) BY <1>base,<1>step,NatInduction
<1>infinite. {a \in SourceInfinite(p) : SourceFair(p,a)} =
             {CanonicalRun(p,ir,r) : r \in {run \in IRInfinite(p,ir) : IRFair(p,ir,run)}}
    BY SeedInfiniteProgressAndFairness,SMT DEF SeedInfiniteProgressAndFairness
<1>. QED BY <1>words,<1>infinite,SeedRunEdgesAndCuts,SMT DEF P,SeedRunEdgesAndCuts

SeedNonDeclarationOperations ==
    /\ SeedCompilerExecution /\ SeedAssignmentReturn
    /\ SeedExpressionStructure /\ SeedExpressionEvaluationBindings /\ SeedChildResultBinding
    /\ SeedBlockExecution /\ SeedReachedReadBinding /\ SeedNonblockReadScopes /\ SeedExpressionScopeTransitions
    /\ SeedInitOperations /\ SeedMachineActionEvaluationBindings /\ SeedRunAndObservationBinding
    /\ SeedRunEdgesAndCuts /\ SeedInfiniteProgressAndFairness

SeedNonPrimitiveOperations ==
    /\ SeedDeclarationReturn
    /\ SeedNonDeclarationOperations

SharedSeedOperations ==
    /\ SeedNonPrimitiveOperations
    /\ SeedReachedExpressionPrimitiveLaws
    /\ SeedReachedControlPrimitiveLaws

THEOREM SharedSeedCompilerDerivesLoweringContracts ==
    ASSUME SeedCompilerExecution, SeedDeclarationReturn, SeedAssignmentReturn,
           SeedExpressionStructure, SeedExpressionOperations, SeedChildResultBinding,
           SeedBlockExecution, SeedReachedReadBinding, SeedNonblockReadScopes, SeedExpressionScopeTransitions,
           SeedInitOperations, SeedMachineActionOperations,
           SeedRunAndObservationBinding, SeedRunEdgesAndCuts, SeedInfiniteProgressAndFairness
    PROVE SeedLoweringCoversInputs /\ SeedIRPreservesAuthoredMeaning
PROOF
<1>total. SeedLoweringCoversInputs BY SeedCompilerReachesAnActualReturn
<1>observations. SeedIRPreservesAuthoredMeaning
    <2>. SUFFICES ASSUME NEW p \in SeedInputs, NEW ir, Lowered(p,ir)
                  PROVE IRObs(p,ir)=SourceObs(p)
        BY DEF SeedIRPreservesAuthoredMeaning
    <2>. DEFINE n == Len(InitOrder(p))
                P(k) == k>n \/ SourceInitAt(p,k)=IRInitAt(p,ir,k)
    <2>base. P(0) BY SeedInitOperations,SMT DEF P,SeedInitOperations
    <2>step. \A k \in Nat : P(k) => P(k+1)
        BY SeedInitOperations,CheckedSeedExpressionQueriesPreserveTheirResults,SMT
           DEF P,n,SeedInitOperations,QueryScopeReady
    <2>initial. SourceFinalize(p,SourceInitAt(p,n))=IRFinalize(p,ir,IRInitAt(p,ir,n))
        BY <2>base,<2>step,NatInduction,SeedInitOperations,SMT
           DEF P,n,SeedInitOperations,InitialSelected
    <2>actions. \A e \in EntryStates(p) :
                 /\ IRCandidates(p,ir,e)=Invocations(p,e)
                 /\ \A inv \in Invocations(p,e) :
                     SourceActionAt(p,ActionQuery(p,e,inv))=IRActionAt(p,ir,ActionQuery(p,e,inv))
        BY SeedMachineActionOperations,ReturnedSeedBlockPreservesEveryReachedPrefix,SMT
           DEF SeedMachineActionOperations,SeedMachineActionEvaluationBindings,SeedReachedControlPrimitiveLaws,SeedBlockSourceStep,SeedBlockIRStep,BlockStepWithFrame
    <2>. QED BY <2>initial,<2>actions,SeedRunEdgesAndCuts,SeedInfiniteProgressAndFairness,SeedRunAndObservationBinding,
                SharedSeedRunObservationsFollowEdgesAndCuts,SMT
           DEF n,SeedRunAndObservationBinding
<1>. QED BY <1>total,<1>observations
THEOREM SharedSeedOperationsSupplyCompilerAndReadContracts ==
    ASSUME SharedSeedOperations
    PROVE /\ SeedLoweringCoversInputs /\ SeedIRPreservesAuthoredMeaning
          /\ \A p \in SeedInputs : \A ir : Lowered(p,ir) =>
                \A q \in SeedBlockReadQueries(p,ir) : SeedReadPostcondition(p,ir,q)
    BY SharedSeedCompilerDerivesLoweringContracts,ReturnedSeedReadsUseTheLatestAuthoredDeclarationAndValue
       DEF SharedSeedOperations,SeedNonPrimitiveOperations,SeedNonDeclarationOperations,SeedExpressionOperations,SeedMachineActionOperations
====
