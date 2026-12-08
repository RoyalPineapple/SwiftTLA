---------------------- MODULE ExpressionOutcomePreservation ----------------------
EXTENDS Integers, SequenceTheorems, InitializationComposition
BoolTree == INSTANCE BooleanTreeOutcomeComposition

\* A query identifies an expression occurrence and its calling environment. Meaning and Needs depend only on authored input.
CONSTANTS Programs, Compile(_, _), Queries(_), Family(_, _), Needs(_, _),
          Rank(_, _), Meaning(_, _), Observed(_, _, _)

ExpressionBackends == {"ir","swift","configuredTLA"}
ExpressionFamilies == {"value", "binding", "conversion", "boolean", "arithmetic",
               "comparison", "set", "quantifier", "choice", "sequence",
               "record", "function", "case", "let", "fold", "transition",
               "call", "recursion", "checkingContext"}

\* Meaning/Observed expose the same observation vocabulary: mathematical
\* denotation (possible values and specified choice policy), reached errors
\* with sites, payloads and any observable order, environment effects and
\* termination/divergence. Report execution capabilities separately against
\* each mode's specification; a limit does not remove a mathematical value.
\* The binding instance must use independently decoded actual expressions.
PreservesExpressionAt(p,packet,side,q) == Observed(packet,side,q) = Meaning(p,q)

\* Demand-sensitive strict subqueries. A false left child needs no right
\* outcome. A call's subquery includes its new lexical environment. Use
\* finite derivations for terminating runs; use the separate semantic route
\* below wherever a finite natural rank does not justify the query.
CONSTANTS RankedQueries(_), OtherQueries(_)
AcceptedExpressionsCovered ==
    /\ \A p \in Programs : \E packet : Compile(p,packet)
    /\ \A p \in Programs :
         /\ Queries(p) = RankedQueries(p) \cup OtherQueries(p)
         /\ \A q \in Queries(p) : Family(p,q) \in ExpressionFamilies
         /\ \A q \in RankedQueries(p) :
              /\ Rank(p,q) \in Nat
              /\ Needs(p,q) \subseteq Queries(p)
              /\ \A child \in Needs(p,q) \cap RankedQueries(p) :
                     Rank(p,child) < Rank(p,q)

\* Implicit conversions contribute child queries at the occurrence where the compiler inserts them.
ConstructorPreservesReachedOutcomes(family) ==
    \A p \in Programs : \A packet : Compile(p,packet) =>
      \A side \in ExpressionBackends : \A q \in RankedQueries(p) :
         (Family(p,q) = family /\ (\A child \in Needs(p,q) : PreservesExpressionAt(p,packet,side,child)))
           => PreservesExpressionAt(p,packet,side,q)

\* A finite expression tree can denote an infinite domain. QueryRank orders evaluation dependencies.
UnrankedQueriesPreserveMeaning ==
    \A p \in Programs : \A packet : Compile(p,packet) =>
        \A side \in ExpressionBackends : \A q \in OtherQueries(p) : PreservesExpressionAt(p,packet,side,q)

RepeatedSequence(a,n) == [i \in 1..n |-> a]

THEOREM NoFiniteListMaterializesASequencingDomain ==
    ASSUME NEW carrier, NEW a \in carrier, NEW xs \in Seq(Seq(carrier))
    PROVE \E word \in Seq(carrier) : \A i \in DOMAIN xs : word # xs[i]
    PROOF
    <1>. DEFINE P(k) == \E n \in Nat : \A i \in 1..k : Len(xs[i]) < n
    <1>1. P(0) BY SMT DEF P
    <1>2. ASSUME NEW k \in 1..Len(xs), P(k-1)
          PROVE P(k)
        <2>1. PICK b \in Nat : \A i \in 1..(k-1) : Len(xs[i]) < b BY DEF P
        <2>. DEFINE next == b + Len(xs[k]) + 1
        <2>2. next \in Nat /\ \A i \in 1..k : Len(xs[i]) < next BY <2>1, SMT DEF next
        <2>. QED BY <2>2 DEF P
    <1>3. P(Len(xs)) BY <1>1,<1>2,FiniteIndexedPrefixProperty, SMT
    <1>4. PICK n \in Nat : \A i \in DOMAIN xs : Len(xs[i]) < n BY <1>3, SMT DEF P
    <1>5. RepeatedSequence(a,n) \in Seq(carrier) /\ Len(RepeatedSequence(a,n)) = n
        BY SMT DEF RepeatedSequence,Seq,Len
    <1>. QED BY <1>4,<1>5, SMT

THEOREM CheckingSequenceMembershipNeedsOnlyTheGivenSequence ==
    ASSUME NEW universe, NEW carrier \in SUBSET universe, NEW xs \in Seq(universe), NEW a \in universe
    PROVE Append(xs,a) \in Seq(carrier) <=> xs \in Seq(carrier) /\ a \in carrier
    BY SMT DEF Seq,Append

THEOREM RankedQueriesPreserveExpressionOutcomes ==
    ASSUME AcceptedExpressionsCovered, UnrankedQueriesPreserveMeaning,
           \A family \in ExpressionFamilies : ConstructorPreservesReachedOutcomes(family),
           NEW p \in Programs, NEW packet, Compile(p,packet),
           NEW side \in ExpressionBackends, NEW limit \in Nat
    PROVE \A q \in RankedQueries(p) : Rank(p,q) <= limit => PreservesExpressionAt(p,packet,side,q)
    PROOF
    <1> DEFINE P(i) == \A q \in RankedQueries(p) : Rank(p,q) = i => PreservesExpressionAt(p,packet,side,q)
    <1>1. P(0) BY SMT DEF P, AcceptedExpressionsCovered, ConstructorPreservesReachedOutcomes, UnrankedQueriesPreserveMeaning
    <1>2. \A i \in 1..limit : (\A prior \in 0..(i-1) : P(prior)) => P(i)
        BY SMT DEF P, AcceptedExpressionsCovered, ConstructorPreservesReachedOutcomes, UnrankedQueriesPreserveMeaning
    <1>3. \A i \in 0..limit : P(i) BY <1>1, <1>2, FiniteIndexedPrefixProperty
    <1> QED BY <1>3, SMT DEF P, AcceptedExpressionsCovered

ExpressionOutcomesPreserved ==
    \A p \in Programs :
        /\ \E packet : Compile(p,packet)
        /\ \A packet : Compile(p,packet) =>
              \A side \in ExpressionBackends : \A q \in Queries(p) : PreservesExpressionAt(p,packet,side,q)

THEOREM ConstructorRulesPreserveEveryAcceptedExpression ==
    ASSUME AcceptedExpressionsCovered, UnrankedQueriesPreserveMeaning,
           \A family \in ExpressionFamilies : ConstructorPreservesReachedOutcomes(family)
    PROVE ExpressionOutcomesPreserved
    BY RankedQueriesPreserveExpressionOutcomes, SMT DEF ExpressionOutcomesPreserved, AcceptedExpressionsCovered, UnrankedQueriesPreserveMeaning

\* First boolean constructor. Each observation is a possible evaluation
\* [kind,value,...,visits]; visits retains ordered occurrence identities.
\* For deterministic false OR a failed left child no right outcome, even
\* existence of one, is required. For true the actual returned outcome of
\* the RHS (including payload) survives. Entry state for the RHS must be
\* supplied from the left return if the accepted placement has effects.
AndAfterLeft(left, rights) ==
    IF left.kind # "value" THEN {left}
    ELSE IF left.value = FALSE THEN {left}
    ELSE {[r EXCEPT !.visits = left.visits \o r.visits] : r \in rights}

AndEvaluationOutcomes(lefts, RightAfter(_)) ==
    UNION {AndAfterLeft(l, RightAfter(l)) : l \in lefts}

THEOREM FalseConjunctionSuppressesRightVisitsAndErrors ==
    ASSUME NEW left, left.kind = "value", left.value = FALSE, NEW rights
    PROVE AndAfterLeft(left,rights) = {left}
    BY DEF AndAfterLeft

THEOREM ConjunctionNeedsOnlyReachedOperandAgreement ==
    ASSUME NEW ls, NEW gls, ls = gls, NEW SRight(_), NEW GRight(_),
           \A l \in ls : (l.kind = "value" /\ l.value = TRUE) => SRight(l) = GRight(l),
           \A l \in ls : l.kind = "value" => l.value \in BOOLEAN
    PROVE AndEvaluationOutcomes(ls,SRight) = AndEvaluationOutcomes(gls,GRight)
    BY SMT DEF AndEvaluationOutcomes, AndAfterLeft

ConjunctionReturnEquation(Whole, lefts, Right(_)) ==
    Whole = AndEvaluationOutcomes(lefts,Right)

THEOREM ActualConjunctionPreservesReachedChildResults ==
    ASSUME NEW authored, NEW actual, NEW ls, NEW gls, NEW SR(_), NEW GR(_),
           ConjunctionReturnEquation(authored,ls,SR), ConjunctionReturnEquation(actual,gls,GR),
           ls = gls, \A l \in ls : l.kind = "value" => l.value \in BOOLEAN,
           \A l \in ls : (l.kind = "value" /\ l.value = TRUE) => SR(l) = GR(l)
    PROVE actual = authored
    BY ConjunctionNeedsOnlyReachedOperandAgreement DEF ConjunctionReturnEquation

