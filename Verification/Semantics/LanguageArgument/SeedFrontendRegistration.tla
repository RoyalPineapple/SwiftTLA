---- MODULE SeedFrontendRegistration ----
EXTENDS SeedSharedCompiler

\* Reviewed Swift interpretation of SpecExpressionMacro.swift:82-90,132-155.
\* bare[i] is the set of names selected by the optional bare-reference cast at
\* original i. Eligible(p)[i] preserves the actual let-binding iteration and
\* classification before the explicit-name test. Recognizing those syntax
\* operations from a production invocation remains a binding obligation.
ExplicitRegistrations(bare,n) == UNION {bare[i] : i \in 1..n}
RegistrationExtras(bare,eligible,n) ==
    [i \in 1..n |-> SelectSeq(eligible[i], LAMBDA name : name \notin ExplicitRegistrations(bare,n))]

RegistrationStream(originals,extras,n) ==
    LET stream[i \in 0..Len(originals)] ==
        IF i=0 THEN <<>> ELSE stream[i-1] \o <<originals[i]>> \o extras[i]
    IN stream[n]

ExtraLength(extras,n) ==
    LET length[i \in 0..n] == IF i=0 THEN 0 ELSE length[i-1]+Len(extras[i])
    IN length[n]

\* The reviewed map consumes one next() for the unmarked item in each group.
\* The emitted syntax comes from the rewritten original or the generated
\* reference. VerifyRewrite checks the original count before this map runs.
RewrittenBuilderReturn(originals,rewritten,extras) ==
    IF Len(RegistrationStream(originals,extras,Len(originals)))=Len(originals)
    THEN rewritten
    ELSE RegistrationStream(rewritten,extras,Len(originals))

THEOREM EachOriginalConsumesOneRewrittenStatement ==
    ASSUME NEW values, NEW originals \in Seq(values), NEW rewritten \in Seq(values),
           Len(rewritten)=Len(originals), NEW extras \in [DOMAIN originals -> Seq(values)]
    PROVE /\ RewrittenBuilderReturn(originals,rewritten,extras)=
                RegistrationStream(rewritten,extras,Len(originals))
          /\ \A i \in 0..Len(originals) :
                /\ Len(RegistrationStream(rewritten,extras,i))=i+ExtraLength(extras,i)
                /\ (i<Len(originals) => i+1 \in DOMAIN rewritten)
                /\ (Len(RegistrationStream(rewritten,extras,i))=i =>
                     /\ \A j \in 1..i : extras[j]= <<>>
                     /\ RegistrationStream(rewritten,extras,i)=SubSeq(rewritten,1,i))
PROOF
<1>. DEFINE n == Len(originals)
            P(i) == /\ ExtraLength(extras,i) \in Nat
                    /\ Len(RegistrationStream(originals,extras,i))=i+ExtraLength(extras,i)
                    /\ Len(RegistrationStream(rewritten,extras,i))=i+ExtraLength(extras,i)
                    /\ (ExtraLength(extras,i)=0 =>
                          /\ \A j \in 1..i : extras[j]= <<>>
                          /\ RegistrationStream(rewritten,extras,i)=SubSeq(rewritten,1,i))
<1>base. P(0) BY SMT DEF P,RegistrationStream,ExtraLength,SubSeq
<1>step. \A i \in 1..n : (\A j \in 0..(i-1) : P(j)) => P(i)
    BY ConcatProperties,SubSeqProperties,SMT DEF n,P,RegistrationStream,ExtraLength
<1>all. \A i \in 0..n : P(i)
    BY <1>base,<1>step,FiniteIndexedPrefixProperty,SMT DEF n
<1>return. RewrittenBuilderReturn(originals,rewritten,extras)=RegistrationStream(rewritten,extras,n)
    BY <1>all,SMT DEF n,P,RewrittenBuilderReturn,SubSeq
<1>. QED BY <1>all,<1>return,SMT DEF n,P

THEOREM AnExplicitReferenceSuppressesItsInferredRegistration ==
    ASSUME NEW bare, NEW eligible, NEW n \in Nat,
           NEW i \in 1..n, NEW j \in 1..n, NEW name \in bare[j],
           NEW names, eligible[i] \in Seq(names)
    PROVE \A k \in DOMAIN RegistrationExtras(bare,eligible,n)[i] :
                  RegistrationExtras(bare,eligible,n)[i][k] # name
    BY SMT DEF RegistrationExtras,ExplicitRegistrations,SelectSeq

