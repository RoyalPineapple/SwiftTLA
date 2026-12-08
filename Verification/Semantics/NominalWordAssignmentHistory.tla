---- MODULE NominalWordAssignmentHistory ----
EXTENDS RenderedIntAssignmentActionRule

CONSTANTS HistoryDecode(_), HistoryAdd(_,_), HistoryCanAdd(_,_)

NominalGhostRootSteps(rows,before,plans) ==
    [i \in DOMAIN rows |-> [prefix \in [1..(i-1) -> Int] |->
        RenderedGhostTerms(plans[i],before,prefix)[plans[i].count]]]

NominalGhostRoots(rows, before, plans) ==
    CHOOSE roots \in [DOMAIN rows -> Int] :
        IndexedHistory(NominalGhostRootSteps(rows,before,plans),roots,Len(rows))

NominalGhostRows(rows, before, plans, roots) ==
    [i \in DOMAIN rows |-> RenderedGhostTerms(plans[i],before,HistoryPrefix(roots,i-1))]

NominalGhostInventory(rows, before, plans, starts) ==
    [plans |-> plans, starts |-> starts,
     terms |-> NominalGhostRows(rows,before,plans,NominalGhostRoots(rows,before,plans)),
     roots |-> NominalGhostRoots(rows,before,plans),
     guards |-> [i \in DOMAIN rows |->
         RenderedGhostGuards(plans[i],NominalGhostRows(rows,before,plans,NominalGhostRoots(rows,before,plans))[i])]]

LOCAL THEOREM GhostReadsUseIntegerEntryOrAnEarlierRoot ==
    ASSUME NEW rows, SupportedAssignmentList(rows), NEW before \in AssignmentBindings,
           NEW row \in DOMAIN rows, NEW plan, PhysicalAssignmentReadsMatchRoutes(rows,row,plan),
           NEW roots, \A k \in 1..(row-1) : roots[k] \in Int
    PROVE \A n \in 1..plan.count : plan.kinds[n]="read" =>
              PhysicalRhsBindings(plan,before,HistoryPrefix(roots,row-1))[n] \in Int
PROOF
<1>width. Len(rows) \in Nat /\ row \in 1..Len(rows)
    BY ONLY SupportedAssignmentList(rows),(row \in DOMAIN rows),SMT DEF SupportedAssignmentList
<1>. TAKE n \in 1..plan.count
<1>. SUFFICES ASSUME plan.kinds[n]="read"
             PROVE PhysicalRhsBindings(plan,before,HistoryPrefix(roots,row-1))[n] \in Int
    BY PTL
<1>. DEFINE key == AssignmentRhsPlan(rows[row]).reads[n]
            route == DirectCopyRoutes(Keys,rows)[row-1][key]
<1>read. key \in Keys /\ plan.reads[n]=route
    BY ONLY PhysicalAssignmentReadsMatchRoutes(rows,row,plan),(n \in 1..plan.count),
        (plan.kinds[n]="read"),SMT DEF PhysicalAssignmentReadsMatchRoutes,PhysicalAssignmentOperandsMatch,key,route
<1>physical. PhysicalRhsBindings(plan,before,HistoryPrefix(roots,row-1))[n]
                = CopyReferenceValue(before,HistoryPrefix(roots,row-1),route)
    BY ONLY <1>read,(n \in 1..plan.count),(plan.kinds[n]="read"),SMT DEF PhysicalRhsBindings
