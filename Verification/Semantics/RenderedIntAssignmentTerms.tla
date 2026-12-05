---- MODULE RenderedIntAssignmentTerms ----
EXTENDS PhysicalIntAssignmentRhsRule

\* Values come from the emitted pure TLA terms, before their guards are applied.
RenderedRhsTerms(plan, before, completed, starts, terms) ==
    /\ plan.count \in Nat \ {0}
    /\ starts[plan.count] = 1
    /\ \A index \in 1..plan.count :
        /\ terms[index] \in Int
        /\ starts[index] \in 1..index
        /\ CASE plan.kinds[index] = "literal" ->
                   /\ starts[index] = index
                   /\ terms[index] = plan.literals[index]
                [] plan.kinds[index] = "read" ->
                   /\ starts[index] = index
                   /\ terms[index] = PhysicalRhsBindings(plan, before, completed)[index]
                [] plan.kinds[index] = "add" ->
                   LET lhs == plan.left[index]
                       rhs == plan.right[index]
                   IN /\ lhs \in 1..(index - 1)
                      /\ rhs = index - 1
                      /\ starts[index] = starts[lhs]
                      /\ starts[rhs] = lhs + 1
                      /\ terms[index] = terms[lhs] + terms[rhs]
                [] OTHER -> FALSE

RenderedRhsLeavesAreTyped(plan, terms) ==
    \A node \in 1..plan.count : plan.kinds[node] # "add" => InRange(terms[node])

TermsInRange(terms, start, end) == \A node \in start..end : InRange(terms[node])

FirstOutOfRangeTerm(terms, start, end, node) ==
    /\ node \in start..end
    /\ TermsInRange(terms, start, node - 1)
    /\ ~InRange(terms[node])

RenderedTermOverflow(plan, terms, node) ==
    GeneratedOverflow(terms[plan.left[node]], terms[plan.right[node]])

THEOREM PhysicalTreeTermsDetermineTheFirstReachedSubexpression ==
    ASSUME NEW plan, NEW before, NEW completed, NEW starts, NEW terms, NEW history,
           RenderedRhsTerms(plan, before, completed, starts, terms), RenderedRhsLeavesAreTyped(plan, terms),
           PhysicalAssignmentRhsHistory(plan, before, completed, history)
    PROVE /\ (TermsInRange(terms, 1, plan.count) => history[plan.count] = Success(terms[plan.count]))
          /\ \A bad \in 1..plan.count : FirstOutOfRangeTerm(terms, 1, plan.count, bad) =>
                 /\ plan.kinds[bad] = "add"
                 /\ history[plan.count] = RenderedTermOverflow(plan, terms, bad)
PROOF
<1>. DEFINE meaning(index) ==
        index > 0 =>
          /\ (TermsInRange(terms, starts[index], index) => history[index] = Success(terms[index]))
          /\ \A bad \in starts[index]..index :
                FirstOutOfRangeTerm(terms, starts[index], index, bad) =>
                  /\ plan.kinds[bad] = "add"
                  /\ history[index] = RenderedTermOverflow(plan, terms, bad)
<1>count. plan.count \in Nat \ {0}
    BY ONLY RenderedRhsTerms(plan, before, completed, starts, terms) DEF RenderedRhsTerms