\* The Boolean history projection retains the value and first failure. The full observation also retains visits.
THEOREM BooleanHistoriesAgreeAtEveryPostorderNode ==
    ASSUME NEW n \in Nat, NEW nodes \in [1..n -> BoolTree!Records],
           BoolTree!ValidPostorder(nodes,n), NEW src \in [1..n -> BoolTree!Outcomes],
           NEW out \in [1..n -> BoolTree!Outcomes],
           BoolTree!SourceHistory(nodes,src,n), BoolTree!RenderedHistory(nodes,out,n)
    PROVE \A i \in 1..n : src[i] = out[i]
    BY BoolTree!FiniteBooleanTreePreservesCompleteOutcomes

SameDomainAndValues(f,g) ==
    DOMAIN f = DOMAIN g /\ \A k \in DOMAIN f : f[k] = g[k]
SameIndexedSequence(xs,ys) ==
    Len(xs) = Len(ys) /\ \A i \in 1..Len(xs) : xs[i] = ys[i]
SameSetMembers(a,b) == (\A x \in a : x \in b) /\ (\A x \in b : x \in a)
UpdatesExactlyOneKey(old,new,k,v) ==
    /\ k \in DOMAIN old /\ DOMAIN new = DOMAIN old
    /\ new[k] = v /\ \A j \in DOMAIN old \ {k} : new[j] = old[j]
ResolvedReadDenotesDeclaration(sourceId, selectedId, env, value) ==
    /\ sourceId = selectedId /\ sourceId \in DOMAIN env /\ value = env[sourceId]
ExtendsLexicalBinding(outer,inner,k,v) ==
    /\ DOMAIN inner = DOMAIN outer \cup {k} /\ inner[k] = v
    /\ \A j \in DOMAIN outer \ {k} : inner[j] = outer[j]
ChoiceOutcomesCoverDomain(domain, S(_), out) == out = UNION {S(x) : x \in domain}
EnabledAtLabel(edges,state,label) ==
    \E e \in edges : e.before = state /\ e.label = label

\* Per-placement reports (outside the mathematical value relation): a
\* symbolic or unenumerable denotation may have a limited native report.
CONSTANTS Modes(_, _), AllowedReports(_, _, _, _), ActualReports(_, _, _, _)
ExecutionReportsRespectMode ==
    \A p \in Programs : \A packet : Compile(p,packet) =>
      \A side \in ExpressionBackends : \A q \in Queries(p) : \A mode \in Modes(p,q) :
         /\ ActualReports(packet,side,q,mode) # {}
         /\ ActualReports(packet,side,q,mode) \subseteq AllowedReports(p,side,q,mode)

\* Lift reached expression queries into initializer evaluators. QueryOf is
\* instantiated with the actual occurrence and incoming partial binding.
\* Decode must produce candidates or a typed initializer failure; it cannot
\* turn a capability limit into an empty semantic candidate domain.
THEOREM ExpressionOutcomesSupplyReachableInitializerLeaves ==
    ASSUME NEW p \in Programs, NEW packet, Compile(p,packet),
           NEW side \in ExpressionBackends, ExpressionOutcomesPreserved,
           NEW n, NEW order, NEW srcEval, NEW outEval, NEW src, NEW out,
           NEW QueryOf(_, _), NEW Decode(_),
           InitializationOrder(n,order), InitializerEvaluators(n,srcEval),
           InitializerEvaluators(n,outEval),
           InitializationHistory(FALSE,n,order,srcEval,src),
           InitializationHistory(TRUE,n,order,outEval,out),
           \A i \in 1..n : \A prior \in src[i-1].states :
             LET q == QueryOf(i,prior)
             IN /\ q \in Queries(p)
                /\ srcEval[i][prior] = Decode(Meaning(p,q))
                /\ outEval[i][prior] = Decode(Observed(packet,side,q))
    PROVE \A i \in 0..n : src[i] = out[i]
    PROOF
    <1>1. \A i \in 1..n : \A prior \in src[i-1].states :
              srcEval[i][prior] = outEval[i][prior]
        BY SMT DEF ExpressionOutcomesPreserved, PreservesExpressionAt
    <1> QED BY <1>1, InitializationHistoriesNeedOnlyReachableChildAgreement

\* This corollary is explicitly the set projection. Ordered histories and
\* repeated observations require the preceding-bindings/ordered-history
\* connection; they cannot be recovered by instantiating Decode on a set.
THEOREM ReachedInitialPredicateQueriesPreserveTerminalSelection ==
    ASSUME NEW p \in Programs, NEW packet, Compile(p,packet),
           NEW side \in ExpressionBackends, ExpressionOutcomesPreserved,
           NEW previous \in InitializationResults, NEW QueryOf(_), NEW Decode(_),
           NEW sc \in [PartialBindings -> SelectionOutcomes],
           NEW gc \in [PartialBindings -> SelectionOutcomes],
           \A prior \in previous.states :
             LET q == QueryOf(prior)
             IN /\ q \in Queries(p) /\ sc[prior] = Decode(Meaning(p,q))
                /\ gc[prior] = Decode(Observed(packet,side,q))
    PROVE SourceTerminal(previous,sc) = GeneratedTerminal(previous,gc)
    BY TerminalSelectionRetainsEveryStateAndFailure, SMT
       DEF ExpressionOutcomesPreserved, PreservesExpressionAt

\* Ordered branch composition for concrete enumeration. Children must come
\* from the actual domain at that branch, in its specified observable order.
\* Failures stay at their encounter position and have no child evaluations.
ExpandOrderedBranches(xs, children) ==
    LET expanded[i \in 1..(Len(xs)+1)] ==
        IF i = Len(xs)+1 THEN <<>>
        ELSE (IF xs[i].kind = "error" THEN <<xs[i]>> ELSE children[xs[i]]) \o expanded[i+1]
    IN expanded[1]

THEOREM OrderedExpansionNeedsOnlyReachedBranchAgreement ==
    ASSUME NEW xs, NEW branches, xs \in Seq(branches), NEW src, NEW out,
           \A i \in 1..Len(xs) : xs[i].kind # "error" =>
              /\ xs[i] \in DOMAIN src \cap DOMAIN out /\ src[xs[i]] = out[xs[i]]
    PROVE ExpandOrderedBranches(xs,src) = ExpandOrderedBranches(xs,out)
    PROOF
    <1> DEFINE P(i) == \A ys \in Seq(branches) :
                 (Len(ys) = i /\
                    (\A j \in 1..i : ys[j].kind # "error" =>
                       /\ ys[j] \in DOMAIN src \cap DOMAIN out
                       /\ src[ys[j]] = out[ys[j]])) =>
                 ExpandOrderedBranches(ys,src) = ExpandOrderedBranches(ys,out)
    <1>1. P(0) BY SMT DEF P, ExpandOrderedBranches
    <1>2. \A i \in 1..Len(xs) : (\A j \in 0..(i-1) : P(j)) => P(i)
        BY SMT DEF P, ExpandOrderedBranches, Head, Tail
    <1>3. \A i \in 0..Len(xs) : P(i) BY <1>1, <1>2, FiniteIndexedPrefixProperty
    <1> QED BY <1>3, SMT DEF P

\* The child query includes its input environment. A right query can depend
\* on the state or effects returned by this particular left evaluation.
\* OperatorAt classifies resolved overloads, including the integer arithmetic and order cases.
CONSTANTS OperatorAt(_, _), LeftQuery(_, _), RightQuery(_, _, _),
          PhysicalLeftQuery(_, _, _), PhysicalRightQuery(_, _, _, _)

BooleanShortCircuitOps == {"and","or"}
ReachesBooleanRight(op,l) ==
    IF l.kind = "value" THEN l.value = (op = "and") ELSE FALSE

ShortCircuitResult(op,lefts,Right(_)) ==
    UNION {IF ReachesBooleanRight(op,l)
           THEN {[r EXCEPT !.visits = l.visits \o r.visits] : r \in Right(l)}
           ELSE {l} : l \in lefts}

\* Native guard/call sites and the configured IF and failure guards supply
\* the physical equation. The source operands are selected independently.
ShortCircuitBindings ==
    \A p \in Programs : \A packet : Compile(p,packet) =>
      \A side \in ExpressionBackends : \A q \in RankedQueries(p) :
        LET op == OperatorAt(p,q)
            sl == LeftQuery(p,q)
            pl == PhysicalLeftQuery(packet,side,q)
            SR(l) == Meaning(p,RightQuery(p,q,l))
            PR(l) == Observed(packet,side,PhysicalRightQuery(packet,side,q,l))
        IN op \in BooleanShortCircuitOps =>
           /\ pl = sl /\ sl \in Needs(p,q)
           /\ \A l \in Meaning(p,sl) : l.kind = "value" => l.value \in BOOLEAN
           /\ \A l \in Meaning(p,sl) : ReachesBooleanRight(op,l) =>
                /\ PhysicalRightQuery(packet,side,q,l) = RightQuery(p,q,l)
                /\ RightQuery(p,q,l) \in Needs(p,q)
           /\ Meaning(p,q) = ShortCircuitResult(op,Meaning(p,sl),SR)
           /\ Observed(packet,side,q) = ShortCircuitResult(op,Observed(packet,side,pl),PR)

