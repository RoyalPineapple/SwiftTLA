--------------------- MODULE ExpressionConstructorExecution ---------------------
EXTENDS ExpressionOutcomePreservation

\* A configuration contains the evaluation continuation, environment and
\* observable effects. A finite path can report an outcome only through
\* terminal[last]. Infinite observations include promised divergence or effects.
EvaluationDomains == {0..k : k \in Nat} \cup {Nat}
IsEvaluationPath(machine, path, d) ==
    /\ path \in [d -> machine.states] /\ path[0] = machine.start
    /\ \A j \in d : j+1 \in d => <<path[j],path[j+1]>> \in machine.steps

EvaluationReplies(machine,path,d) ==
    IF d = Nat THEN machine.infinite[path]
    ELSE machine.terminal[path[CHOOSE n \in Nat : d = 0..n]]

ExecutionDenotation(machine) ==
    UNION { UNION {EvaluationReplies(machine,r,d) :
                       r \in {s \in [d -> machine.states] : IsEvaluationPath(machine,s,d)}}
            : d \in EvaluationDomains}

RelatedAt(rel,src,out,d) == \A i \in d : <<src[i],out[i]>> \in rel
ForwardEvaluationStep(a,b,rel) ==
    /\ a.start \in a.states /\ b.start \in b.states /\ <<a.start,b.start>> \in rel
    /\ \A s \in a.states, t \in b.states : <<s,t>> \in rel =>
          \A next \in a.states : <<s,next>> \in a.steps =>
            \E u \in b.states : <<t,u>> \in b.steps /\ <<next,u>> \in rel

LiftConfigurationTable(b,rel,src) ==
    LET path[j \in Nat] ==
        IF j = 0 THEN b.start
        ELSE CHOOSE u \in b.states : <<path[j-1],u>> \in b.steps /\ <<src[j],u>> \in rel
    IN path

LiftConfiguration(b,rel,src,n) == LiftConfigurationTable(b,rel,src)[n]

THEOREM LocalEvaluationStepsConstructACompatiblePath ==
    ASSUME NEW a, NEW b, NEW rel, NEW d \in EvaluationDomains, NEW src,
           IsEvaluationPath(a,src,d), ForwardEvaluationStep(a,b,rel)
    PROVE \E out : IsEvaluationPath(b,out,d) /\ RelatedAt(rel,src,out,d)
PROOF
<1>. DEFINE table == LiftConfigurationTable(b,rel,src)
            lift(j) == LiftConfiguration(b,rel,src,j)
            Step(prior,j) ==
                CHOOSE u \in b.states : <<prior,u>> \in b.steps /\ <<src[j],u>> \in rel
            Good(j) == j \in d =>
                 /\ lift(j) \in b.states /\ <<src[j],lift(j)>> \in rel
                 /\ (j > 0 => <<lift(j-1),lift(j)>> \in b.steps)
<1>hyp. NatInductiveDefHypothesis(table,b.start,Step)
    BY DEF NatInductiveDefHypothesis,table,LiftConfigurationTable,Step
<1>eqs. NatInductiveDefConclusion(table,b.start,Step)
    BY ONLY <1>hyp,NatInductiveDef
<1>base. Good(0)
    BY <1>eqs,SMT DEF NatInductiveDefConclusion,Good,lift,LiftConfiguration,table,
       EvaluationDomains,IsEvaluationPath,ForwardEvaluationStep
<1>step. ASSUME NEW j \in Nat, Good(j) PROVE Good(j+1)
    <2>1. CASE j+1 \notin d
        BY <2>1 DEF Good
    <2>2. CASE j+1 \in d
        <3>prior. j \in d BY <2>2, SMT DEF EvaluationDomains
        <3>choice. \E u \in b.states : <<lift(j),u>> \in b.steps /\ <<src[j+1],u>> \in rel
            BY <2>2,<3>prior,Good(j), SMT DEF Good,IsEvaluationPath,ForwardEvaluationStep
        <3>step. lift(j+1)=Step(lift(j),j+1)
            BY <1>eqs,(j \in Nat),SMT DEF NatInductiveDefConclusion,table,lift,LiftConfiguration
        <3>selected. /\ Step(lift(j),j+1) \in b.states
                      /\ <<lift(j),Step(lift(j),j+1)>> \in b.steps
                      /\ <<src[j+1],Step(lift(j),j+1)>> \in rel
            BY <3>choice DEF Step
        <3>. QED BY <3>step,<3>selected,SMT DEF Good
    <2>. QED BY <2>1,<2>2
