---- MODULE SeedPrimitiveBindings ----
EXTENDS SeedSharedCompiler

\* This table covers the finite operations used by the literal/read/add
\* certificate driver. Syntax recognition, actual lowered operation selection,
\* and operand representation adapters are implementation obligations.
SeedSequencePrimitiveKinds ==
    {"append","length","readAt","last","popLast","removeLast","replaceAt",
     "repeat","contains","singleton"}
SeedScalarPrimitiveKinds ==
    {"equal","less","lessEqual","not","and","or","subtract"}
SeedAggregatePrimitiveKinds == {"tuple","record","field","tag","member"}
SeedPrimitiveKinds ==
    SeedSequencePrimitiveKinds \cup SeedScalarPrimitiveKinds \cup SeedAggregatePrimitiveKinds
SeedControlKinds == {"direct","if","loop","continue","return","stop"}

CONSTANTS SeedValues, SeedInputsByPrimitive(_, _),
          SeedPrimitiveToken(_, _), ReturnedPrimitiveToken(_, _),
          SeedControlPrimitiveToken(_, _), ReturnedControlPrimitiveToken(_, _)

\* The source index here is a canonical one-based sequence index. A native
\* zero-based subscript must first prove the exact i -> i+1 adapter.
\* SeedBoundsReady describes the domain of the actually reached operation;
\* branch guards must establish it before applying a partial primitive.
SeedBoundsReady(token,a) ==
    CASE token="append" -> /\ a[1] \in Seq(SeedValues)
                           /\ a[2] \in SeedValues
      [] token="length" \/ token="last" \/ token="popLast" ->
                           a[1] \in Seq(SeedValues)
      [] token="readAt" \/ token="replaceAt" ->
                           /\ a[1] \in Seq(SeedValues)
                           /\ a[2] \in DOMAIN a[1]
                           /\ (token="replaceAt" => a[3] \in SeedValues)
      [] token="removeLast" ->
                           /\ a[1] \in Seq(SeedValues)
                           /\ a[2] \in 0..Len(a[1])
      [] token="repeat" -> /\ a[1] \in SeedValues /\ a[2] \in Nat
      [] token="contains" -> /\ a[1] \in Seq(SeedValues) /\ a[2] \in SeedValues
      [] token="singleton" -> a[1] \in SeedValues
      [] token="subtract" -> /\ a[1] \in Int /\ a[2] \in Int
      [] token \in {"less","lessEqual"} -> /\ a[1] \in Int /\ a[2] \in Int
      [] token \in {"and","or"} ->
           /\ a[1] \in BOOLEAN
           /\ ((IF token="and" THEN a[1] ELSE ~a[1]) => a[2] \in BOOLEAN)
      [] token="not" -> a[1] \in BOOLEAN
      [] token="field" -> a[2] \in DOMAIN a[1]
      [] token="tag" -> "kind" \in DOMAIN a[1]
      [] token="record" ->
           /\ DOMAIN a[1] = DOMAIN a[2]
           /\ \A i,j \in DOMAIN a[1] : a[1][i]=a[1][j] => i=j
      [] token="tuple" -> a \in Seq(SeedValues)
      [] token="equal" -> /\ a[1] \in SeedValues /\ a[2] \in SeedValues
      [] token="member" -> /\ a[1] \in SeedValues /\ a[2] \subseteq SeedValues
      [] OTHER -> FALSE

SeedOperandShape(token,a) ==
    CASE token \in {"append","readAt","removeLast","repeat","contains","equal",
                   "less","lessEqual","subtract","record","field","member"} -> DOMAIN a=1..2
      [] token="replaceAt" -> DOMAIN a=1..3
      [] token \in {"length","last","popLast","singleton","not","tag"} -> DOMAIN a={1}
      [] token="tuple" -> a \in Seq(SeedValues)
      [] token="and" -> DOMAIN a=(IF a[1] THEN 1..2 ELSE {1})
      [] token="or" -> DOMAIN a=(IF a[1] THEN {1} ELSE 1..2)
      [] OTHER -> FALSE

SeedPrimitiveInput(token,a) ==
    /\ token \in SeedPrimitiveKinds
    /\ a \in SeedInputsByPrimitive(token,"operands")
    /\ SeedOperandShape(token,a)
    /\ SeedBoundsReady(token,a)

OptionLast(xs) ==
    IF Len(xs)=0 THEN [kind |-> "none"]
    ELSE [kind |-> "some",value |-> xs[Len(xs)]]