<1>zero. meaning(0) BY SMT DEF meaning
<1>step. ASSUME NEW index \in 1..plan.count, \A earlier \in 0..(index - 1) : meaning(earlier)
         PROVE meaning(index)
    <2>. DEFINE lhs == plan.left[index]
                rhs == plan.right[index]
                start == starts[index]
                operandsFit == InRange(terms[lhs]) /\ InRange(terms[rhs])
    <2>node. history[index] =
        GeneratedNode(index, plan.kinds, plan.literals, PhysicalRhsReadIndices(plan),
           plan.left, plan.right, PhysicalRhsBindings(plan, before, completed), history)
        BY (index \in 1..plan.count), PhysicalAssignmentRhsHistory(plan, before, completed, history), SMT
            DEF PhysicalAssignmentRhsHistory, GeneratedExpressionHistory
    <2>leaf. CASE plan.kinds[index] # "add"
        <3>facts. /\ plan.kinds[index] \in {"literal", "read"}
                  /\ start = index /\ InRange(terms[index])
                  /\ terms[index] = (IF plan.kinds[index] = "literal"
                                      THEN plan.literals[index]
                                      ELSE PhysicalRhsBindings(plan, before, completed)[index])
            BY <2>leaf, (index \in 1..plan.count), SMT DEF RenderedRhsTerms, RenderedRhsLeavesAreTyped, start
        <3>. QED BY <3>facts, <2>node, SMT
            DEF meaning, GeneratedNode, PhysicalRhsReadIndices, FirstOutOfRangeTerm
    <2>add. CASE plan.kinds[index] = "add"
        <3>parts. /\ lhs \in 1..(index - 1) /\ rhs = index - 1
                  /\ start = starts[lhs] /\ starts[rhs] = lhs + 1
                  /\ starts[lhs] \in 1..lhs /\ starts[rhs] \in 1..rhs
                  /\ terms[lhs] \in Int /\ terms[rhs] \in Int
                  /\ terms[index] = terms[lhs] + terms[rhs]
            BY <2>add, (index \in 1..plan.count), SMT DEF RenderedRhsTerms, lhs, rhs, start
        <3>children. /\ meaning(lhs) /\ meaning(rhs)
                     /\ history[index] = GeneratedCombine(history[lhs], history[rhs])
            BY <2>add, <2>node, <3>parts, (\A earlier \in 0..(index - 1) : meaning(earlier)), SMT
                DEF GeneratedNode, lhs, rhs
        <3>fits. TermsInRange(terms, start, index) => history[index] = Success(terms[index])
            BY <3>parts, <3>children, GeneratedAddGuardMatchesSource, SMT
                DEF meaning, start, TermsInRange, operandsFit, GeneratedCombine, GeneratedAdd, Success
        <3>fails. \A bad \in start..index : FirstOutOfRangeTerm(terms, start, index, bad) =>
                    /\ plan.kinds[bad] = "add"
                    /\ history[index] = RenderedTermOverflow(plan, terms, bad)
            <4>. SUFFICES ASSUME NEW bad \in start..index, FirstOutOfRangeTerm(terms, start, index, bad)
                PROVE /\ plan.kinds[bad] = "add" /\ history[index] = RenderedTermOverflow(plan, terms, bad)
                OBVIOUS
            <4>left. CASE bad <= lhs
                BY <4>left, <3>parts, <3>children, FirstOutOfRangeTerm(terms, start, index, bad), SMT
                    DEF FirstOutOfRangeTerm, meaning, RenderedTermOverflow, GeneratedCombine, GeneratedOverflow
            <4>right. CASE lhs < bad /\ bad <= rhs
                BY <4>right, <3>parts, <3>children, FirstOutOfRangeTerm(terms, start, index, bad), SMT
                    DEF FirstOutOfRangeTerm, TermsInRange, meaning, RenderedTermOverflow,
                        GeneratedCombine, GeneratedOverflow, Success
            <4>root. CASE bad = index
                BY <4>root, <3>parts, <3>children, <2>add, FirstOutOfRangeTerm(terms, start, index, bad),
                    GeneratedAddGuardMatchesSource, SMT DEF FirstOutOfRangeTerm, TermsInRange, meaning,
                    RenderedTermOverflow, GeneratedCombine, GeneratedAdd, Success
            <4>partition. bad <= lhs \/ (lhs < bad /\ bad <= rhs) \/ bad = index
                <5>index. index \in Nat
                    BY ONLY <1>count, (index \in 1..plan.count), SMT
                <5>rhs. rhs = index - 1
                    BY ONLY <3>parts
                <5>lhs. lhs \in Int
                    BY ONLY <5>index, <3>parts, SMT
                <5>start. start \in Int
                    BY ONLY <5>lhs, <3>parts, SMT
                <5>bad. bad \in Int /\ bad <= index
                    BY ONLY <5>start, <5>index, (bad \in start..index), SMT
                <5>. QED BY ONLY <5>index, <5>rhs, <5>lhs, <5>bad, SMT
            <4>. QED BY ONLY <4>left, <4>right, <4>root, <4>partition, PTL
        <3>. QED BY <3>fits, <3>fails, SMT DEF meaning, start
    <2>. QED BY <2>leaf, <2>add, SMT
<1>. HIDE DEF meaning
<1>all. \A index \in 0..plan.count : meaning(index)
    BY <1>count, <1>zero, <1>step, FiniteIndexedPrefixProperty, Isa
<1>. QED BY <1>count, <1>all, SMT DEF meaning, RenderedRhsTerms

RenderedRhsGuards(plan, terms, guards) ==
    \A node \in 1..plan.count :
        guards[node] =
            IF plan.kinds[node] = "add"
            THEN GeneratedAddDefined(terms[plan.left[node]], terms[plan.right[node]])
            ELSE TRUE