\* The two removal implementations use different index conventions.
SourceRemoval(xs,k) ==
    IF k \in 1..Len(xs)
    THEN [kind |-> "value", value |-> [i \in 1..(Len(xs)-1) |-> xs[IF i < k THEN i ELSE i+1]]]
    ELSE [kind |-> "indexOutOfBounds",index |-> k,count |-> Len(xs)]
EmittedRemoval(side,xs,k) ==
    IF k \notin 1..Len(xs) THEN [kind |-> "indexOutOfBounds",index |-> k,count |-> Len(xs)]
    ELSE IF side = "configuredTLA"
         THEN [kind |-> "value",value |-> SubSeq(xs,1,k-1) \o SubSeq(xs,k+1,Len(xs))]
         ELSE LET offset == k-1
                  at(j) == xs[j+1]
              IN [kind |-> "value",value |-> [i \in 1..(Len(xs)-1) |->
                       at(IF i-1 < offset THEN i-1 ELSE i)]]

THEOREM RemovingALegalIndexKeepsExactlyItsPrefixAndSuffix ==
    ASSUME NEW vals, NEW xs \in Seq(vals), NEW k, NEW side \in ExpressionBackends
    PROVE EmittedRemoval(side,xs,k) = SourceRemoval(xs,k)
    BY SMT DEF EmittedRemoval,SourceRemoval,SubSeq,\o

\* Finish attaches this site's payload and combines the reached operand
\* visits with the operation return. A child error skips the operation.
StrictPairResults(lefts,Right(_),Apply(_, _)) ==
    UNION {IF l.kind # "value" THEN {l}
           ELSE UNION {IF r.kind # "value" THEN {[r EXCEPT !.visits = l.visits \o r.visits]}
                       ELSE {Apply(l,r)} : r \in Right(l)}
           : l \in lefts}

CONSTANTS SequenceElements, FinishPrimitive(_, _, _, _)
CONSTANTS MinInt, MaxInt, PhysicalPrimitive(_, _, _, _)
BinaryIntegers == {"add","subtract","multiply"}
BinarySets == {"union","intersection","setDifference"}
BinaryOrders == {"less","lessEqual","greater","greaterEqual"}
StrictOps == BinaryIntegers \cup BinarySets \cup BinaryOrders \cup {"sequenceRemoving","concatenate"}
IntegerTerm(op,x,y) ==
    CASE op = "add" -> x+y [] op = "subtract" -> x-y [] op = "multiply" -> x*y
OperationName(op) ==
    CASE op = "add" -> "addition" [] op = "subtract" -> "subtraction" [] op = "multiply" -> "multiplication"
OrderedOperands(op,x,y) ==
    CASE op = "less" -> x < y [] op = "lessEqual" -> x <= y
      [] op = "greater" -> x > y [] op = "greaterEqual" -> x >= y
StrictMeaning(op,x,y) ==
    CASE op = "sequenceRemoving" -> SourceRemoval(x,y)
      [] op = "concatenate" -> [kind |-> "value",value |-> x \o y]
      [] op \in BinaryOrders -> [kind |-> "value",value |-> OrderedOperands(op,x,y)]
      [] op \in BinarySets ->
           [kind |-> "value",value |-> CASE op = "union" -> x \cup y
                     [] op = "intersection" -> x \cap y [] OTHER -> x \ y]
      [] op \in BinaryIntegers ->
          LET z == IntegerTerm(op,x,y)
          IN IF z \in MinInt..MaxInt THEN [kind |-> "value",value |-> z]
             ELSE [kind |-> "integerOverflow",operation |-> OperationName(op),operands |-> <<x,y>>]

ReturnedPrimitive(side,op,x,y) ==
    IF op = "sequenceRemoving" THEN EmittedRemoval(side,x,y) ELSE PhysicalPrimitive(side,op,x,y)
\* These are contracts on the reached typed primitive, after both operands
\* succeeded. The expression producer also binds the site, scope and helper.
PrimitiveContract(side,op,x,y) ==
    LET out == ReturnedPrimitive(side,op,x,y)
    IN CASE op = "sequenceRemoving" -> x \in Seq(SequenceElements) /\ y \in Int
         [] op = "concatenate" ->
               /\ x \in Seq(SequenceElements) /\ y \in Seq(SequenceElements)
               /\ out = [kind |-> "value",value |-> out.value]
               /\ DOMAIN out.value = 1..(Len(x)+Len(y))
               /\ \A i \in DOMAIN x : out.value[i] = x[i]
               /\ \A j \in DOMAIN y : out.value[Len(x)+j] = y[j]
         [] op \in BinarySets ->
               /\ out = [kind |-> "value",value |-> out.value]
               /\ \A e : (e \in out.value) <=>
                       (CASE op = "union" -> (e \in x \/ e \in y)
                          [] op = "intersection" -> (e \in x /\ e \in y)
                          [] OTHER -> (e \in x /\ e \notin y))
         [] op \in BinaryOrders ->
               /\ x \in Int /\ y \in Int
               /\ out = [kind |-> "value",value |-> OrderedOperands(op,x,y)]
         [] op \in BinaryIntegers ->
               /\ x \in MinInt..MaxInt /\ y \in MinInt..MaxInt
               /\ IF IntegerTerm(op,x,y) \in MinInt..MaxInt
                  THEN out = [kind |-> "value",value |-> IntegerTerm(op,x,y)]
                  ELSE out = [kind |-> "integerOverflow",operation |-> OperationName(op),operands |-> <<x,y>>]

THEOREM PhysicalPrimitiveContractsDetermineTheAuthoredResult ==
    ASSUME NEW op \in StrictOps, NEW side \in ExpressionBackends, NEW x, NEW y,
           PrimitiveContract(side,op,x,y)
    PROVE ReturnedPrimitive(side,op,x,y) = StrictMeaning(op,x,y)
    BY RemovingALegalIndexKeepsExactlyItsPrefixAndSuffix, SMT
       DEF StrictOps,StrictMeaning,ReturnedPrimitive,PrimitiveContract,BinarySets,BinaryOrders,BinaryIntegers,\o

StrictOperatorBindings ==
    \A p \in Programs : \A packet : Compile(p,packet) =>
      \A side \in ExpressionBackends : \A q \in RankedQueries(p) :
        LET sl == LeftQuery(p,q)
            pl == PhysicalLeftQuery(packet,side,q)
            SR(l) == Meaning(p,RightQuery(p,q,l))
            PR(l) == Observed(packet,side,PhysicalRightQuery(packet,side,q,l))
            op == OperatorAt(p,q)
            SA(l,r) == FinishPrimitive(q,l,r,StrictMeaning(op,l.value,r.value))
            PA(l,r) == FinishPrimitive(q,l,r,ReturnedPrimitive(side,op,l.value,r.value))
        IN op \in StrictOps =>
           /\ pl = sl /\ sl \in Needs(p,q)
           /\ \A l \in Meaning(p,sl) : l.kind = "value" =>
                /\ \A r \in SR(l) : r.kind = "value" => PrimitiveContract(side,op,l.value,r.value)
                /\ PhysicalRightQuery(packet,side,q,l) = RightQuery(p,q,l)
                /\ RightQuery(p,q,l) \in Needs(p,q)
           /\ Meaning(p,q) = StrictPairResults(Meaning(p,sl),SR,SA)
           /\ Observed(packet,side,q) = StrictPairResults(Observed(packet,side,pl),PR,PA)

DecisionScans == {"forAll","exists","choose"}
ContinuesDecision(op,r) == IF r.kind="value" THEN r.value=(op="forAll") ELSE FALSE
DecisionAt(op,member,r) ==
    IF r.kind#"value" THEN r
    ELSE IF op="choose" THEN [kind |-> "value",value |-> member]
    ELSE [kind |-> "value",value |-> (op="exists")]
EndDecision(op) ==
    IF op="choose" THEN [kind |-> "noSatisfyingChoice"]
    ELSE [kind |-> "value",value |-> (op="forAll")]

ScanDecisionTable(op,members,result) ==
    LET n == Len(members)
        suffix[k \in 0..n] ==
            IF k=0 THEN EndDecision(op)
            ELSE LET i == n+1-k
                 IN IF ContinuesDecision(op,result[i]) THEN suffix[k-1]
                    ELSE DecisionAt(op,members[i],result[i])
    IN suffix

ScanDecision(op,members,result,i) ==
    ScanDecisionTable(op,members,result)[Len(members)+1-i]

THEOREM ScanDecisionFollowsTheReachedCandidate ==
    ASSUME NEW op, NEW members, Len(members) \in Nat, NEW result
    PROVE /\ ScanDecision(op,members,result,Len(members)+1)=EndDecision(op)
          /\ \A i \in 1..Len(members) :
               ScanDecision(op,members,result,i)=
                 IF ContinuesDecision(op,result[i]) THEN ScanDecision(op,members,result,i+1)
                 ELSE DecisionAt(op,members[i],result[i])
PROOF
<1>. DEFINE n == Len(members)
            table == ScanDecisionTable(op,members,result)
            start == EndDecision(op)
            step(prior,k) ==
                LET i == n+1-k
                IN IF ContinuesDecision(op,result[i]) THEN prior
                   ELSE DecisionAt(op,members[i],result[i])