SeedPrimitiveValue(token,site,a) ==
    CASE token="append" -> Good(Append(a[1],a[2]))
      [] token="length" -> Good(Len(a[1]))
      [] token="readAt" -> Good(a[1][a[2]])
      [] token="last" -> Good(OptionLast(a[1]))
      [] token="popLast" -> LET xs == a[1]
                           IN Good([element |-> OptionLast(xs),
                                    prefix |-> IF Len(xs)=0 THEN <<>>
                                               ELSE SubSeq(xs,1,Len(xs)-1)])
      [] token="removeLast" -> Good(SubSeq(a[1],1,Len(a[1])-a[2]))
      [] token="replaceAt" -> Good([a[1] EXCEPT ![a[2]]=a[3]])
      [] token="repeat" -> Good([i \in 1..a[2] |-> a[1]])
      [] token="contains" -> Good(\E i \in DOMAIN a[1] : a[1][i]=a[2])
      [] token="singleton" -> Good(<<a[1]>>)
      [] token="equal" -> Good(a[1]=a[2])
      [] token="less" -> Good(a[1]<a[2])
      [] token="lessEqual" -> Good(a[1]<=a[2])
      [] token="not" -> Good(~a[1])
      [] token="and" -> Good(IF a[1] THEN a[2] ELSE FALSE)
      [] token="or" -> Good(IF a[1] THEN TRUE ELSE a[2])
      [] token="subtract" ->
           LET difference == a[1]-a[2]
           IN IF difference \in ArithmeticMin..ArithmeticMax THEN Good(difference)
              ELSE [kind |-> "error",payload |-> [site |-> site, operation |-> token,
                                                   operands |-> <<a[1],a[2]>>]]
      [] token="tuple" -> Good(a)
      [] token="record" ->
           Good([field \in {a[1][i] : i \in DOMAIN a[1]} |->
                     a[2][CHOOSE i \in DOMAIN a[1] : a[1][i]=field]])
      [] token="field" -> Good(a[1][a[2]])
      [] token="tag" -> Good(a[1].kind)
      [] token="member" -> Good(a[1] \in a[2])
      [] OTHER -> [kind |-> "outsideSeed"]

THEOREM PoppingAnEmptyStackDoesNotEvaluateAnElement ==
    SeedPrimitiveValue("popLast",0,<< <<>> >>) =
        Good([element |-> [kind |-> "none"],prefix |-> <<>>])
    BY SMT DEF SeedPrimitiveValue,OptionLast,Good

THEOREM PoppingASuccessfulStackRetainsItsPrefix ==
    ASSUME NEW xs \in Seq(SeedValues), Len(xs)>0, NEW site
    PROVE SeedPrimitiveValue("popLast",site,<<xs>>) =
        Good([element |-> [kind |-> "some",value |-> xs[Len(xs)]],
              prefix |-> SubSeq(xs,1,Len(xs)-1)])
    BY SMT DEF SeedPrimitiveValue,OptionLast

\* A dispatch record contains only reached values. A false test reaches its
\* false arm or loop exit. A failed test reaches neither. Continuation and
\* stopping frames have already been derived from owning control locations.
SeedControlInput(token,a) ==
    /\ token \in SeedControlKinds
    /\ a \in SeedInputsByPrimitive(token,"control")
    /\ (token \in {"if","loop"} =>
          /\ a.test.kind \in {"error","value"}
          /\ (a.test.kind="value" => a.test.value \in BOOLEAN))

SeedControlValue(token,a) ==
    CASE token="direct" -> a.body
      [] token="if" \/ token="loop" ->
           IF a.test.kind="error" THEN [successors |-> {},failures |-> <<a.testEvent>>]
           ELSE IF a.test.value THEN a.yes ELSE a.no
      [] token="continue" -> [successors |-> {a.resume},failures |-> <<>>]
      [] token="return" \/ token="stop" ->
           [successors |-> {a.terminal},failures |-> <<>>]
      [] OTHER -> [kind |-> "outsideSeed"]

THEOREM ControlFailureAndFalseLoopDoNotReachTheBody ==
    ASSUME NEW a
    PROVE /\ (a.test.kind="error" =>
                 SeedControlValue("loop",a) =
                      [successors |-> {},failures |-> <<a.testEvent>>])
          /\ (a.test=Good(FALSE) => SeedControlValue("loop",a)=a.no)
    BY SMT DEF SeedControlValue,Good