EveryRenderedGuardPasses(guards, end) == \A node \in 1..end : guards[node]

THEOREM RenderedGuardPrefixesSelectExactlyTheFirstOutOfRangeTerm ==
    ASSUME NEW plan, NEW before, NEW completed, NEW starts, NEW terms, NEW guards,
           RenderedRhsTerms(plan, before, completed, starts, terms), RenderedRhsLeavesAreTyped(plan, terms),
           RenderedRhsGuards(plan, terms, guards)
    PROVE \A index \in 0..plan.count :
                EveryRenderedGuardPasses(guards, index) <=> TermsInRange(terms, 1, index)
PROOF
<1>. DEFINE holds(index) == EveryRenderedGuardPasses(guards, index) <=> TermsInRange(terms, 1, index)
<1>count. plan.count \in Nat
    BY SMT DEF RenderedRhsTerms
<1>zero. holds(0)
    BY SMT DEF holds, EveryRenderedGuardPasses, TermsInRange
<1>next. ASSUME NEW index \in 1..plan.count, \A earlier \in 0..(index - 1) : holds(earlier)
         PROVE holds(index)
    <2>prior. holds(index - 1)
        BY (index \in 1..plan.count), (\A earlier \in 0..(index - 1) : holds(earlier)), SMT
    <2>node. TermsInRange(terms, 1, index - 1) => (guards[index] <=> InRange(terms[index]))
        <3>. SUFFICES ASSUME TermsInRange(terms, 1, index - 1)
                     PROVE guards[index] <=> InRange(terms[index])
            OBVIOUS
        <3>add. CASE plan.kinds[index] = "add"
            <4>. DEFINE lhs == plan.left[index]
                        rhs == plan.right[index]
            <4>operands. /\ lhs \in 1..(index - 1) /\ rhs \in 1..(index - 1)
                         /\ terms[index] = terms[lhs] + terms[rhs]
                         /\ terms[lhs] \in Int /\ terms[rhs] \in Int
                BY <3>add, (index \in 1..plan.count), SMT DEF lhs, rhs, RenderedRhsTerms
            <4>range. InRange(terms[lhs]) /\ InRange(terms[rhs])
                BY <4>operands, TermsInRange(terms, 1, index - 1), SMT DEF TermsInRange
            <4>. QED BY <3>add, <4>operands, <4>range, (index \in 1..plan.count),
                GeneratedAddGuardMatchesSource, SMT DEF lhs, rhs, RenderedRhsGuards
        <3>leaf. CASE plan.kinds[index] # "add"
            BY <3>leaf, (index \in 1..plan.count), SMT DEF RenderedRhsTerms, RenderedRhsLeavesAreTyped, RenderedRhsGuards
        <3>. QED BY <3>add, <3>leaf, SMT
    <2>. QED BY <2>prior, <2>node, (index \in 1..plan.count), SMT
        DEF holds, EveryRenderedGuardPasses, TermsInRange
<1>. HIDE DEF holds
<1>all. \A index \in 0..plan.count : holds(index)
    BY <1>count, <1>zero, <1>next, FiniteIndexedPrefixProperty, Isa
<1>. QED BY <1>all DEF holds

FirstRejectedRenderedGuard(guards, count, node) ==
    /\ node \in 1..count
    /\ EveryRenderedGuardPasses(guards, node - 1)
    /\ ~guards[node]

THEOREM RenderedReachedRhsHasCertifiedObservation ==
    ASSUME NEW rows, SupportedAssignmentList(rows), NEW ordinal \in 1..Len(rows),
           NEW physical, PhysicalAssignmentReadsMatchRoutes(rows, ordinal, physical),
           NEW before \in AssignmentBindings, NEW completed \in Seq(AssignmentIntValues),
           Len(completed) = ordinal - 1, NEW terms, NEW starts, NEW guards,
           RenderedRhsTerms(physical, before, completed, starts, terms),
           RenderedRhsGuards(physical, terms, guards)
    PROVE LET result == SourceAssignmentRHS(rows[ordinal], CompletedAssignmentBindings(before, rows, completed))
          IN /\ (EveryRenderedGuardPasses(guards, physical.count) => result = Success(terms[physical.count]))
             /\ \A node \in 1..physical.count : FirstRejectedRenderedGuard(guards, physical.count, node) =>
                   /\ physical.kinds[node] = "add"
                   /\ result = RenderedTermOverflow(physical, terms, node)