<1>recurrence. FiniteNatInductiveDefHypothesis(table,start,step,0,n)
    BY DEF FiniteNatInductiveDefHypothesis,table,ScanDecisionTable,start,step,n
<1>equations. FiniteNatInductiveDefConclusion(table,start,step,0,n)
    BY <1>recurrence,(Len(members) \in Nat),(0 \in Nat),FiniteNatInductiveDef DEF n
<1>. QED BY <1>equations,(Len(members) \in Nat),SMT
    DEF FiniteNatInductiveDefConclusion,ScanDecision,table,start,step,n

THEOREM TheFirstDecisiveCandidateDeterminesTheWholeScan ==
    ASSUME NEW op \in DecisionScans, NEW domain, NEW members \in Seq(domain), NEW result,
           DOMAIN result=DOMAIN members,
           NEW stop \in 1..(Len(members)+1),
           \A i \in 1..(stop-1) : ContinuesDecision(op,result[i]),
           (stop<=Len(members) => ~ContinuesDecision(op,result[stop]))
    PROVE ScanDecision(op,members,result,1)=
          IF stop>Len(members) THEN EndDecision(op) ELSE DecisionAt(op,members[stop],result[stop])
    PROOF
    <1>. DEFINE P(d) == ScanDecision(op,members,result,stop-d)=ScanDecision(op,members,result,stop)
    <1>1. P(0) BY DEF P
    <1>length. Len(members) \in Nat BY LenProperties,SMT
    <1>bound. stop-1 \in Nat BY (stop \in 1..(Len(members)+1)),<1>length,SMT
    <1>2. ASSUME NEW d \in 1..(stop-1), \A h \in 0..(d-1) : P(h)
          PROVE P(d)
        <2>previous. P(d-1)
            BY (d \in 1..(stop-1)),<1>bound,(\A h \in 0..(d-1) : P(h)),SMT
        <2>reached. stop-d \in 1..Len(members) /\ ContinuesDecision(op,result[stop-d])
            BY (d \in 1..(stop-1)),(stop \in 1..(Len(members)+1)),<1>length,SMT
        <2>. QED BY <2>previous,<2>reached,<1>length,ScanDecisionFollowsTheReachedCandidate,SMT DEF P
    <1>all. \A d \in 0..(stop-1) : P(d)
        BY <1>1,<1>2,<1>bound,FiniteIndexedPrefixProperty,Isa
    <1>. QED BY <1>all,<1>bound,<1>length,ScanDecisionFollowsTheReachedCandidate,SMT DEF P

SampleMembers(order,k) == {order[j] : j \in 1..(IF k<Len(order) THEN k ELSE Len(order))}
THEOREM PermutationPrefixesGiveExactlyTheInitialMembershipSupport ==
    ASSUME NEW D, NEW orders \in SUBSET Seq(D), NEW k \in Nat,
           \A d \in D : \E order \in orders : Len(order)>0 /\ order[1]=d
    PROVE UNION {SampleMembers(order,k) : order \in orders} = IF k=0 THEN {} ELSE D
    PROOF
    <1>1. \A order \in orders : SampleMembers(order,k) \subseteq D BY SMT DEF SampleMembers
    <1>2. k>0 => \A d \in D : \E order \in orders : d \in SampleMembers(order,k)
        BY SMT DEF SampleMembers
    <1>. QED BY <1>1,<1>2, SMT DEF SampleMembers

DivisorFirstOps == {"divide","integerDivide","modulo"}
AbsInteger(i) == IF i<0 THEN -i ELSE i
LowerQuotient(a,d) == CHOOSE z \in Int : d*z <= a /\ a < d*(z+1)
PositiveRemainder(a,b) == a-b*LowerQuotient(a,b)
SignedDivisionResult(op,a,b) ==
    CASE b=0 -> [kind |-> "divisionByZero"]
      [] b#0 /\ op="modulo" ->
           IF b<0 THEN [kind |-> "negativeModuloDivisor",divisor |-> b]
           ELSE [kind |-> "value",value |-> PositiveRemainder(a,b)]
      [] OTHER ->
           IF a=MinInt /\ b=-1
           THEN [kind |-> "integerOverflow",operation |-> "division",operands |-> <<a,b>>]
           ELSE [kind |-> "value",value |-> LowerQuotient(IF b<0 THEN -a ELSE a,AbsInteger(b))]