<1>ids. /\ (route[1]="capture" => route[2] \in 1..(row-1))
        /\ (route[1]#"capture" => route= <<"state",key>>)
    BY ONLY <1>width,<1>read,ReachedAssignmentRoutesUseOnlyEarlierCaptures,SMT
        DEF route,DirectCopyRoutes,DirectCopyReference
<1>. QED BY ONLY <1>physical,<1>ids,<1>read,(before \in AssignmentBindings),
    (\A k \in 1..(row-1) : roots[k] \in Int),SMT
    DEF CopyReferenceValue,HistoryPrefix,AssignmentBindings,AssignmentIntValues

LOCAL THEOREM ActualPlansSupplyTheTotalGhostInventory ==
    ASSUME NEW rows, SupportedAssignmentList(rows), NEW before \in AssignmentBindings,
           NEW plans, NEW starts,
           \A i \in DOMAIN rows :
               /\ PhysicalAssignmentReadsMatchRoutes(rows,i,plans[i])
               /\ RenderedGhostGeometry(plans[i],starts[i])
               /\ \A n \in 1..plans[i].count :
                      plans[i].kinds[n]="literal" => plans[i].literals[n] \in Int
    PROVE RenderedAssignmentInventory(rows,before,NominalGhostInventory(rows,before,plans,starts))
PROOF
<1>. DEFINE g == NominalGhostInventory(rows,before,plans,starts)
            steps == NominalGhostRootSteps(rows,before,plans)
            roots == NominalGhostRoots(rows,before,plans)
<1>shape. Len(rows) \in Nat /\ DOMAIN rows=1..Len(rows)
    BY ONLY SupportedAssignmentList(rows) DEF SupportedAssignmentList
<1>inputPlans. \A i \in DOMAIN rows :
    /\ PhysicalAssignmentReadsMatchRoutes(rows,i,plans[i])
    /\ RenderedGhostGeometry(plans[i],starts[i])
    /\ \A n \in 1..plans[i].count :
        plans[i].kinds[n]="literal" => plans[i].literals[n] \in Int
    OBVIOUS
<1>input. \A i \in DOMAIN rows :
    \A prefix \in [1..(i-1) -> Int] :
       /\ RenderedRhsTerms(plans[i],before,prefix,starts[i],RenderedGhostTerms(plans[i],before,prefix))
       /\ RenderedRhsGuards(plans[i],RenderedGhostTerms(plans[i],before,prefix),
                RenderedGhostGuards(plans[i],RenderedGhostTerms(plans[i],before,prefix)))
       /\ RenderedGhostTerms(plans[i],before,prefix)[plans[i].count] \in Int
    <2>. TAKE i \in DOMAIN rows
    <2>. TAKE prefix \in [1..(i-1) -> Int]
    <2>plan. /\ PhysicalAssignmentReadsMatchRoutes(rows,i,plans[i])
             /\ RenderedGhostGeometry(plans[i],starts[i])
             /\ \A n \in 1..plans[i].count :
                    plans[i].kinds[n]="literal" => plans[i].literals[n] \in Int
        BY ONLY <1>inputPlans,(i \in DOMAIN rows),SMT
    <2>prior. \A k \in 1..(i-1) : prefix[k] \in Int
        BY ONLY (prefix \in [1..(i-1) -> Int]),SMT
    <2>prefix. HistoryPrefix(prefix,i-1) = prefix
        BY ONLY (prefix \in [1..(i-1) -> Int]),IsaM("auto") DEF HistoryPrefix
    <2>reads. \A n \in 1..plans[i].count : plans[i].kinds[n]="read" =>
                   PhysicalRhsBindings(plans[i],before,prefix)[n] \in Int
        BY ONLY <2>plan,<2>prior,<2>prefix,(i \in DOMAIN rows),SupportedAssignmentList(rows),
            (before \in AssignmentBindings),GhostReadsUseIntegerEntryOrAnEarlierRoot,SMT
    <2>terms. RenderedRhsTerms(plans[i],before,prefix,starts[i],RenderedGhostTerms(plans[i],before,prefix))
        BY ONLY <2>plan,<2>reads,PhysicalPlanConstructsItsTotalGhostTerms,SMT
    <2>guards. RenderedRhsGuards(plans[i],RenderedGhostTerms(plans[i],before,prefix),
                           RenderedGhostGuards(plans[i],RenderedGhostTerms(plans[i],before,prefix)))
        BY ONLY <2>plan,<2>reads,PhysicalPlanConstructsItsTotalGhostTerms,SMT
    <2>type. RenderedGhostTerms(plans[i],before,prefix)[plans[i].count] \in Int
        BY ONLY <2>terms,<2>plan,SMT DEF RenderedRhsTerms,RenderedGhostGeometry
    <2>. QED BY ONLY <2>terms,<2>guards,<2>type
<1>steps. \A i \in 1..Len(rows) : steps[i] \in [[1..(i-1) -> Int] -> Int]
    <2>. TAKE i \in 1..Len(rows)
    <2>source. i \in DOMAIN rows
        BY ONLY <1>shape,(i \in 1..Len(rows))
    <2>. DEFINE Domain == [1..(i-1) -> Int]
                Value(prefix) == RenderedGhostTerms(plans[i],before,prefix)[plans[i].count]
    <2>typing. \A prefix \in Domain : Value(prefix) \in Int
        BY ONLY <2>source,<1>input,SMT DEF Domain,Value
    <2>step. steps[i] = [prefix \in Domain |-> Value(prefix)]
        BY ONLY <2>source,SMT DEF Domain,Value,steps,NominalGhostRootSteps
    <2>. QED BY ONLY <2>typing,<2>step,SMT DEF Domain
<1>exists. \E h \in [DOMAIN rows -> Int] : IndexedHistory(steps,h,Len(rows))
    BY ONLY <1>shape,<1>steps,FiniteIndexedHistoryExists,SMT
<1>result. /\ roots \in [DOMAIN rows -> Int] /\ IndexedHistory(steps,roots,Len(rows))
    <2>. DEFINE H(history) == IndexedHistory(steps,history,Len(rows))
                Domain == [DOMAIN rows -> Int]
    <2>witness. \E history \in Domain : H(history)
        BY ONLY <1>exists DEF H,Domain
    <2>chosen. LET witness == CHOOSE history \in Domain : H(history)
               IN witness \in Domain /\ H(witness)
        BY ONLY <2>witness,SMT,Zenon
    <2>same. roots = (CHOOSE history \in Domain : H(history))
        BY ONLY DEF roots,NominalGhostRoots,steps,H,Domain
    <2>. QED BY ONLY <2>chosen,<2>same DEF H,Domain
<1>columns. /\ g.plans = plans /\ g.starts = starts /\ g.roots = roots
    BY ONLY DEF g,NominalGhostInventory,roots
<1>rows. \A i \in DOMAIN rows :
    LET prior == HistoryPrefix(roots,i-1)
        terms == RenderedGhostTerms(plans[i],before,prior)
    IN /\ g.terms[i] = terms
       /\ g.guards[i] = RenderedGhostGuards(plans[i],terms)
       /\ prior \in [1..(i-1) -> Int]
       /\ g.roots[i] = terms[plans[i].count]
    <2>. TAKE i \in DOMAIN rows
    <2>. DEFINE prior == HistoryPrefix(roots,i-1)
    <2>typed. prior \in [1..(i-1) -> Int]
        BY ONLY <1>shape,<1>result,(i \in DOMAIN rows),IsaM("auto"),SMT DEF prior,HistoryPrefix
    <2>out. roots[i]=steps[i][prior]
        BY ONLY <1>shape,<1>result,(i \in DOMAIN rows),SMT DEF IndexedHistory,prior
    <2>value. steps[i][prior]=RenderedGhostTerms(plans[i],before,prior)[plans[i].count]
        BY ONLY (i \in DOMAIN rows),<2>typed,SMT DEF steps,NominalGhostRootSteps
    <2>table. /\ g.terms[i] = RenderedGhostTerms(plans[i],before,prior)
              /\ g.guards[i] = RenderedGhostGuards(plans[i],g.terms[i])
        BY ONLY (i \in DOMAIN rows),SMT DEF g,NominalGhostInventory,NominalGhostRows,roots,prior
    <2>. QED BY ONLY <2>typed,<2>out,<2>value,<2>table,<1>columns DEF prior
<1>agreement. \A i \in DOMAIN rows :
    LET plan == g.plans[i]
    IN /\ PhysicalAssignmentReadsMatchRoutes(rows,i,plan)
       /\ RenderedRhsTerms(plan,before,HistoryPrefix(g.roots,i-1),g.starts[i],g.terms[i])
       /\ RenderedRhsGuards(plan,g.terms[i],g.guards[i])
       /\ g.roots[i]=g.terms[i][plan.count]
    <2>. TAKE i \in DOMAIN rows
    <2>prefix. HistoryPrefix(g.roots,i-1) \in [1..(i-1) -> Int]
        BY ONLY (i \in DOMAIN rows),<1>rows,<1>columns,SMT
    <2>cell. /\ PhysicalAssignmentReadsMatchRoutes(rows,i,plans[i])
              /\ g.terms[i] = RenderedGhostTerms(plans[i],before,HistoryPrefix(g.roots,i-1))
              /\ g.guards[i] = RenderedGhostGuards(plans[i],g.terms[i])
              /\ g.roots[i]=g.terms[i][plans[i].count]
        BY ONLY (i \in DOMAIN rows),<1>rows,<1>columns,<1>inputPlans,SMT
    <2>. QED BY ONLY (i \in DOMAIN rows),<1>columns,<2>prefix,<2>cell,<1>input,SMT
<1>. QED BY ONLY <1>agreement DEF g,RenderedAssignmentInventory

WordRow(words,i) == [terms |-> words.terms[i], guards |-> words.guards[i]]
WordBlockLive(words,plans,row) ==
    \A i \in 1..(row-1) : \A n \in 1..plans[i].count : words.guards[i][n]= <<TRUE>>

\* Operand equations are checked against the actually emitted RHS/LET text,
\* kept separate from comparison of authored and emitted read routes.
CapturedNominalWordBlock(rows,before,plans,words,Canonical,Decode(_),Add(_,_),CanAdd(_,_)) ==
    /\ \A key \in Keys : words.entry[key] \in Canonical /\ Decode(words.entry[key])=before[key]
    /\ \A i \in DOMAIN rows :
          LET plan == plans[i]
              observed == WordRow(words,i)
              captures == [k \in 1..(i-1) |-> words.terms[k][plans[k].count][1]]
          IN IF WordBlockLive(words,plans,i)
             THEN /\ ObservedWordRhs(plan,observed,words.leaves[i],Add,CanAdd)
                  /\ \A n \in 1..plan.count : WordNodeLive(observed.guards,n) =>
                       /\ (plan.kinds[n]="literal" =>
                              words.leaves[i][n] \in Canonical /\ Decode(words.leaves[i][n])=plan.literals[n])
                       /\ (plan.kinds[n]="read" =>
                              words.leaves[i][n]=CopyReferenceValue(words.entry,captures,plan.reads[n]))
             ELSE \A n \in 1..plan.count :
                        observed.terms[n]= <<>> /\ observed.guards[n]= <<>>

GhostRowAgreesWithWordExecution(g,words,i,Canonical,Decode(_)) ==
    LET plan == g.plans[i]
        observed == WordRow(words,i)
        live == WordBlockLive(words,g.plans,i)
    IN /\ (live <=> RenderedAssignmentsPass(g,i-1))
       /\ \A n \in 1..plan.count :
             LET reached == live /\ WordNodeLive(observed.guards,n)
                 passes == g.guards[i][n]
             IN /\ (reached <=>
                       RenderedAssignmentsPass(g,i-1) /\ EveryRenderedGuardPasses(g.guards[i],n-1))
                /\ (reached =>
                       /\ passes \in BOOLEAN
                       /\ observed.guards[n]= <<passes>>
                       /\ IF passes
                          THEN /\ observed.terms[n]# <<>> /\ observed.terms[n][1] \in Canonical
                               /\ Decode(observed.terms[n][1])=g.terms[i][n]
                          ELSE /\ observed.terms[n]= <<>> /\ plan.kinds[n]="add"
                               /\ Decode(observed.terms[plan.left[n]][1])=g.terms[i][plan.left[n]]
                               /\ Decode(observed.terms[plan.right[n]][1])=g.terms[i][plan.right[n]])
                /\ (~reached => observed.guards[n]= <<>> /\ observed.terms[n]= <<>>)
       /\ ((\A n \in 1..plan.count : observed.guards[n]= <<TRUE>>) <=>
             RenderedAssignmentsPass(g,i))
       /\ (RenderedAssignmentsPass(g,i) =>
              /\ observed.terms[plan.count][1] \in Canonical
              /\ Decode(observed.terms[plan.count][1])=g.roots[i])

THEOREM PhysicalNominalWordsSupplyTheExistingInventoryAndReachedValues ==
    ASSUME NEW rows, SupportedAssignmentList(rows), NEW before \in AssignmentBindings,
           NEW plans, NEW starts,
           \A i \in DOMAIN rows :
               /\ PhysicalAssignmentReadsMatchRoutes(rows,i,plans[i])
               /\ RenderedGhostGeometry(plans[i],starts[i])
               /\ \A n \in 1..plans[i].count :
                      plans[i].kinds[n]="literal" => plans[i].literals[n] \in Int,
           NEW words, NEW Canonical, NEW Decode(_), NEW Add(_,_), NEW CanAdd(_,_),
           WordAddRefinesSignedArithmetic(Canonical,Decode,Add,CanAdd),
           CapturedNominalWordBlock(rows,before,plans,words,Canonical,Decode,Add,CanAdd)
    PROVE LET ghost == NominalGhostInventory(rows,before,plans,starts)
          IN /\ RenderedAssignmentInventory(rows,before,ghost)
             /\ \A i \in DOMAIN rows : GhostRowAgreesWithWordExecution(ghost,words,i,Canonical,Decode)
PROOF
<1>. DEFINE g == NominalGhostInventory(rows,before,plans,starts)
            P(i) == i=0 \/ GhostRowAgreesWithWordExecution(g,words,i,Canonical,Decode)
<1>inventory. RenderedAssignmentInventory(rows,before,g)
    BY ActualPlansSupplyTheTotalGhostInventory DEF g
<1>shape. Len(rows) \in Nat /\ DOMAIN rows=1..Len(rows)
    BY ONLY SupportedAssignmentList(rows) DEF SupportedAssignmentList
<1>base. P(0) BY ONLY SMT DEF P
<1>step. \A i \in 1..Len(rows) : (\A k \in 0..(i-1) : P(k)) => P(i)
    <2>. SUFFICES ASSUME NEW i \in 1..Len(rows), \A k \in 0..(i-1) : P(k) PROVE P(i)
        OBVIOUS
    <2>. DEFINE plan == plans[i]
                observed == WordRow(words,i)
                prior == HistoryPrefix(g.roots,i-1)
                captures == [j \in 1..(i-1) |-> words.terms[j][plans[j].count][1]]
    <2>prior. \A j \in 1..(i-1) : GhostRowAgreesWithWordExecution(g,words,j,Canonical,Decode)
        BY ONLY (\A k \in 0..(i-1) : P(k)),SMT DEF P
    <2>prefix. WordBlockLive(words,plans,i) <=> RenderedAssignmentsPass(g,i-1)
        BY ONLY <2>prior,SMT DEF WordBlockLive,RenderedAssignmentsPass,GhostRowAgreesWithWordExecution,WordRow,g,NominalGhostInventory,NominalGhostRoots,NominalGhostRows,EveryRenderedGuardPasses
    <2>geometry. /\ RenderedRhsTerms(plan,before,prior,starts[i],g.terms[i])
                 /\ RenderedRhsGuards(plan,g.terms[i],g.guards[i])
                 /\ g.roots[i]=g.terms[i][plan.count]
                 /\ plan.count \in Nat \ {0}
                 /\ PhysicalAssignmentReadsMatchRoutes(rows,i,plan)
        BY ONLY <1>inventory,<1>shape,(i \in 1..Len(rows)),SMT
            DEF RenderedAssignmentInventory,RenderedRhsTerms,g,NominalGhostInventory,NominalGhostRoots,NominalGhostRows,plan,prior
    <2>unreached. CASE ~WordBlockLive(words,plans,i)
        BY ONLY <2>unreached,<2>prefix,<1>shape,<2>geometry,(i \in 1..Len(rows)),
            CapturedNominalWordBlock(rows,before,plans,words,Canonical,Decode,Add,CanAdd),SMT
            DEF P,GhostRowAgreesWithWordExecution,CapturedNominalWordBlock,WordRow,g,
                NominalGhostInventory,RenderedAssignmentsPass,plan
    <2>reached. CASE WordBlockLive(words,plans,i)
        <3>roots. \A j \in 1..(i-1) : captures[j] \in Canonical /\ Decode(captures[j])=prior[j]
            BY ONLY <2>prior,<2>prefix,<2>reached,SMT
                DEF captures,prior,HistoryPrefix,GhostRowAgreesWithWordExecution,WordRow,
                    RenderedAssignmentsPass,g,NominalGhostInventory
        <3>physical. ObservedWordRhs(plan,observed,words.leaves[i],Add,CanAdd)
            BY ONLY <2>reached,<1>shape,(i \in 1..Len(rows)),
                CapturedNominalWordBlock(rows,before,plans,words,Canonical,Decode,Add,CanAdd),SMT
                DEF CapturedNominalWordBlock,plan,observed
        <3>leaves. \A n \in 1..plan.count : plan.kinds[n]#"add" /\ WordNodeLive(observed.guards,n) =>
                         words.leaves[i][n] \in Canonical /\ Decode(words.leaves[i][n])=g.terms[i][n]
            <4>. TAKE n \in 1..plan.count
            <4>. SUFFICES ASSUME plan.kinds[n]#"add", WordNodeLive(observed.guards,n)
                         PROVE words.leaves[i][n] \in Canonical /\ Decode(words.leaves[i][n])=g.terms[i][n]
                BY PTL
            <4>literal. CASE plan.kinds[n]="literal"
                BY ONLY <4>literal,<2>reached,<2>geometry,<1>shape,(i \in 1..Len(rows)),(n \in 1..plan.count),
                    WordNodeLive(observed.guards,n),CapturedNominalWordBlock(rows,before,plans,words,Canonical,Decode,Add,CanAdd),SMT
                    DEF CapturedNominalWordBlock,RenderedRhsTerms,plan,observed
            <4>read. CASE plan.kinds[n]="read"
                <5>. DEFINE key == AssignmentRhsPlan(rows[i]).reads[n]
                             ref == DirectCopyRoutes(Keys,rows)[i-1][key]
                <5>route. key \in Keys /\ plan.reads[n]=ref
                    BY ONLY <2>geometry,<4>read,(n \in 1..plan.count),SMT
                        DEF PhysicalAssignmentReadsMatchRoutes,PhysicalAssignmentOperandsMatch,key,ref
                <5>bounded. /\ (ref[1]="capture" => ref[2] \in 1..(i-1))
                            /\ (ref[1]#"capture" => ref= <<"state",key>>)
                    BY ONLY <1>shape,(i \in 1..Len(rows)),<5>route,ReachedAssignmentRoutesUseOnlyEarlierCaptures,SMT
                        DEF ref,DirectCopyRoutes,DirectCopyReference
                <5>source. words.leaves[i][n]=CopyReferenceValue(words.entry,captures,ref)
                    BY ONLY <5>route,<4>read,<2>reached,<1>shape,(i \in 1..Len(rows)),(n \in 1..plan.count),
                        WordNodeLive(observed.guards,n),CapturedNominalWordBlock(rows,before,plans,words,Canonical,Decode,Add,CanAdd),SMT
                        DEF CapturedNominalWordBlock,plan,observed,captures
                <5>term. g.terms[i][n]=CopyReferenceValue(before,prior,ref)
                    BY ONLY <2>geometry,<4>read,<5>route,(n \in 1..plan.count),SMT DEF RenderedRhsTerms,PhysicalRhsBindings
                <5>. QED BY ONLY <3>roots,<5>route,<5>bounded,<5>source,<5>term,
                    CapturedNominalWordBlock(rows,before,plans,words,Canonical,Decode,Add,CanAdd),SMT
                    DEF CapturedNominalWordBlock,CopyReferenceValue
            <4>. QED BY ONLY <4>literal,<4>read,<2>geometry,(n \in 1..plan.count),(plan.kinds[n]#"add"),SMT
                DEF RenderedRhsTerms
        <3>nodes. \A n \in 1..plan.count :
              /\ (WordNodeLive(observed.guards,n) <=> EveryRenderedGuardPasses(g.guards[i],n-1))
              /\ (WordNodeLive(observed.guards,n) =>
                  /\ observed.guards[n]= <<g.guards[i][n]>>
                  /\ IF g.guards[i][n]
                     THEN /\ observed.terms[n]# <<>>
                          /\ observed.terms[n][1] \in Canonical
                          /\ Decode(observed.terms[n][1])=g.terms[i][n]
                     ELSE /\ observed.terms[n]= <<>>
                          /\ plan.kinds[n]="add"
                          /\ Decode(observed.terms[plan.left[n]][1])=g.terms[i][plan.left[n]]
                          /\ Decode(observed.terms[plan.right[n]][1])=g.terms[i][plan.right[n]])
              /\ (~WordNodeLive(observed.guards,n) => observed.guards[n]= <<>> /\ observed.terms[n]= <<>>)
            <4>terms. RenderedRhsTerms(plan,before,prior,starts[i],g.terms[i])
                BY ONLY <2>geometry, PTL
            <4>guards. RenderedRhsGuards(plan,g.terms[i],g.guards[i])
                BY ONLY <2>geometry, PTL
            <4>. HIDE DEF plan,observed,prior,g
            <4>. QED BY ONLY <4>terms,<4>guards,<3>physical,<3>leaves,
                WordAddRefinesSignedArithmetic(Canonical,Decode,Add,CanAdd),
                ReachedWordsRefineTheGhostTermsAndFirstGuard, IsaM("(-, rule assms, (rule assms)+)")
        <3>typed. \A n \in 1..plan.count : g.guards[i][n] \in BOOLEAN
            BY ONLY <2>geometry,SMT DEF RenderedRhsGuards,GeneratedAddDefined
        <3>guards. (\A n \in 1..plan.count : observed.guards[n]= <<TRUE>>) <=> EveryRenderedGuardPasses(g.guards[i],plan.count)
            BY ONLY <3>nodes,<2>geometry,SMT DEF WordNodeLive,EveryRenderedGuardPasses
        <3>. QED BY ONLY <2>reached,<2>prefix,<2>geometry,<3>nodes,<3>guards,<3>typed,SMT
            DEF P,GhostRowAgreesWithWordExecution,WordRow,RenderedAssignmentsPass,WordNodeLive,
                EveryRenderedGuardPasses,g,NominalGhostInventory,plan,observed
    <2>. QED BY ONLY <2>unreached,<2>reached,PTL
<1>length. Len(rows) \in Nat BY ONLY <1>shape, PTL
<1>. HIDE DEF P,g
<1>all. \A i \in 0..Len(rows) : P(i)
    BY ONLY <1>length,<1>base,<1>step,FiniteIndexedPrefixProperty
<1>. QED BY ONLY <1>shape,<1>all,<1>inventory,SMT DEF P,g

THEOREM TheFirstWordFailureUsesTheExistingOutcomePayload ==
    ASSUME NEW rows, NEW before, NEW ghost, NEW words, NEW Canonical, NEW Decode(_),
           NEW i \in 1..Len(rows), NEW n \in 1..ghost.plans[i].count,
           GhostRowAgreesWithWordExecution(ghost,words,i,Canonical,Decode)
    PROVE LET plan == ghost.plans[i]
              actual == words.terms[i]
              observed == WordRow(words,i)
              fails == WordBlockLive(words,ghost.plans,i) /\ WordNodeLive(observed.guards,n)
                        /\ observed.guards[n]= <<FALSE>>
          IN /\ (fails <=> RenderedAssignmentFailsAt(ghost,Len(rows),i,n))
             /\ (fails =>
                    /\ actual[n]= <<>>
                    /\ RenderedAssignmentFailure(rows,before,ghost,i,n).payload =
                           <<"integerOverflow","addition",
                              <<Decode(actual[plan.left[n]][1]), Decode(actual[plan.right[n]][1])>>>>)
PROOF
<1>. DEFINE plan == ghost.plans[i]
            w == WordRow(words,i)
            fails == WordBlockLive(words,ghost.plans,i) /\ WordNodeLive(w.guards,n) /\ w.guards[n]= <<FALSE>>
<1>guard. fails <=> RenderedAssignmentFailsAt(ghost,Len(rows),i,n)
    <2>. DEFINE reached == WordBlockLive(words,ghost.plans,i) /\ WordNodeLive(w.guards,n)
    <2>prefix. reached <=> RenderedAssignmentsPass(ghost,i-1) /\ EveryRenderedGuardPasses(ghost.guards[i],n-1)
        BY ONLY GhostRowAgreesWithWordExecution(ghost,words,i,Canonical,Decode),
            (n \in 1..ghost.plans[i].count),SMT DEF GhostRowAgreesWithWordExecution,reached,w
    <2>cell. reached => (ghost.guards[i][n] \in BOOLEAN /\ w.guards[n]= <<ghost.guards[i][n]>>)
        BY ONLY GhostRowAgreesWithWordExecution(ghost,words,i,Canonical,Decode),
            (n \in 1..ghost.plans[i].count),SMT DEF GhostRowAgreesWithWordExecution,reached,w
    <2>reject. reached => (w.guards[n]= <<FALSE>> <=> ~ghost.guards[i][n])
        BY ONLY <2>cell,SMT
    <2>. QED BY ONLY <2>prefix,<2>reject,(i \in 1..Len(rows)),(n \in 1..ghost.plans[i].count),SMT
        DEF fails,reached,RenderedAssignmentFailsAt,FirstRejectedRenderedGuard
<1>value. fails =>
        /\ words.terms[i][n]= <<>>
        /\ Decode(words.terms[i][plan.left[n]][1])=ghost.terms[i][plan.left[n]]
        /\ Decode(words.terms[i][plan.right[n]][1])=ghost.terms[i][plan.right[n]]
    BY ONLY <1>guard,GhostRowAgreesWithWordExecution(ghost,words,i,Canonical,Decode),
        (n \in 1..ghost.plans[i].count),SMT
        DEF fails,w,plan,WordRow,GhostRowAgreesWithWordExecution,RenderedAssignmentFailsAt,FirstRejectedRenderedGuard
<1>. QED BY ONLY <1>guard,<1>value,SMT
    DEF fails,w,plan,RenderedAssignmentFailure,RenderedTermOverflow,GeneratedOverflow

THEOREM ConfiguredPhysicalWordOperationsSupplyTheReachedHistory ==
    ASSUME NEW rows, SupportedAssignmentList(rows), NEW before \in AssignmentBindings,
           NEW plans, NEW starts,
           \A i \in DOMAIN rows :
               /\ PhysicalAssignmentReadsMatchRoutes(rows,i,plans[i])
               /\ RenderedGhostGeometry(plans[i],starts[i])
               /\ \A n \in 1..plans[i].count :
                      plans[i].kinds[n]="literal" => plans[i].literals[n] \in Int,
           NEW words, NEW Canonical,
           WordAddRefinesSignedArithmetic(Canonical,HistoryDecode,HistoryAdd,HistoryCanAdd),
           CapturedNominalWordBlock(rows,before,plans,words,Canonical,HistoryDecode,HistoryAdd,HistoryCanAdd)
    PROVE LET ghost == NominalGhostInventory(rows,before,plans,starts)
          IN /\ RenderedAssignmentInventory(rows,before,ghost)
             /\ \A i \in DOMAIN rows : GhostRowAgreesWithWordExecution(ghost,words,i,Canonical,HistoryDecode)
PROOF
<1>geometry. \A i \in DOMAIN rows :
               /\ PhysicalAssignmentReadsMatchRoutes(rows,i,plans[i])
               /\ RenderedGhostGeometry(plans[i],starts[i])
               /\ \A n \in 1..plans[i].count :
                      plans[i].kinds[n]="literal" => plans[i].literals[n] \in Int
    OBVIOUS
<1>. QED BY ONLY SupportedAssignmentList(rows),(before \in AssignmentBindings),<1>geometry,
    WordAddRefinesSignedArithmetic(Canonical,HistoryDecode,HistoryAdd,HistoryCanAdd),
    CapturedNominalWordBlock(rows,before,plans,words,Canonical,HistoryDecode,HistoryAdd,HistoryCanAdd),
    PhysicalNominalWordsSupplyTheExistingInventoryAndReachedValues,
    IsaM("(-, rule assms, (rule assms)+)")

\* One rejected guard determines the source site. Decode the two operands only on that branch.
WordGuardAt(ghost,words,i,n) ==
    LET w == WordRow(words,i)
        reached == WordBlockLive(words,ghost.plans,i) /\ WordNodeLive(w.guards,n)
    IN /\ (reached <=> RenderedAssignmentsPass(ghost,i-1) /\ EveryRenderedGuardPasses(ghost.guards[i],n-1))
       /\ (reached => ghost.guards[i][n] \in BOOLEAN /\ w.guards[n]= <<ghost.guards[i][n]>>)
       /\ (~reached => w.guards[n]= <<>>)

RejectedWordOperands(ghost,words,i,n,Decode(_)) ==
    LET w == WordRow(words,i)
        plan == ghost.plans[i]
    IN IF w.guards[n]= <<FALSE>>
       THEN <<Decode(w.terms[plan.left[n]][1]),Decode(w.terms[plan.right[n]][1])>>
       ELSE <<>>

RejectedWordChildren(ghost,words,i,n,operands) ==
    LET w == WordRow(words,i)
        p == ghost.plans[i]
    IN w.guards[n]= <<FALSE>> =>
         /\ w.terms[n]= <<>>
         /\ operands= <<ghost.terms[i][p.left[n]],ghost.terms[i][p.right[n]]>>

CertifiedRejectedWordCell(rows,before,ghost,words,i,n,operands) ==
    LET w == WordRow(words,i)
        fails == RenderedAssignmentFailsAt(ghost,Len(rows),i,n)
    IN /\ (w.guards[n]= <<FALSE>> <=> fails)
       /\ (fails =>
             /\ w.terms[n]= <<>>
             /\ RenderedAssignmentFailure(rows,before,ghost,i,n).payload =
                   <<"integerOverflow","addition",operands>>)

THEOREM RejectedWordCellSelectsTheCertifiedAdditionFailure ==
    ASSUME NEW rows, NEW before, NEW ghost, NEW words, NEW i \in 1..Len(rows),
           NEW n \in 1..ghost.plans[i].count, NEW operands,
           WordGuardAt(ghost,words,i,n), RejectedWordChildren(ghost,words,i,n,operands)
    PROVE CertifiedRejectedWordCell(rows,before,ghost,words,i,n,operands)
PROOF
<1>. DEFINE w == WordRow(words,i)
            fails == RenderedAssignmentFailsAt(ghost,Len(rows),i,n)
<1>selection. w.guards[n]= <<FALSE>> <=> fails
    BY ONLY WordGuardAt(ghost,words,i,n),(i \in 1..Len(rows)),(n \in 1..ghost.plans[i].count),SMT
       DEF w,fails,WordGuardAt,RenderedAssignmentFailsAt,FirstRejectedRenderedGuard
<1>payload. fails => RenderedAssignmentFailure(rows,before,ghost,i,n).payload =
                       <<"integerOverflow","addition",operands>>
    BY ONLY <1>selection,RejectedWordChildren(ghost,words,i,n,operands),SMT
       DEF w,RejectedWordChildren,RenderedAssignmentFailure,RenderedTermOverflow,GeneratedOverflow
<1>. QED BY ONLY <1>selection,<1>payload,RejectedWordChildren(ghost,words,i,n,operands),SMT
       DEF w,fails,CertifiedRejectedWordCell,RejectedWordChildren

THEOREM ConfiguredGuardCellSelectsTheFirstWordFailure ==
    ASSUME NEW rows, NEW before, NEW ghost, NEW words, NEW Canonical,
           NEW i \in 1..Len(rows), NEW n \in 1..ghost.plans[i].count,
           GhostRowAgreesWithWordExecution(ghost,words,i,Canonical,HistoryDecode)
    PROVE LET w == WordRow(words,i)
              p == ghost.plans[i]
              fails == RenderedAssignmentFailsAt(ghost,Len(rows),i,n)
          IN /\ (w.guards[n]= <<FALSE>> <=> fails)
             /\ (fails =>
                  /\ w.terms[n]= <<>>
                  /\ RenderedAssignmentFailure(rows,before,ghost,i,n).payload =
                      <<"integerOverflow","addition",
                        <<HistoryDecode(w.terms[p.left[n]][1]),HistoryDecode(w.terms[p.right[n]][1])>>>>)
PROOF
<1>. DEFINE operands == RejectedWordOperands(ghost,words,i,n,HistoryDecode)
<1>guard. WordGuardAt(ghost,words,i,n)
    BY ONLY GhostRowAgreesWithWordExecution(ghost,words,i,Canonical,HistoryDecode),
        (n \in 1..ghost.plans[i].count),SMT DEF GhostRowAgreesWithWordExecution,WordGuardAt
<1>reached. WordRow(words,i).guards[n]= <<FALSE>> =>
                   WordBlockLive(words,ghost.plans,i) /\ WordNodeLive(WordRow(words,i).guards,n)
    BY ONLY <1>guard,SMT DEF WordGuardAt
<1>children. RejectedWordChildren(ghost,words,i,n,operands)
    BY ONLY <1>reached,GhostRowAgreesWithWordExecution(ghost,words,i,Canonical,HistoryDecode),
        (n \in 1..ghost.plans[i].count),SMT
        DEF operands,RejectedWordChildren,RejectedWordOperands,GhostRowAgreesWithWordExecution
<1>cell. CertifiedRejectedWordCell(rows,before,ghost,words,i,n,operands)
    BY ONLY (i \in 1..Len(rows)),(n \in 1..ghost.plans[i].count),<1>guard,<1>children,
        RejectedWordCellSelectsTheCertifiedAdditionFailure
<1>. QED BY ONLY <1>cell,<1>reached,SMT DEF operands,CertifiedRejectedWordCell,RejectedWordOperands,WordRow

====