<1>all. \A j \in Nat : Good(j)
    BY <1>base,<1>step,NatInduction
<1>. WITNESS [j \in d |-> lift(j)]
<1>. QED BY <1>all, SMT DEF Good,lift,LiftConfiguration,EvaluationDomains,RelatedAt,IsEvaluationPath

RepliesFollowRelatedEvaluations(a,b,rel) ==
    /\ \A s \in a.states, t \in b.states :
          <<s,t>> \in rel => a.terminal[s] \subseteq b.terminal[t]
    /\ \A src \in [Nat -> a.states], out \in [Nat -> b.states] :
          IsEvaluationPath(a,src,Nat) /\ IsEvaluationPath(b,out,Nat) /\ RelatedAt(rel,src,out,Nat)
            => a.infinite[src] \subseteq b.infinite[out]

THEOREM EachEvaluationReplyHasAPhysicalWitness ==
    ASSUME NEW a, NEW b, NEW rel,
           ForwardEvaluationStep(a,b,rel), RepliesFollowRelatedEvaluations(a,b,rel)
    PROVE ExecutionDenotation(a) \subseteq ExecutionDenotation(b)
PROOF
<1>. TAKE obs \in ExecutionDenotation(a)
<1>domain. PICK d \in EvaluationDomains : \E src \in [d -> a.states] :
      IsEvaluationPath(a,src,d) /\ obs \in EvaluationReplies(a,src,d)
    BY DEF ExecutionDenotation
<1>path. PICK src \in [d -> a.states] :
      IsEvaluationPath(a,src,d) /\ obs \in EvaluationReplies(a,src,d)
    BY <1>domain
<1>lift. PICK out : IsEvaluationPath(b,out,d) /\ RelatedAt(rel,src,out,d)
    BY <1>path, LocalEvaluationStepsConstructACompatiblePath
<1>reply. obs \in EvaluationReplies(b,out,d)
    BY <1>path,<1>lift, SMT DEF EvaluationReplies,RepliesFollowRelatedEvaluations,
        IsEvaluationPath,RelatedAt,EvaluationDomains
<1>. QED BY <1>lift,<1>reply DEF IsEvaluationPath,ExecutionDenotation

CONSTANTS SourceEvaluation(_,_), ActualEvaluation(_,_,_), EvaluationRelation(_,_,_,_)
ReverseEvaluationRelation(a,b,r) ==
    {p \in b.states \X a.states : <<p[2],p[1]>> \in r}

RemainingEvaluationQueries(p) ==
    OtherQueries(p) \cup {q \in RankedQueries(p) :
        ~SpecializedConstructor(p,q)}

\* Production bindings must cover every physical execution, including an
\* infinite silent suffix when possible. 'machine.steps' may group instructions
\* only with a proof that the grouping preserves these physical observations.
ConstructorExecutionBindings ==
    \A p \in Programs : \A packet : Compile(p,packet) =>
       \A side \in ExpressionBackends : \A q \in RemainingEvaluationQueries(p) :
          LET a == SourceEvaluation(p,q)
              b == ActualEvaluation(packet,side,q)
              r == EvaluationRelation(p,packet,side,q)
              inv == ReverseEvaluationRelation(a,b,r)
          IN /\ Meaning(p,q) = ExecutionDenotation(a)
             /\ Observed(packet,side,q) = ExecutionDenotation(b)
             /\ ForwardEvaluationStep(a,b,r) /\ ForwardEvaluationStep(b,a,inv)
             /\ RepliesFollowRelatedEvaluations(a,b,r)
             /\ RepliesFollowRelatedEvaluations(b,a,inv)

THEOREM EvaluationRulesSupplyRemainingExpressionConstructors ==
    ASSUME ConstructorExecutionBindings
    PROVE OtherConstructorSteps /\ UnrankedQueriesPreserveMeaning
    BY EachEvaluationReplyHasAPhysicalWitness, SMT
       DEF ConstructorExecutionBindings,RemainingEvaluationQueries,OtherConstructorSteps,
           UnrankedQueriesPreserveMeaning,PreservesExpressionAt

THEOREM CompilerExpressionExecutionContractsCompose ==
    ASSUME AcceptedExpressionsCovered, ShortCircuitBindings, StrictOperatorBindings,
           DivisorFirstBindings, FiniteQuantifierBindings, FiniteFoldBindings,
           ConstructorExecutionBindings, ExecutionReportsRespectMode
    PROVE ExpressionTranslationPreservesMeaning
    BY EvaluationRulesSupplyRemainingExpressionConstructors, ExpressionCompilerContractsCompose
=============================================================================