PROOF
<1>. DEFINE row == rows[ordinal]
            bindings == CompletedAssignmentBindings(before, rows, completed)
            plan == AssignmentRhsPlan(row)
            outcome == SourceAssignmentRHS(row, bindings)
<1>types. /\ AssignmentRhsCertificate(row) /\ bindings \in AssignmentBindings
          /\ physical.count = plan.count /\ physical.count \in Nat \ {0}
    BY SupportedAssignmentList(rows), (ordinal \in 1..Len(rows)), (Len(completed) = ordinal - 1),
        (before \in AssignmentBindings), (completed \in Seq(AssignmentIntValues)),
        AssignmentPrefixMaterializationIsTyped, SMT DEF SupportedAssignmentList, row, bindings, plan,
            PhysicalAssignmentReadsMatchRoutes, PhysicalAssignmentOperandsMatch, RenderedRhsTerms
<1>expression. /\ PartialExpressionPlan(plan.count, plan.kinds, plan.literals, plan.reads,
                              plan.left, plan.right, Keys, bindings)
                /\ \E replay : GeneratedAssignmentRhsHistory(row, bindings, replay)
    BY <1>types, LiteralReadAddCertificateSuppliesExpressionParent, SMT
        DEF AssignmentRhsPlan, AssignmentRhsCertificate, GeneratedAssignmentRhsHistory,
            AssignmentBindings, AssignmentIntValues, plan