\* The actual parser/builder prefix adapter must read the normal returns and
\* accepted diagnostic path. The lowering adapter projects the attached
\* declaration rows from the final builder state, before erasing origin.
\* No blanket correctness premise about SeedDeclarationReturn is used here.
CONSTANTS RegistrationRowsAt(_,_,_), RegistrationScopesAt(_,_)

RegistrationDeclarationOperations ==
    \A p \in SeedInputs : \A ir : Lowered(p,ir) =>
      LET ds == Declarations(p)
          n == Len(ds)
          at == RegistrationRowsAt(p,ir,ds)
          names == RegistrationScopesAt(p,ir)
      IN /\ n \in Nat /\ DOMAIN ds=1..n
         /\ DOMAIN at=0..n /\ at[0]= <<>>
         /\ DOMAIN names=0..n /\ names[0]=InitialNames(p)
         /\ DeclarationTrace(p,ir,ds)=names
         /\ ReturnedDeclarations(ir)=at[n]
         /\ \A i \in 1..n :
              \E row :
                  /\ at[i]=Append(at[i-1],row)
                  /\ DeclaredAt(p,ds[i],row.id) /\ row.owner=ds[i].owner
                  /\ BinderAvailable(p,names[i-1],ds[i],row.id)
                  /\ names[i]=ScopeRebase(p,names[i-1],ds[i],row.id)
                  /\ \A j \in DOMAIN at[i-1] : at[i-1][j].id # row.id

THEOREM RegistrationDeclarationPrefixesSupplyTheSeedReturn ==
    ASSUME RegistrationDeclarationOperations
    PROVE SeedDeclarationReturn
PROOF
<1>. SUFFICES ASSUME NEW p \in SeedInputs, NEW ir, Lowered(p,ir)
             PROVE LET ds == Declarations(p)
                       rs == ReturnedDeclarations(ir)
                       tr == DeclarationTrace(p,ir,ds)
                   IN /\ Len(rs)=Len(ds) /\ DOMAIN tr=0..Len(ds) /\ tr[0]=InitialNames(p)
                      /\ \A i \in 1..Len(ds) :
                          /\ DeclaredAt(p,ds[i],rs[i].id) /\ rs[i].owner=ds[i].owner
                          /\ BinderAvailable(p,tr[i-1],ds[i],rs[i].id)
                          /\ tr[i]=ScopeRebase(p,tr[i-1],ds[i],rs[i].id)
                          /\ \A j \in 1..(i-1) : rs[j].id # rs[i].id
    BY DEF SeedDeclarationReturn
<1>. DEFINE ds == Declarations(p)
            at == RegistrationRowsAt(p,ir,ds)
            tr == RegistrationScopesAt(p,ir)
            n == Len(ds)
            good(k) ==
                /\ Len(at[k])=k /\ DOMAIN at[k]=1..k
                /\ \A i \in 1..k :
                    LET row == at[k][i]
                    IN /\ DeclaredAt(p,ds[i],row.id) /\ row.owner=ds[i].owner
                       /\ BinderAvailable(p,tr[i-1],ds[i],row.id)
                       /\ tr[i]=ScopeRebase(p,tr[i-1],ds[i],row.id)
                       /\ \A j \in 1..(i-1) : at[k][j].id # row.id
<1>base. good(0) BY SMT DEF RegistrationDeclarationOperations,good,at
<1>step. \A i \in 1..n : (\A j \in 0..(i-1) : good(j)) => good(i)
    <2>. SUFFICES ASSUME NEW i \in 1..n, good(i-1) PROVE good(i) BY SMT
    <2>row. PICK row :
          /\ at[i]=Append(at[i-1],row)
          /\ DeclaredAt(p,ds[i],row.id) /\ row.owner=ds[i].owner
          /\ BinderAvailable(p,tr[i-1],ds[i],row.id)
          /\ tr[i]=ScopeRebase(p,tr[i-1],ds[i],row.id)
          /\ \A j \in DOMAIN at[i-1] : at[i-1][j].id # row.id
        BY SMT DEF RegistrationDeclarationOperations,ds,at,tr,n
    <2>. QED BY <2>row,AppendProperties,SeqDef,SMT DEF good
<1>final. good(n) BY <1>base,<1>step,FiniteIndexedPrefixProperty,SMT DEF RegistrationDeclarationOperations,n,ds
<1>. QED BY <1>final,SMT DEF good,RegistrationDeclarationOperations,ds,at,tr,n
THEOREM SeedRegistrationSuppliesNonPrimitiveOperations ==
    ASSUME SeedNonDeclarationOperations, RegistrationDeclarationOperations
    PROVE SeedNonPrimitiveOperations
    BY RegistrationDeclarationPrefixesSupplyTheSeedReturn DEF SeedNonPrimitiveOperations
====