\* Child vectors carry reached outcomes. Decode successes to typed operands
\* only after checking for the first error; a failure cannot invoke the
\* primitive. The independent authored placement fixes the admitted token.
PrimitiveErrors(vals) == {i \in DOMAIN vals : vals[i].kind="error"}
PrimitiveValues(vals) == [i \in DOMAIN vals |-> vals[i].value]
FirstPrimitiveError(vals) ==
    vals[CHOOSE i \in PrimitiveErrors(vals) : \A j \in PrimitiveErrors(vals) : i<=j]

SeedPrimitiveReachedInput(token,vals) ==
    /\ token \in SeedPrimitiveKinds
    /\ \E carrier : vals \in Seq(carrier)
    /\ \A i \in DOMAIN vals : vals[i].kind \in {"value","error"}
    /\ IF PrimitiveErrors(vals)={} THEN SeedPrimitiveInput(token,PrimitiveValues(vals))
       ELSE PrimitiveErrors(vals)={Len(vals)}

SeedPrimitiveOutcome(token,site,vals) ==
    IF PrimitiveErrors(vals)#{} THEN FirstPrimitiveError(vals)
    ELSE SeedPrimitiveValue(token,site,PrimitiveValues(vals))

\* Open source coverage: the accepted seed syntax and typing must derive
\* these operand shapes, including checked index translation and bounds.
SeedPrimitiveConstructorCoverage ==
    \A input \in SeedInputs :
      /\ \A q \in SeedExpressionQueries(input) :
           SourceTerm(input,q,q.occurrence).kind \notin {"literal","read","add"} =>
             SeedPrimitiveReachedInput(SeedPrimitiveToken(input,q),SourcePrimitiveInputs(input,q))
      /\ \A e \in EntryStates(input) : \A inv \in Invocations(input,e) :
           LET q == ActionQuery(input,e,inv)
           IN q.kind # "block" => SeedControlInput(SeedControlPrimitiveToken(input,q),q.children)

\* Open production adapter: identify the returned typed operator, project
\* actual reached operand values, and bind the operating clause. Formal
\* equality compares typed values, not host ==. Each loop continuation is
\* decoded from the actual control location; rejected inputs stay outside.
SeedPrimitiveAdapterBindings ==
    \A input \in SeedInputs : \A ir : Lowered(input,ir) =>
      /\ \A q \in SeedExpressionQueries(input) :
           LET a == SourceTerm(input,q,q.occurrence)
               token == SeedPrimitiveToken(input,q)
               sv == SourcePrimitiveInputs(input,q)
               iv == IRPrimitiveInputs(input,ir,q)
           IN a.kind \notin {"literal","read","add"} =>
                /\ ReturnedPrimitiveToken(ir,q)=token
                /\ (SeedPrimitiveReachedInput(token,sv) =>
                        SourcePrimitive(input,q,sv)=SeedPrimitiveOutcome(token,a.site,sv))
                /\ (SeedPrimitiveReachedInput(ReturnedPrimitiveToken(ir,q),iv) =>
                        IRPrimitive(ir,q,iv)=
                          SeedPrimitiveOutcome(ReturnedPrimitiveToken(ir,q),a.site,iv))
      /\ \A e \in EntryStates(input) : \A inv \in Invocations(input,e) :
           LET q == ActionQuery(input,e,inv)
               token == SeedControlPrimitiveToken(input,q)
           IN q.kind # "block" =>
                /\ ReturnedControlPrimitiveToken(ir,q)=token
                /\ (SeedControlInput(token,q.children) =>
                      SourcePrimitive(input,q,q.children)=SeedControlValue(token,q.children))
                /\ (SeedControlInput(ReturnedControlPrimitiveToken(ir,q),q.children) =>
                      IRPrimitive(ir,q,q.children)=
                        SeedControlValue(ReturnedControlPrimitiveToken(ir,q),q.children))

THEOREM SeedPrimitiveAdaptersAgreeOnAdmittedOperations ==
    ASSUME SeedPrimitiveConstructorCoverage, SeedPrimitiveAdapterBindings
    PROVE SeedReachedExpressionPrimitiveLaws /\ SeedReachedControlPrimitiveLaws
    BY SMT DEF SeedPrimitiveConstructorCoverage,SeedPrimitiveAdapterBindings,
       SeedReachedExpressionPrimitiveLaws,SeedReachedControlPrimitiveLaws

THEOREM SeedOperationsFromPrimitiveAdapters ==
    ASSUME SeedNonPrimitiveOperations, SeedPrimitiveConstructorCoverage, SeedPrimitiveAdapterBindings
    PROVE SharedSeedOperations
    BY SeedPrimitiveAdaptersAgreeOnAdmittedOperations DEF SharedSeedOperations
====