<1>leaves. RenderedRhsLeavesAreTyped(physical, terms)
    <2>. SUFFICES ASSUME NEW node \in 1..physical.count, physical.kinds[node] # "add"
        PROVE InRange(terms[node])
        BY SMT DEF RenderedRhsLeavesAreTyped
    <2>same. /\ physical.kinds[node] = plan.kinds[node]
              /\ (plan.kinds[node] = "literal" => physical.literals[node] = plan.literals[node])
              /\ (plan.kinds[node] = "read" =>
                    /\ plan.reads[node] \in Keys
                    /\ physical.reads[node] = DirectCopyRoutes(Keys, rows)[ordinal - 1][plan.reads[node]])
        BY <1>types, (node \in 1..physical.count), SMT DEF PhysicalAssignmentReadsMatchRoutes,
            PhysicalAssignmentOperandsMatch, row, plan
    <2>literal. CASE physical.kinds[node] = "literal"
        BY <2>literal, <2>same, <1>types, <1>expression, (node \in 1..physical.count), SMT
            DEF PartialExpressionPlan, ExpressionPlan, InRange, RenderedRhsTerms
    <2>read. CASE physical.kinds[node] = "read"
        <3>bound. terms[node] = bindings[plan.reads[node]]
            BY <2>read, <2>same, (node \in 1..physical.count), (Len(completed) = ordinal - 1), SMT
                DEF RenderedRhsTerms, PhysicalRhsBindings, bindings, CompletedAssignmentBindings, CopyMaterializedState
        <3>. QED BY <2>same, <2>read, <3>bound, <1>types, SMT DEF AssignmentBindings, AssignmentIntValues, InRange
    <2>. QED BY <2>literal, <2>read, (physical.kinds[node] # "add"), (node \in 1..physical.count), SMT
        DEF RenderedRhsTerms
<1>chosen. PICK replay : PhysicalAssignmentRhsHistory(physical, before, completed, replay)
    BY <1>types, <1>expression, (ordinal \in 1..Len(rows)), (Len(completed) = ordinal - 1),
        PhysicalAssignmentHistoryMatchesTheCertifiedRhs, SMT DEF row, bindings
<1>meaning. replay[physical.count] = outcome
    BY <1>chosen, (ordinal \in 1..Len(rows)), (Len(completed) = ordinal - 1),
        PhysicalAssignmentRhsHasCertifiedOutcome, SMT DEF row, bindings, outcome
<1>ranges. \A node \in 0..physical.count :
                   EveryRenderedGuardPasses(guards, node) <=> TermsInRange(terms, 1, node)
    BY <1>leaves, RenderedGuardPrefixesSelectExactlyTheFirstOutOfRangeTerm
<1>fails. \A node \in 1..physical.count : FirstRejectedRenderedGuard(guards, physical.count, node) =>
                FirstOutOfRangeTerm(terms, 1, physical.count, node)
    BY <1>ranges, <1>types, SMT DEF FirstRejectedRenderedGuard, EveryRenderedGuardPasses, FirstOutOfRangeTerm, TermsInRange
<1>tree. /\ (TermsInRange(terms, 1, physical.count) => replay[physical.count] = Success(terms[physical.count]))
         /\ \A node \in 1..physical.count : FirstOutOfRangeTerm(terms, 1, physical.count, node) =>
                 /\ physical.kinds[node] = "add"
                 /\ replay[physical.count] = RenderedTermOverflow(physical, terms, node)
    BY ONLY <1>chosen, <1>leaves, RenderedRhsTerms(physical, before, completed, starts, terms),
        PhysicalTreeTermsDetermineTheFirstReachedSubexpression, SMT
<1>success. EveryRenderedGuardPasses(guards, physical.count) => outcome = Success(terms[physical.count])
    BY ONLY <1>types, <1>ranges, <1>tree, <1>meaning, SMT
<1>failure. \A node \in 1..physical.count : FirstRejectedRenderedGuard(guards, physical.count, node) =>
                /\ physical.kinds[node] = "add"
                /\ outcome = RenderedTermOverflow(physical, terms, node)
    <2>. SUFFICES ASSUME NEW node \in 1..physical.count,
                         FirstRejectedRenderedGuard(guards, physical.count, node)
                 PROVE /\ physical.kinds[node] = "add"
                       /\ outcome = RenderedTermOverflow(physical, terms, node)
        OBVIOUS
    <2>bad. FirstOutOfRangeTerm(terms, 1, physical.count, node)
        BY ONLY (node \in 1..physical.count), FirstRejectedRenderedGuard(guards, physical.count, node),
            <1>fails, SMT
    <2>observed. /\ physical.kinds[node] = "add"
                 /\ replay[physical.count] = RenderedTermOverflow(physical, terms, node)
        BY ONLY (node \in 1..physical.count), <2>bad, <1>tree, SMT
    <2>. QED BY ONLY <2>observed, <1>meaning, SMT
<1>. QED BY ONLY <1>success, <1>failure DEF outcome, row, bindings

\* Geometry comes from the inspected physical postorder plan. No value or
\* guard from an unexecuted physical node is used to construct this table.
RenderedGhostGeometry(plan, starts) ==
    /\ plan.count \in Nat \ {0}
    /\ starts[plan.count]=1
    /\ \A n \in 1..plan.count :
           /\ starts[n] \in 1..n
           /\ plan.kinds[n] \in {"literal","read","add"}
           /\ (plan.kinds[n]#"add" => starts[n]=n)
           /\ (plan.kinds[n]="add" =>
                  /\ plan.left[n] \in 1..(n-1)
                  /\ plan.right[n]=n-1
                  /\ starts[n]=starts[plan.left[n]]
                  /\ starts[plan.right[n]]=plan.left[n]+1)

RenderedGhostNodeValue(plan,before,completed,prefix,n) ==
    CASE plan.kinds[n]="literal" -> plan.literals[n]
      [] plan.kinds[n]="read" -> PhysicalRhsBindings(plan,before,completed)[n]
      [] OTHER -> prefix[plan.left[n]]+prefix[plan.right[n]]

RenderedGhostNodeSteps(plan,before,completed) ==
    [n \in 1..plan.count |-> [prefix \in [1..(n-1) -> Int] |->
         RenderedGhostNodeValue(plan,before,completed,prefix,n)]]

RenderedGhostTerms(plan,before,completed) ==
    CHOOSE terms \in [1..plan.count -> Int] :
        IndexedHistory(RenderedGhostNodeSteps(plan,before,completed),terms,plan.count)

RenderedGhostGuards(plan,terms) ==
    [n \in 1..plan.count |->
        IF plan.kinds[n]="add" THEN GeneratedAddDefined(terms[plan.left[n]],terms[plan.right[n]])
        ELSE TRUE]

THEOREM PhysicalPlanConstructsItsTotalGhostTerms ==
    ASSUME NEW plan, NEW starts, NEW before, NEW completed,
           RenderedGhostGeometry(plan,starts),
           \A n \in 1..plan.count :
               /\ (plan.kinds[n]="literal" => plan.literals[n] \in Int)
               /\ (plan.kinds[n]="read" =>
                       PhysicalRhsBindings(plan,before,completed)[n] \in Int)
    PROVE LET ghost == RenderedGhostTerms(plan,before,completed)
          IN /\ RenderedRhsTerms(plan,before,completed,starts,ghost)
             /\ RenderedRhsGuards(plan,ghost,RenderedGhostGuards(plan,ghost))
PROOF
<1>. DEFINE g == RenderedGhostTerms(plan,before,completed)
            steps == RenderedGhostNodeSteps(plan,before,completed)
<1>shape. plan.count \in Nat
    BY ONLY RenderedGhostGeometry(plan,starts) DEF RenderedGhostGeometry
<1>inputs. \A n \in 1..plan.count :
    /\ (plan.kinds[n]="literal" => plan.literals[n] \in Int)
    /\ (plan.kinds[n]="read" => PhysicalRhsBindings(plan,before,completed)[n] \in Int)
    OBVIOUS
<1>steps. \A n \in 1..plan.count : steps[n] \in [[1..(n-1) -> Int] -> Int]
    <2>. TAKE n \in 1..plan.count
    <2>geometry. /\ plan.kinds[n] \in {"literal","read","add"}
                 /\ (plan.kinds[n]="add" =>
                     plan.left[n] \in 1..(n-1) /\ plan.right[n] \in 1..(n-1))
        BY ONLY (n \in 1..plan.count),RenderedGhostGeometry(plan,starts),SMT DEF RenderedGhostGeometry
    <2>values. \A prefix \in [1..(n-1) -> Int] :
                RenderedGhostNodeValue(plan,before,completed,prefix,n) \in Int
        BY ONLY (n \in 1..plan.count),<2>geometry,<1>inputs,SMT DEF RenderedGhostNodeValue
    <2>. QED BY ONLY (n \in 1..plan.count),<2>values,IsaM("auto") DEF steps,RenderedGhostNodeSteps
<1>exists. \E terms \in [1..plan.count -> Int] : IndexedHistory(steps,terms,plan.count)
    BY ONLY <1>shape,<1>steps,FiniteIndexedHistoryExists
<1>history. /\ g \in [1..plan.count -> Int]
             /\ IndexedHistory(steps,g,plan.count)
    <2>. DEFINE H(terms) == IndexedHistory(steps,terms,plan.count)
                Domain == [1..plan.count -> Int]
    <2>witness. \E terms \in Domain : H(terms)
        BY ONLY <1>exists DEF H,Domain
    <2>chosen. LET witness == CHOOSE terms \in Domain : H(terms)
               IN witness \in Domain /\ H(witness)
        BY ONLY <2>witness,SMT,Zenon
    <2>same. g = (CHOOSE terms \in Domain : H(terms))
        BY ONLY DEF g,RenderedGhostTerms,steps,H,Domain
    <2>. QED BY ONLY <2>chosen,<2>same DEF H,Domain
<1>cells. \A n \in 1..plan.count :
               g[n] = RenderedGhostNodeValue(plan,before,completed,g,n)
    <2>. TAKE n \in 1..plan.count
    <2>. DEFINE prefix == HistoryPrefix(g,n-1)
    <2>typed. prefix \in [1..(n-1) -> Int]
        <3>indices. 1..(n-1) \subseteq 1..plan.count
            BY ONLY <1>shape,(n \in 1..plan.count),SMT
        <3>values. \A k \in 1..(n-1) : g[k] \in Int
            BY ONLY <3>indices,<1>history,SMT
        <3>. QED BY ONLY <3>values,SMT DEF prefix,HistoryPrefix
    <2>at. g[n] = steps[n][prefix]
        BY ONLY (n \in 1..plan.count),<1>history,SMT DEF IndexedHistory,prefix
    <2>body. steps[n][prefix] = RenderedGhostNodeValue(plan,before,completed,prefix,n)
        BY ONLY <2>typed,(n \in 1..plan.count),SMT DEF steps,RenderedGhostNodeSteps
    <2>same. RenderedGhostNodeValue(plan,before,completed,prefix,n) =
             RenderedGhostNodeValue(plan,before,completed,g,n)
        BY ONLY (n \in 1..plan.count),RenderedGhostGeometry(plan,starts),SMT
           DEF RenderedGhostGeometry,RenderedGhostNodeValue,HistoryPrefix,prefix
    <2>. QED BY ONLY <2>at,<2>body,<2>same
<1>terms. RenderedRhsTerms(plan,before,completed,starts,g)
    BY ONLY <1>history,<1>cells,RenderedGhostGeometry(plan,starts),SMT
       DEF RenderedGhostGeometry,RenderedRhsTerms,RenderedGhostNodeValue
<1>guards. RenderedRhsGuards(plan,g,RenderedGhostGuards(plan,g))
    BY ONLY SMT DEF RenderedRhsGuards,RenderedGhostGuards
<1>. QED BY ONLY <1>terms,<1>guards DEF g

\* Runtime observations are option tuples. Reaching a rejecting guard
\* exposes its Boolean result and the two already reached operands. Its
\* destination word, and all later destination words, remain absent.
WordNodeLive(observedGuards,n) == \A j \in 1..(n-1) : observedGuards[j]= <<TRUE>>

WordAddRefinesSignedArithmetic(Canonical, Decode(_), Add(_,_), CanAdd(_,_)) ==
    /\ \A w \in Canonical : InRange(Decode(w))
    /\ \A a,b \in Canonical :
          /\ (CanAdd(a,b) <=> InRange(Decode(a)+Decode(b)))
          /\ (CanAdd(a,b) =>
                /\ Add(a,b) \in Canonical
                /\ Decode(Add(a,b))=Decode(a)+Decode(b))

ObservedWordRhs(plan,observed,leaves,Add(_,_),CanAdd(_,_)) ==
    \A n \in 1..plan.count :
        IF WordNodeLive(observed.guards,n)
        THEN IF plan.kinds[n]="add"
             THEN LET a == observed.terms[plan.left[n]][1]
                      b == observed.terms[plan.right[n]][1]
                  IN /\ observed.guards[n]= <<CanAdd(a,b)>>
                     /\ observed.terms[n]= IF CanAdd(a,b) THEN <<Add(a,b)>> ELSE <<>>
             ELSE /\ observed.guards[n]= <<TRUE>>
                  /\ observed.terms[n]= <<leaves[n]>>
        ELSE /\ observed.guards[n]= <<>>
             /\ observed.terms[n]= <<>>

THEOREM ReachedWordsRefineTheGhostTermsAndFirstGuard ==
    ASSUME NEW plan, NEW before, NEW completed, NEW starts, NEW terms, NEW guards,
           RenderedRhsTerms(plan,before,completed,starts,terms),
           RenderedRhsGuards(plan,terms,guards),
           NEW observed, NEW leaves, NEW Canonical, NEW Decode(_), NEW Add(_,_), NEW CanAdd(_,_),
           WordAddRefinesSignedArithmetic(Canonical,Decode,Add,CanAdd),
           ObservedWordRhs(plan,observed,leaves,Add,CanAdd),
           \A n \in 1..plan.count : plan.kinds[n]#"add" /\ WordNodeLive(observed.guards,n) =>
                 leaves[n] \in Canonical /\ Decode(leaves[n])=terms[n]
    PROVE \A n \in 1..plan.count :
          /\ (WordNodeLive(observed.guards,n) <=> EveryRenderedGuardPasses(guards,n-1))
          /\ (WordNodeLive(observed.guards,n) =>
               /\ observed.guards[n]= <<guards[n]>>
               /\ IF guards[n]
                  THEN /\ observed.terms[n] # <<>>
                       /\ observed.terms[n][1] \in Canonical
                       /\ Decode(observed.terms[n][1])=terms[n]
                  ELSE /\ observed.terms[n]= <<>>
                       /\ plan.kinds[n]="add"
                       /\ Decode(observed.terms[plan.left[n]][1])=terms[plan.left[n]]
                       /\ Decode(observed.terms[plan.right[n]][1])=terms[plan.right[n]])
          /\ (~WordNodeLive(observed.guards,n) =>
                 observed.guards[n]= <<>> /\ observed.terms[n]= <<>>)
PROOF
<1>. DEFINE Live(n) == WordNodeLive(observed.guards,n)
            GhostLive(n) == EveryRenderedGuardPasses(guards,n-1)
            Cell(n) == /\ observed.terms[n] # <<>>
                       /\ observed.terms[n][1] \in Canonical
                       /\ Decode(observed.terms[n][1])=terms[n]
            P(n) == n=0 \/
                     /\ (Live(n) <=> GhostLive(n))
                     /\ (Live(n) => observed.guards[n]= <<guards[n]>>
                                    /\ IF guards[n] THEN Cell(n)
                                       ELSE /\ observed.terms[n]= <<>>
                                            /\ plan.kinds[n]="add"
                                            /\ Decode(observed.terms[plan.left[n]][1])=terms[plan.left[n]]
                                            /\ Decode(observed.terms[plan.right[n]][1])=terms[plan.right[n]])
                     /\ (~Live(n) => observed.guards[n]= <<>> /\ observed.terms[n]= <<>>)
<1>count. plan.count \in Nat
    BY ONLY RenderedRhsTerms(plan,before,completed,starts,terms) DEF RenderedRhsTerms
<1>base. P(0) BY ONLY SMT DEF P
<1>step. ASSUME NEW n \in 1..plan.count, \A k \in 0..(n-1) : P(k) PROVE P(n)
    <2>prefix. Live(n) <=> GhostLive(n)
        <3>physical. ASSUME Live(n) PROVE GhostLive(n)
            <4>. TAKE k \in 1..(n-1)
            <4>earlier. Live(k) /\ observed.guards[k]= <<TRUE>>
                BY ONLY (k \in 1..(n-1)),Live(n),SMT DEF Live,WordNodeLive
            <4>. QED BY ONLY <4>earlier,(k \in 1..(n-1)),(\A k \in 0..(n-1) : P(k)),SMT DEF P,GhostLive,EveryRenderedGuardPasses
        <3>ghost. ASSUME GhostLive(n) PROVE Live(n)
            <4>. TAKE k \in 1..(n-1)
            <4>earlier. GhostLive(k) /\ guards[k]
                BY ONLY (k \in 1..(n-1)),GhostLive(n),SMT DEF GhostLive,EveryRenderedGuardPasses
            <4>. QED BY ONLY <4>earlier,(k \in 1..(n-1)),(\A k \in 0..(n-1) : P(k)),SMT DEF P,Live,WordNodeLive
        <3>. QED BY ONLY <3>physical,<3>ghost,PTL
    <2>stop. CASE ~Live(n)
        BY ONLY <2>stop,<2>prefix,(n \in 1..plan.count),ObservedWordRhs(plan,observed,leaves,Add,CanAdd),SMT
            DEF P,Live,ObservedWordRhs
    <2>leaf. CASE Live(n) /\ plan.kinds[n]#"add"
        BY ONLY <2>leaf,<2>prefix,(n \in 1..plan.count),RenderedRhsGuards(plan,terms,guards),
            ObservedWordRhs(plan,observed,leaves,Add,CanAdd),
            (\A n \in 1..plan.count : plan.kinds[n]#"add" /\ WordNodeLive(observed.guards,n) =>
                 leaves[n] \in Canonical /\ Decode(leaves[n])=terms[n]),SMT
            DEF P,Cell,Live,RenderedRhsGuards,ObservedWordRhs
    <2>add. CASE Live(n) /\ plan.kinds[n]="add"
        <3>. DEFINE l == plan.left[n]
                    r == plan.right[n]
                    a == observed.terms[l][1]
                    b == observed.terms[r][1]
        <3>geometry. /\ l \in 1..(n-1) /\ r \in 1..(n-1)
                      /\ terms[n]=terms[l]+terms[r]
            BY ONLY <2>add,(n \in 1..plan.count),RenderedRhsTerms(plan,before,completed,starts,terms),SMT
                DEF l,r,RenderedRhsTerms
        <3>children. Cell(l) /\ Cell(r)
            BY ONLY <2>add,<2>prefix,<3>geometry,(\A k \in 0..(n-1) : P(k)),SMT
                DEF P,Live,WordNodeLive,GhostLive,EveryRenderedGuardPasses
        <3>guard. CanAdd(a,b)=guards[n]
            BY ONLY <2>add,<3>children,(n \in 1..plan.count),RenderedRhsGuards(plan,terms,guards),
                WordAddRefinesSignedArithmetic(Canonical,Decode,Add,CanAdd),GeneratedAddGuardMatchesSource,SMT
                DEF Cell,a,b,l,r,RenderedRhsGuards,WordAddRefinesSignedArithmetic,InRange
        <3>word. /\ observed.guards[n]= <<CanAdd(a,b)>>
                 /\ observed.terms[n]= IF CanAdd(a,b) THEN <<Add(a,b)>> ELSE <<>>
            BY ONLY <2>add,(n \in 1..plan.count),ObservedWordRhs(plan,observed,leaves,Add,CanAdd),SMT
                DEF Live,ObservedWordRhs,l,r,a,b
        <3>. QED BY ONLY <2>add,<2>prefix,<3>geometry,<3>children,<3>guard,<3>word,
            WordAddRefinesSignedArithmetic(Canonical,Decode,Add,CanAdd),SMT
            DEF WordAddRefinesSignedArithmetic,P,Cell,l,r,a,b
    <2>. QED BY ONLY <2>stop,<2>leaf,<2>add,SMT
<1>all. \A n \in 0..plan.count : P(n)
    BY ONLY <1>count,<1>base,<1>step,FiniteIndexedPrefixProperty
<1>. QED BY ONLY <1>all,SMT DEF P,Live,GhostLive,Cell

====