TruncatesTowardZero(a,b,t,r) ==
    /\ a=b*t+r /\ AbsInteger(r)<AbsInteger(b)
    /\ (r#0 => (r<0)=(a<0))

THEOREM UniqueQuotientInAPositiveDivisorBand ==
    ASSUME NEW u \in Int, NEW d \in Int, d>0, NEW q \in Int,
           d*q<=u, u<d*(q+1)
    PROVE q=LowerQuotient(u,d)
PROOF
<1>. DEFINE inside(j) == d*j<=u /\ u<d*(j+1)
<1>exists. \E j \in Int : inside(j)
    <2>. WITNESS q
    <2>. QED BY DEF inside
<1>chosen. LowerQuotient(u,d) \in Int /\ inside(LowerQuotient(u,d))
    BY <1>exists DEF inside,LowerQuotient
<1>. QED BY <1>chosen,SMT DEF inside

THEOREM RemainderCorrectionYieldsTheUniqueFloor ==
    ASSUME NEW a \in Int, NEW b \in Int, b#0, NEW t \in Int, NEW r \in Int,
           TruncatesTowardZero(a,b,t,r)
    PROVE LET d == AbsInteger(b)
              u == IF b<0 THEN -a ELSE a
              h == IF (a<0)#(b<0) /\ r#0 THEN t-1 ELSE t
          IN /\ d*h<=u /\ u<d*(h+1)
             /\ h=LowerQuotient(u,d)
             /\ (b>0 => (IF r<0 THEN r+b ELSE r)=PositiveRemainder(a,b))
    PROOF
    <1>. DEFINE d == AbsInteger(b)
                u == IF b<0 THEN -a ELSE a
                v == IF b<0 THEN -r ELSE r
                h == IF (a<0)#(b<0) /\ r#0 THEN t-1 ELSE t
    <1>1. d>0 /\ u=d*t+v /\ -d<v /\ v<d BY SMT DEF TruncatesTowardZero,d,u,v,AbsInteger
    <1>2. h=(IF v<0 THEN t-1 ELSE t) BY SMT DEF TruncatesTowardZero,h,v
    <1>3. d*h<=u /\ u<d*(h+1) BY <1>1,<1>2, SMT
    <1>4. \A j \in Int : (d*j<=u /\ u<d*(j+1)) => j=h
        BY <1>1,<1>3, SMT
    <1>. QED BY <1>1,<1>2,<1>3,<1>4, SMT DEF d,u,v,h,LowerQuotient,PositiveRemainder,TruncatesTowardZero

CONSTANTS DivisorQuery(_,_), DividendQuery(_,_,_), OutputDivisor(_,_,_),
          OutputDividend(_,_,_,_), CompletedDivision(_,_,_,_)
DivisorFirstBindings ==
    \A p \in Programs : \A pkg : Compile(p,pkg) =>
      \A side \in ExpressionBackends : \A q \in RankedQueries(p) :
        LET op == OperatorAt(p,q)
            b == DivisorQuery(p,q)
            b2 == OutputDivisor(pkg,side,q)
            As(y) == Meaning(p,DividendQuery(p,q,y))
            Ap(y) == Observed(pkg,side,OutputDividend(pkg,side,q,y))
            Source(y,x) == FinishPrimitive(q,y,x,SignedDivisionResult(op,x.value,y.value))
            Physical(y,x) == FinishPrimitive(q,y,x,CompletedDivision(side,op,x.value,y.value))
        IN op \in DivisorFirstOps =>
           /\ b2=b /\ b \in Needs(p,q)
           /\ \A y \in Meaning(p,b) : y.kind="value" =>
               /\ OutputDividend(pkg,side,q,y)=DividendQuery(p,q,y) /\ DividendQuery(p,q,y) \in Needs(p,q)
               /\ \A x \in As(y) : x.kind="value" =>
                  LET a0 == x.value
                      b0 == y.value
                      out == CompletedDivision(side,op,a0,b0)
                  IN /\ a0 \in Int /\ b0 \in Int
                     /\ IF b0=0 \/ (op="modulo" /\ b0<0) \/ (op#"modulo" /\ a0=MinInt /\ b0=-1)
                        THEN out=SignedDivisionResult(op,a0,b0)
                        ELSE IF side="configuredTLA" THEN
                            LET u == IF b0<0 THEN -a0 ELSE a0
                                d == AbsInteger(b0)
                                z == u \div d
                            IN (z \in Int /\ d*z<=u /\ u<d*(z+1)) /\
                               out=[kind |-> "value",value |->
                                   IF op="modulo" THEN u-d*z ELSE z]
                        ELSE \E t,r \in Int : TruncatesTowardZero(a0,b0,t,r) /\
                          out=[kind |-> "value",value |->
                             IF op="modulo" THEN (IF r<0 THEN r+b0 ELSE r)
                             ELSE (IF (a0<0)#(b0<0) /\ r#0 THEN t-1 ELSE t)]
           /\ Meaning(p,q)=StrictPairResults(Meaning(p,b),As,Source)
           /\ Observed(pkg,side,q)=StrictPairResults(Observed(pkg,side,b2),Ap,Physical)

Quantifiers == {"forAll","exists"}
SetOfMembers(xs) == {xs[i] : i \in DOMAIN xs}
BooleanAnswer(b) == [kind |-> "value", value |-> b]
BooleanScanRows(xs,truth) ==
    [i \in DOMAIN xs |-> [kind |-> "value", value |-> truth[xs[i]]]]
BoundedTruth(op,D,b) ==
    IF op="forAll" THEN \A x \in D : b[x] ELSE \E x \in D : b[x]

THEOREM FiniteScanEqualsBoundedTruth ==
    ASSUME NEW D, NEW xs \in Seq(D), SetOfMembers(xs)=D, NEW b \in [D -> BOOLEAN],
           NEW op \in Quantifiers
    PROVE ScanDecision(op,xs,BooleanScanRows(xs,b),1)=BooleanAnswer(BoundedTruth(op,D,b))
    PROOF
    <1>. DEFINE n == Len(xs)
                rs == BooleanScanRows(xs,b)
                S(j) == {xs[i] : i \in (n+1-j)..n}
                P(j) == ScanDecision(op,xs,rs,n+1-j)=BooleanAnswer(BoundedTruth(op,S(j),b))
    <1>1. P(0) BY ScanDecisionFollowsTheReachedCandidate,SMT DEF P,n,S,Quantifiers,BoundedTruth,EndDecision,BooleanAnswer
    <1>2. ASSUME NEW j \in 1..n, P(j-1) PROVE P(j)
        <2>1. S(j)=S(j-1) \cup {xs[n+1-j]} BY SMT DEF S
        <2>. QED BY <2>1,ScanDecisionFollowsTheReachedCandidate,SMT DEF P,rs,n,ContinuesDecision,DecisionAt,
                                    BooleanScanRows,BooleanAnswer,BoundedTruth,Quantifiers
    <1>length. n \in Nat BY LenProperties,SMT DEF n
    <1>step. ASSUME NEW j \in 1..n, \A i \in 0..(j-1) : P(i)
              PROVE P(j)
        BY <1>2,<1>length,(j \in 1..n),(\A i \in 0..(j-1) : P(i)),SMT
    <1>all. \A j \in 0..n : P(j)
        BY <1>1,<1>step,<1>length,FiniteIndexedPrefixProperty,Isa
    <1>. QED BY <1>all,<1>length, SMT DEF P,S,n,SetOfMembers,rs

CONSTANTS FiniteBooleanQueries(_), QuantifierDomain(_,_), PredicateAt(_,_,_),
          OutputQuantifierDomain(_,_,_), OutputPredicateAt(_,_,_,_),
          QuantifierMembers(_,_,_), BooleanValues(_), BooleanDomainValues(_)

AuthoredPredicateBoolean(p,q,member) ==
    LET child == PredicateAt(p,q,member)
    IN BooleanValues(Meaning(p,child))
EmittedPredicateBoolean(packet,side,q,member) ==
    LET child == OutputPredicateAt(packet,side,q,member)
    IN BooleanValues(Observed(packet,side,child))

FiniteQuantifierBindings ==
    \A p \in Programs : \A pkg : Compile(p,pkg) =>
      \A side \in ExpressionBackends : \A q \in FiniteBooleanQueries(p) :
        LET op == OperatorAt(p,q)
            dom == QuantifierDomain(p,q)
            dom2 == OutputQuantifierDomain(pkg,side,q)
            D == BooleanDomainValues(Meaning(p,dom))
            E == BooleanDomainValues(Observed(pkg,side,dom2))
            xs == QuantifierMembers(pkg,side,q)
        IN /\ op \in Quantifiers /\ dom2=dom /\ dom \in Needs(p,q)
           /\ Meaning(p,dom)={BooleanAnswer(D)}
           /\ \E b \in [D -> BOOLEAN], c \in [E -> BOOLEAN] :
                /\ \A x \in D :
                     LET child == PredicateAt(p,q,x)
                     IN /\ child \in Needs(p,q)
                        /\ OutputPredicateAt(pkg,side,q,x)=child
                        /\ b[x]=AuthoredPredicateBoolean(p,q,x)
                        /\ Meaning(p,child)={BooleanAnswer(b[x])}
                /\ \A x \in E : c[x]=EmittedPredicateBoolean(pkg,side,q,x)
                /\ Meaning(p,q)={BooleanAnswer(BoundedTruth(op,D,b))}
                /\ IF side="configuredTLA"
                   THEN Observed(pkg,side,q)={BooleanAnswer(BoundedTruth(op,E,c))}
                   ELSE /\ xs \in Seq(E) /\ SetOfMembers(xs)=E
                        /\ Observed(pkg,side,q)={ScanDecision(op,xs,BooleanScanRows(xs,c),1)}

\* Fold observations record setup separately. This specialized rule starts
\* after successful sequence and base evaluation; all other occurrences use
\* the general execution relation. The element comes from the last remaining
\* index, and the body call binds member before accumulator.
FoldTrace(members,base,history,Step(_,_)) ==
    /\ DOMAIN history=0..Len(members)
    /\ history[0]=base
    /\ \A i \in 1..Len(members) :
          LET old == history[i-1]
              index == Len(members)+1-i
          IN history[i]=IF old.kind="value" THEN Step(index,old) ELSE old

\* The suffix binder and return below have the shape printed by
\* CompiledTLARenderer's foldFunction branch. Combine is the interpreted
\* emitted two-parameter operator, with member first and accumulator second.
FoldSuffixEquation(xs,base,combine,suffix) ==
    suffix = [i \in 1..(Len(xs)+1) |->
        IF i>Len(xs) THEN base ELSE combine[xs[i]][suffix[i+1]]]

RenderedFoldSuffix(xs,base,combine) ==
    LET suffix[i \in 1..(Len(xs)+1)] ==
        IF i>Len(xs) THEN base ELSE combine[xs[i]][suffix[i+1]]
    IN suffix

THEOREM FoldSuffixEquationSuppliesDescendingTrace ==
    ASSUME NEW xs, Len(xs) \in Nat, NEW base, NEW combine, NEW suffix,
           FoldSuffixEquation(xs,base,combine,suffix)
    PROVE LET history == [i \in 0..Len(xs) |->
                  [kind |-> "value",value |-> suffix[Len(xs)+1-i]]]
              Step(j,old) == [kind |-> "value",value |-> combine[xs[j]][old.value]]
          IN /\ FoldTrace(xs,[kind |-> "value",value |-> base],history,Step)
             /\ history[Len(xs)].value=suffix[1]
PROOF
<1>. DEFINE n == Len(xs)
            value(v) == [kind |-> "value",value |-> v]
            history == [i \in 0..n |-> value(suffix[n+1-i])]
            Step(j,old) == value(combine[xs[j]][old.value])
<1>domain. DOMAIN history=0..n BY SMT DEF history
<1>seed. history[0]=value(base)
    BY FoldSuffixEquation(xs,base,combine,suffix),(Len(xs) \in Nat),SMT
       DEF FoldSuffixEquation,history,n
<1>nextCell. ASSUME NEW j \in 1..n
               PROVE suffix[j]=combine[xs[j]][suffix[j+1]]
    <2>. DEFINE rhs == [k \in 1..(Len(xs)+1) |->
                       IF k>Len(xs) THEN base ELSE combine[xs[k]][suffix[k+1]]]
    <2>equal. suffix=rhs
        BY ONLY FoldSuffixEquation(xs,base,combine,suffix) DEF FoldSuffixEquation,rhs
    <2>range. j \in 1..(Len(xs)+1) /\ j<=Len(xs)
        BY ONLY (j \in 1..n),(Len(xs) \in Nat),SMT DEF n
    <2>at. rhs[j]=IF j>Len(xs) THEN base ELSE combine[xs[j]][suffix[j+1]]
        BY ONLY <2>range,IsaM("simp"),SMT DEF rhs
    <2>read. rhs[j]=combine[xs[j]][suffix[j+1]]
        BY ONLY <2>range,<2>at,(Len(xs) \in Nat),SMT
    <2>. QED BY ONLY <2>equal,<2>read
<1>cells. \A i \in 1..n :
    /\ history[i-1].kind="value"
    /\ history[i]=Step(n+1-i,history[i-1])
    <2>. TAKE i \in 1..n
    <2>range. i \in 0..n /\ i-1 \in 0..n /\ n+1-i \in 1..n
        BY ONLY (i \in 1..n),(Len(xs) \in Nat),SMT DEF n
    <2>suffix. suffix[n+1-i]=combine[xs[n+1-i]][suffix[(n+1-i)+1]]
        BY ONLY <2>range,<1>nextCell,IsaM("blast")
    <2>prior. history[i-1]=value(suffix[(n+1-i)+1])
        BY ONLY <2>range,(i \in 1..n),(Len(xs) \in Nat),SMT DEF history,n
    <2>now. history[i]=value(suffix[n+1-i])
        BY ONLY <2>range,IsaM("simp") DEF history
    <2>. QED BY ONLY <2>prior,<2>now,<2>suffix,IsaM("simp"),SMT DEF value,Step
<1>. QED BY <1>domain,<1>seed,<1>cells,(Len(xs) \in Nat),SMT DEF FoldTrace,history,Step,value,n

THEOREM RenderedFoldSuffixUsesDescendingIndices ==
    ASSUME NEW A, NEW xs \in Seq(A), NEW V, NEW base \in V,
           NEW combine \in [A -> [V -> V]]
    PROVE LET suffix == RenderedFoldSuffix(xs,base,combine)
              history == [i \in 0..Len(xs) |->
                  [kind |-> "value",value |-> suffix[Len(xs)+1-i]]]
              Step(j,old) == [kind |-> "value",value |-> combine[xs[j]][old.value]]
          IN /\ FoldSuffixEquation(xs,base,combine,suffix)
             /\ FoldTrace(xs,[kind |-> "value",value |-> base],history,Step)
             /\ history[Len(xs)].value=suffix[1]
PROOF
<1>. DEFINE n == Len(xs)
            steps == [i \in 1..n |->
                [prefix \in [1..(i-1) -> V] |->
                    combine[xs[n+1-i]][IF i=1 THEN base ELSE prefix[i-1]]]]
            suffix == RenderedFoldSuffix(xs,base,combine)
<1>length. n \in Nat BY (xs \in Seq(A)),LenProperties,SMT DEF n
<1>members. xs \in [1..n -> A]
    BY ONLY (xs \in Seq(A)),LenProperties,SeqDef,SMT DEF n
<1>typedSteps. \A i \in 1..n : steps[i] \in [[1..(i-1) -> V] -> V]
    <2>. TAKE i \in 1..n
    <2>member. xs[n+1-i] \in A
        BY ONLY (i \in 1..n),<1>length,<1>members,SMT
    <2>prior. \A prefix \in [1..(i-1) -> V] :
        (IF i=1 THEN base ELSE prefix[i-1]) \in V
        BY ONLY (i \in 1..n),<1>length,(base \in V),SMT
    <2>. QED BY ONLY (i \in 1..n),<2>member,<2>prior,(combine \in [A -> [V -> V]]),
        SMT,IsaM("auto") DEF steps
<1>complete. \E h \in [1..n -> V] : IndexedHistory(steps,h,n)
    BY ONLY <1>length,<1>typedSteps,FiniteIndexedHistoryExists,IsaM("blast"),SMT
<1>history. PICK h \in [1..n -> V] : IndexedHistory(steps,h,n)
    BY ONLY <1>complete
<1>. DEFINE witness == [j \in 1..(n+1) |-> IF j=n+1 THEN base ELSE h[n+1-j]]
            rhs == [j \in 1..(Len(xs)+1) |->
                IF j>Len(xs) THEN base ELSE combine[xs[j]][witness[j+1]]]
<1>atLast. witness[n+1]=base
    BY ONLY <1>length,SMT DEF witness
<1>cells. \A j \in 1..n : witness[j]=combine[xs[j]][witness[j+1]]
    <2>. TAKE j \in 1..n
    <2>. DEFINE i == n+1-j
                prefix == HistoryPrefix(h,i-1)
    <2>index. /\ i \in 1..n /\ j \in 1..(n+1) /\ j+1 \in 1..(n+1)
              /\ n+1-i=j /\ n+1-(j+1)=i-1
        BY ONLY (j \in 1..n),<1>length,SMT DEF i
    <2>typed. prefix \in [1..(i-1) -> V]
        <3>range. \A k \in 1..(i-1) : h[k] \in V
            BY ONLY <2>index,(h \in [1..n -> V]),<1>length,SMT
        <3>. QED BY ONLY <3>range,IsaM("auto"),SMT DEF prefix,HistoryPrefix
    <2>at. h[i]=steps[i][prefix]
        BY ONLY <2>index,<1>history,SMT DEF IndexedHistory,prefix
    <2>step. steps[i][prefix]=combine[xs[j]][IF i=1 THEN base ELSE prefix[i-1]]
        BY ONLY <2>index,<2>typed,IsaM("simp") DEF steps
    <2>input. witness[j+1]=IF i=1 THEN base ELSE prefix[i-1]
        BY ONLY (j \in 1..n),<2>index,<1>length,SMT DEF witness,prefix,HistoryPrefix,i
    <2>output. witness[j]=h[i]
        BY ONLY (j \in 1..n),<2>index,<1>length,SMT DEF witness,i
    <2>. QED BY ONLY <2>at,<2>step,<2>input,<2>output
<1>extensional. witness=rhs
    <2>domain. DOMAIN witness=DOMAIN rhs
        BY ONLY SMT DEF witness,rhs,n
    <2>pointwise. \A j \in DOMAIN witness : witness[j]=rhs[j]
        <3>. TAKE j \in DOMAIN witness
        <3>range. j \in 1..(n+1)
            BY ONLY (j \in DOMAIN witness),SMT DEF witness
        <3>base. CASE j=n+1
            BY ONLY <3>base,<3>range,<1>atLast,<1>length,SMT DEF n,rhs
        <3>prior. CASE j#n+1
            <4>index. j \in 1..n
                BY ONLY <3>prior,<3>range,<1>length,SMT
            <4>cell. witness[j]=combine[xs[j]][witness[j+1]]
                BY ONLY <4>index,<1>cells,IsaM("blast")
            <4>. QED BY ONLY <4>index,<4>cell,<3>range,<1>length,SMT DEF n,rhs
        <3>. QED BY ONLY <3>base,<3>prior
    <2>bodies. \A j \in 1..(n+1) :
        (IF j=n+1 THEN base ELSE h[n+1-j]) =
        (IF j>n THEN base ELSE combine[xs[j]][witness[j+1]])
        <3>. TAKE j \in 1..(n+1)
        <3>left. witness[j]=IF j=n+1 THEN base ELSE h[n+1-j]
            BY ONLY (j \in 1..(n+1)),IsaM("simp") DEF witness
        <3>right. rhs[j]=IF j>n THEN base ELSE combine[xs[j]][witness[j+1]]
            BY ONLY (j \in 1..(n+1)),IsaM("simp") DEF rhs,n
        <3>member. j \in DOMAIN witness
            BY ONLY (j \in 1..(n+1)),IsaM("simp") DEF witness
        <3>. QED BY ONLY <3>left,<3>right,<3>member,<2>pointwise,Zenon,SMT
    <2>constructors.
        [j \in 1..(n+1) |-> IF j=n+1 THEN base ELSE h[n+1-j]] =
        [j \in 1..(n+1) |-> IF j>n THEN base ELSE combine[xs[j]][witness[j+1]]]
        BY ONLY <2>bodies,IsaM("(auto intro!: fcnCong)")
    <2>. QED BY ONLY <2>constructors DEF witness,rhs,n
<1>witness. FoldSuffixEquation(xs,base,combine,witness)
    BY ONLY <1>extensional DEF FoldSuffixEquation,rhs
<1>exists. \E f : FoldSuffixEquation(xs,base,combine,f)
    <2>. WITNESS witness
    <2>. QED BY ONLY <1>witness
<1>equation. FoldSuffixEquation(xs,base,combine,suffix)
    BY <1>exists DEF FoldSuffixEquation,suffix,RenderedFoldSuffix
<1>. QED BY <1>equation,<1>length,FoldSuffixEquationSuppliesDescendingTrace DEF suffix,n

THEOREM MatchingFoldCallsPreserveEveryAccumulatorAndFirstFailure ==
    \A n \in Nat : \A a,b :
        (/\ a[0]=b[0]
         /\ \A i \in 1..n :
                /\ (a[i-1].kind#"value" => a[i]=a[i-1])
                /\ (b[i-1].kind#"value" => b[i]=b[i-1])
                /\ (a[i-1]=b[i-1] /\ a[i-1].kind="value" => a[i]=b[i]))
        => \A i \in 0..n : a[i]=b[i]
PROOF
<1>. TAKE n \in Nat
<1>. TAKE a,b
<1>. SUFFICES ASSUME a[0]=b[0],
           \A i \in 1..n :
                /\ (a[i-1].kind#"value" => a[i]=a[i-1])
                /\ (b[i-1].kind#"value" => b[i]=b[i-1])
                /\ (a[i-1]=b[i-1] /\ a[i-1].kind="value" => a[i]=b[i])
      PROVE \A i \in 0..n : a[i]=b[i]
    OBVIOUS
<1>. DEFINE P(i) == i \in 0..n => a[i]=b[i]
<1>entry. P(0) BY DEF P
<1>step. \A i \in Nat : P(i) => P(i+1)
    <2>. TAKE i \in Nat
    <2>. SUFFICES ASSUME P(i), i+1 \in 1..n PROVE a[i+1]=b[i+1]
        BY (i \in Nat),SMT DEF P
    <2>prior. a[i]=b[i]
        BY P(i),(i \in Nat),(i+1 \in 1..n),SMT DEF P
    <2>failed. CASE a[i].kind#"value"
        BY <2>failed,<2>prior,(i+1 \in 1..n),SMT
    <2>reached. CASE a[i].kind="value"
        BY <2>reached,<2>prior,(i+1 \in 1..n),SMT
    <2>. QED BY <2>failed,<2>reached,IsaM("blast")
<1>. HIDE DEF P
<1>scope. \A i \in Nat : P(i)
    BY ONLY <1>entry,<1>step,NatInduction,IsaM("blast"),SMT
<1>. QED BY ONLY <1>scope,(n \in Nat),SMT DEF P

CONSTANTS FiniteFoldQueries(_), SourceFold(_,_), ReturnedFold(_,_,_), SingleFoldAnswer(_),
          FoldSequenceQuery(_,_), EmittedFoldSequence(_,_,_),
          FoldBaseQuery(_,_,_), EmittedFoldBase(_,_,_,_),
          FoldCallQuery(_,_,_,_,_), EmittedFoldCall(_,_,_,_,_,_)

\* Both ordered capture histories must describe actual completed evaluator
\* steps. The indexed TLA suffix supplies the value order; the configured
\* producer must also bind the reached setup and body outcomes.
TypedTotalFold(b) ==
    \E A,V : b.members \in Seq(A) /\ b.start.value \in V /\ b.combine \in [A -> [V -> V]]

THEOREM ReturnedFoldBinderSuppliesItsValueEquation ==
    ASSUME NEW b, TypedTotalFold(b), b.suffix=RenderedFoldSuffix(b.members,b.start.value,b.combine)
    PROVE FoldSuffixEquation(b.members,b.start.value,b.combine,b.suffix)
PROOF
<1>types. PICK A,V : b.members \in Seq(A) /\ b.start.value \in V /\ b.combine \in [A -> [V -> V]]
    BY ONLY TypedTotalFold(b) DEF TypedTotalFold
<1>equation. FoldSuffixEquation(b.members,b.start.value,b.combine,RenderedFoldSuffix(b.members,b.start.value,b.combine))
    BY ONLY <1>types,RenderedFoldSuffixUsesDescendingIndices,IsaM("blast"),SMT
<1>. QED BY ONLY <1>equation,(b.suffix=RenderedFoldSuffix(b.members,b.start.value,b.combine)),SMT

FiniteFoldBindingAt(p,pkg,side,q) ==
    LET a == SourceFold(p,q)
        b == ReturnedFold(pkg,side,q)
        sequence == FoldSequenceQuery(p,q)
        sequence2 == EmittedFoldSequence(pkg,side,q)
        base == FoldBaseQuery(p,q,a.members)
        base2 == EmittedFoldBase(pkg,side,q,b.members)
        suffix == b.suffix
        values == [i \in 0..Len(b.members) |->
                      [kind |-> "value",value |-> suffix[Len(b.members)+1-i]]]
        Source(i,old) == SingleFoldAnswer(Meaning(p,FoldCallQuery(p,q,i,a.members[i],old)))
        Physical(i,old) == SingleFoldAnswer(Observed(pkg,side,EmittedFoldCall(pkg,side,q,i,b.members[i],old)))
    IN /\ OperatorAt(p,q)="foldFunction"
       /\ sequence2=sequence /\ sequence \in Needs(p,q)
       /\ LET s == SingleFoldAnswer(Meaning(p,sequence))
              t == SingleFoldAnswer(Observed(pkg,side,sequence2))
          IN /\ Meaning(p,sequence)={s}
             /\ s.kind="value" /\ a.members=s.value /\ b.members=t.value
       /\ a.members \in Seq(SequenceElements) /\ b.members \in Seq(SequenceElements)
       /\ base \in Needs(p,q)
       /\ (b.members=a.members => base2=base)
       /\ a.start=SingleFoldAnswer(Meaning(p,base))
       /\ Meaning(p,base)={a.start}
       /\ b.start=SingleFoldAnswer(Observed(pkg,side,base2))
       /\ a.start.kind="value" /\ b.start.kind="value"
       /\ FoldTrace(a.members,a.start,a.history,Source)
       /\ IF side="configuredTLA" /\ b.kind="totalValue" /\ TypedTotalFold(b)
          THEN /\ b.start=[kind |-> "value",value |-> b.start.value]
               /\ suffix=RenderedFoldSuffix(b.members,b.start.value,b.combine)
               /\ b.history=values
               /\ \A i \in 1..Len(b.members) :
                    LET j == Len(b.members)+1-i
                        old == values[i-1]
                    IN Physical(j,old)=[kind |-> "value",value |-> b.combine[b.members[j]][old.value]]
               /\ Observed(pkg,side,q)={[kind |-> "value",value |-> suffix[1]]}
          ELSE /\ FoldTrace(b.members,b.start,b.history,Physical)
               /\ Observed(pkg,side,q)={b.history[Len(b.members)]}
       /\ \A i \in 1..Len(a.members) :
            LET index == Len(a.members)+1-i
                old == a.history[i-1]
                child == FoldCallQuery(p,q,index,a.members[index],old)
            IN old.kind="value" =>
                 /\ child \in Needs(p,q)
                 /\ Meaning(p,child)={Source(index,old)}
                 /\ EmittedFoldCall(pkg,side,q,index,b.members[index],old)=child
       /\ Meaning(p,q)={a.history[Len(a.members)]}

FiniteFoldBindings ==
    \A p \in Programs : \A pkg : Compile(p,pkg) =>
      \A side \in ExpressionBackends : \A q \in FiniteFoldQueries(p) :
        FiniteFoldBindingAt(p,pkg,side,q)

SpecializedConstructor(p,q) ==
    OperatorAt(p,q) \in BooleanShortCircuitOps \cup StrictOps \cup DivisorFirstOps
    \/ q \in FiniteBooleanQueries(p) \cup FiniteFoldQueries(p)

OtherConstructorSteps ==
    \A p \in Programs : \A packet : Compile(p,packet) =>
      \A side \in ExpressionBackends : \A q \in RankedQueries(p) :
         (~SpecializedConstructor(p,q) /\
          (\A c \in Needs(p,q) : PreservesExpressionAt(p,packet,side,c))) =>
              PreservesExpressionAt(p,packet,side,q)

THEOREM ReachedOperandRulesSupplyConstructorInduction ==
    ASSUME ShortCircuitBindings, StrictOperatorBindings, DivisorFirstBindings,
           FiniteQuantifierBindings, FiniteFoldBindings, OtherConstructorSteps
    PROVE \A family \in ExpressionFamilies : ConstructorPreservesReachedOutcomes(family)
    PROOF
    <1>. SUFFICES ASSUME NEW p \in Programs, NEW packet, Compile(p,packet),
                  NEW side \in ExpressionBackends, NEW q \in RankedQueries(p),
                  \A c \in Needs(p,q) : PreservesExpressionAt(p,packet,side,c)
            PROVE PreservesExpressionAt(p,packet,side,q)
         BY DEF ConstructorPreservesReachedOutcomes
    <1>1. CASE OperatorAt(p,q) \in BooleanShortCircuitOps
        BY <1>1, SMT DEF ShortCircuitBindings,ShortCircuitResult,PreservesExpressionAt
    <1>2. CASE OperatorAt(p,q) \in StrictOps
        BY <1>2,PhysicalPrimitiveContractsDetermineTheAuthoredResult, SMT
           DEF StrictOperatorBindings,StrictPairResults,PreservesExpressionAt
    <1>3. CASE OperatorAt(p,q) \in DivisorFirstOps
        BY <1>3,RemainderCorrectionYieldsTheUniqueFloor,UniqueQuotientInAPositiveDivisorBand,SMT
           DEF DivisorFirstBindings,DivisorFirstOps,SignedDivisionResult,StrictPairResults,
               PreservesExpressionAt,LowerQuotient,PositiveRemainder
    <1>4. CASE q \in FiniteBooleanQueries(p)
        BY <1>4,FiniteScanEqualsBoundedTruth,SMT
           DEF FiniteQuantifierBindings,AuthoredPredicateBoolean,EmittedPredicateBoolean,PreservesExpressionAt
    <1>5. CASE q \in FiniteFoldQueries(p)
        <2>. DEFINE a == SourceFold(p,q)
                    b == ReturnedFold(packet,side,q)
                    sequence == FoldSequenceQuery(p,q)
                    sequence2 == EmittedFoldSequence(packet,side,q)
                    base == FoldBaseQuery(p,q,a.members)
                    base2 == EmittedFoldBase(packet,side,q,b.members)
                    n == Len(a.members)
                    suffix == b.suffix
                    Value(v) == [kind |-> "value",value |-> v]
                    values == [i \in 0..Len(b.members) |-> Value(suffix[Len(b.members)+1-i])]
                    Source(i,old) == SingleFoldAnswer(Meaning(p,FoldCallQuery(p,q,i,a.members[i],old)))
                    Physical(i,old) == SingleFoldAnswer(Observed(packet,side,
                                                     EmittedFoldCall(packet,side,q,i,b.members[i],old)))
                    TypedRoute == side="configuredTLA" /\ b.kind="totalValue" /\ TypedTotalFold(b)
                    ByValue(i,old) == Value(b.combine[b.members[i]][old.value])
        <2>bound. FiniteFoldBindingAt(p,packet,side,q)
            BY ONLY FiniteFoldBindings,<1>5,(p \in Programs),Compile(p,packet),(side \in ExpressionBackends),
               IsaM("blast") DEF FiniteFoldBindings
        <2>children. \A child \in Needs(p,q) : Observed(packet,side,child)=Meaning(p,child)
            BY DEF PreservesExpressionAt
        <2>sequence. /\ sequence2=sequence /\ sequence \in Needs(p,q)
                    /\ a.members=SingleFoldAnswer(Meaning(p,sequence)).value
                    /\ b.members=SingleFoldAnswer(Observed(packet,side,sequence2)).value
            BY ONLY <2>bound,IsaM("simp"),SMT DEF FiniteFoldBindingAt,a,b,sequence,sequence2
        <2>members. a.members=b.members
            BY ONLY <2>sequence,<2>children,SMT
        <2>length. n \in Nat /\ Len(b.members)=n
            BY ONLY <2>bound,<2>members,LenProperties,SMT DEF FiniteFoldBindingAt,a,b,n
        <2>base. /\ base \in Needs(p,q) /\ base2=base
                 /\ a.start=SingleFoldAnswer(Meaning(p,base))
                 /\ b.start=SingleFoldAnswer(Observed(packet,side,base2))
            BY ONLY <2>bound,<2>members,IsaM("simp"),SMT DEF FiniteFoldBindingAt,a,b,base,base2
        <2>entry. a.start=b.start
            BY ONLY <2>base,<2>children,SMT
        <2>authored. /\ FoldTrace(a.members,a.start,a.history,Source)
                     /\ Meaning(p,q)={a.history[n]}
            BY ONLY <2>bound,IsaM("simp") DEF FiniteFoldBindingAt,a,Source,n
        <2>physical. /\ FoldTrace(b.members,b.start,b.history,Physical)
                      /\ Observed(packet,side,q)={b.history[Len(b.members)]}
            <3>total. CASE TypedRoute
                <4>data. /\ b.start=Value(b.start.value)
                         /\ suffix=RenderedFoldSuffix(b.members,b.start.value,b.combine)
                         /\ b.history=values
                         /\ Observed(packet,side,q)={Value(suffix[1])}
                    BY ONLY <2>bound,<3>total,IsaM("simp"),SMT
                       DEF FiniteFoldBindingAt,TypedRoute,b,suffix,values,Value
                <4>equation. FoldSuffixEquation(b.members,b.start.value,b.combine,suffix)
                    BY ONLY <3>total,<4>data,ReturnedFoldBinderSuppliesItsValueEquation,IsaM("blast")
                       DEF TypedRoute,suffix
                <4>finite. Len(b.members) \in Nat
                    BY ONLY <2>length,SMT
                <4>literalTrace.
                    LET history == [i \in 0..Len(b.members) |->
                            [kind |-> "value",value |-> suffix[Len(b.members)+1-i]]]
                        Step(j,old) == [kind |-> "value",value |-> b.combine[b.members[j]][old.value]]
                    IN /\ FoldTrace(b.members,[kind |-> "value",value |-> b.start.value],history,Step)
                       /\ history[Len(b.members)].value=suffix[1]
                    BY ONLY <4>equation,<4>finite,FoldSuffixEquationSuppliesDescendingTrace,IsaM("blast"),SMT
                <4>valueTrace. /\ FoldTrace(b.members,Value(b.start.value),values,ByValue)
                               /\ values[Len(b.members)].value=suffix[1]
                    BY ONLY <4>literalTrace DEF values,ByValue,Value
                <4>call. \A i \in 1..Len(b.members) :
                    LET j == Len(b.members)+1-i
                        old == values[i-1]
                    IN Physical(j,old)=ByValue(j,old)
                    BY ONLY <2>bound,<3>total,IsaM("simp"),SMT
                       DEF FiniteFoldBindingAt,TypedRoute,b,values,suffix,Physical,ByValue,Value
                <4>trace. FoldTrace(b.members,b.start,b.history,Physical)
                    BY ONLY <4>data,<4>valueTrace,<4>call,SMT DEF FoldTrace
                <4>last. values[Len(b.members)]=Value(suffix[1])
                    BY ONLY <2>length,<4>valueTrace,SMT DEF values,Value
                <4>. QED BY ONLY <4>data,<4>trace,<4>last,SMT
            <3>events. CASE ~TypedRoute
                BY ONLY <3>events,<2>bound,IsaM("simp"),SMT
                   DEF FiniteFoldBindingAt,TypedRoute,b,Physical
            <3>. QED BY ONLY <3>total,<3>events,IsaM("blast"),SMT
        <2>calls. \A i \in 1..n :
             LET old == a.history[i-1]
             IN old.kind="value" => Source(n+1-i,old)=Physical(n+1-i,old)
            <3>. TAKE i \in 1..n
            <3>. DEFINE old == a.history[i-1]
                        index == n+1-i
                        child == FoldCallQuery(p,q,index,a.members[index],old)
            <3>. SUFFICES ASSUME old.kind="value" PROVE Source(index,old)=Physical(index,old)
                BY DEF old,index
            <3>query. /\ child \in Needs(p,q)
                       /\ EmittedFoldCall(packet,side,q,index,b.members[index],old)=child
                BY ONLY <2>bound,(i \in 1..n),(old.kind="value"),IsaM("simp"),SMT
                   DEF FiniteFoldBindingAt,a,b,n,old,index,child
            <3>. QED BY ONLY <3>query,<2>children,SMT DEF Source,Physical,child
        <2>sameSetupTrace. FoldTrace(a.members,a.start,b.history,Physical)
            BY ONLY <2>members,<2>entry,<2>physical,SMT
        <2>. DEFINE sourceCalls == [i \in 1..n |->
                        IF a.history[i-1].kind="value"
                        THEN Source(n+1-i,a.history[i-1]) ELSE <<>>]
                    physicalCalls == [i \in 1..n |->
                        IF b.history[i-1].kind="value"
                        THEN Physical(n+1-i,b.history[i-1]) ELSE <<>>]
        <2>seed. /\ a.history[0]=a.start /\ b.history[0]=a.start
            BY ONLY <2>authored,<2>sameSetupTrace,SMT DEF FoldTrace
        <2>steps. \A i \in 1..n :
              /\ a.history[i]=IF a.history[i-1].kind="value" THEN sourceCalls[i] ELSE a.history[i-1]
              /\ b.history[i]=IF b.history[i-1].kind="value" THEN physicalCalls[i] ELSE b.history[i-1]
              /\ (a.history[i-1]=b.history[i-1] /\ a.history[i-1].kind="value" =>
                    sourceCalls[i]=physicalCalls[i])
            <3>. TAKE i \in 1..n
            <3>source. a.history[i]=IF a.history[i-1].kind="value" THEN sourceCalls[i] ELSE a.history[i-1]
                BY ONLY (i \in 1..n),<2>authored,SMT DEF FoldTrace,sourceCalls,n
            <3>physical. b.history[i]=IF b.history[i-1].kind="value" THEN physicalCalls[i] ELSE b.history[i-1]
                BY ONLY (i \in 1..n),<2>sameSetupTrace,SMT DEF FoldTrace,physicalCalls,n
            <3>calls. (a.history[i-1]=b.history[i-1] /\ a.history[i-1].kind="value" =>
                        sourceCalls[i]=physicalCalls[i])
                BY ONLY (i \in 1..n),<2>calls,SMT DEF sourceCalls,physicalCalls
            <3>. QED BY ONLY <3>source,<3>physical,<3>calls
        <2>established. /\ a.history[0]=b.history[0]
                         /\ \A i \in 1..n :
                              /\ (a.history[i-1].kind#"value" => a.history[i]=a.history[i-1])
                              /\ (b.history[i-1].kind#"value" => b.history[i]=b.history[i-1])
                              /\ (a.history[i-1]=b.history[i-1] /\ a.history[i-1].kind="value" =>
                                    a.history[i]=b.history[i])
            BY ONLY <2>seed,<2>steps,SMT,IsaM("(auto)")
        <2>same. \A i \in 0..n : a.history[i]=b.history[i]
            BY ONLY <2>length,<2>established,MatchingFoldCallsPreserveEveryAccumulatorAndFirstFailure,
               IsaM("(auto)"),SMT
        <2>. QED BY ONLY <2>length,<2>authored,<2>physical,<2>same,SMT DEF PreservesExpressionAt
    <1>6. CASE ~SpecializedConstructor(p,q)
        BY <1>6 DEF OtherConstructorSteps
    <1>. QED BY <1>1,<1>2,<1>3,<1>4,<1>5,<1>6,SMT DEF SpecializedConstructor

ExpressionTranslationPreservesMeaning ==
    ExpressionOutcomesPreserved /\ ExecutionReportsRespectMode
THEOREM ExpressionCompilerContractsCompose ==
    ASSUME AcceptedExpressionsCovered, UnrankedQueriesPreserveMeaning,
           ShortCircuitBindings, StrictOperatorBindings, DivisorFirstBindings,
           FiniteQuantifierBindings, FiniteFoldBindings, OtherConstructorSteps,
           ExecutionReportsRespectMode
    PROVE ExpressionTranslationPreservesMeaning
    BY ReachedOperandRulesSupplyConstructorInduction, ConstructorRulesPreserveEveryAcceptedExpression DEF ExpressionTranslationPreservesMeaning
=============================================================================
