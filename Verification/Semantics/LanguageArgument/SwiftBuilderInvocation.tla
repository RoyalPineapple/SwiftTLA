--------------------------- MODULE SwiftBuilderInvocation ---------------------------
EXTENDS TLAPS

\* An outcome from external Swift evaluation is either a normal return,
\* an abrupt exit (throw or trap), or a genuinely unbounded evaluation of
\* this occurrence. The capture environment is an identity, not a closure
\* value compared for equality.
BuilderInput(context, spec) ==
    [invocation |-> context.invocation, source |-> context.source,
     configuration |-> context.configuration, captures |-> context.captures, spec |-> spec]

\* Strict call-by-value composition. Functions supply the continuation
\* outcome only for the argument selected by the normal predecessor.
StrictCall(predecessor, continuation) ==
    IF predecessor.kind = "returned" THEN continuation[predecessor.value]
    ELSE predecessor

\* Bind builder(scope) and the enclosing TLASpec initializer before reaching
\* compile. The singleton entries sequence records the actual argument of the
\* selected compiler continuation. Other invocations own distinct entries.
BuilderReceiver(builder, assemble) == StrictCall(builder, assemble)

BuilderInvocation(context, builder, assemble, compile) ==
    LET receiver == BuilderReceiver(builder, assemble)
    IN IF receiver.kind = "returned"
       THEN LET input == BuilderInput(context, receiver.value)
            IN [entries |-> <<input>>, outcome |-> compile[input]]
       ELSE [entries |-> <<>>, outcome |-> receiver]

InvocationPackets(observation) ==
    IF observation.outcome.kind = "returned" THEN <<observation.outcome.value>> ELSE <<>>

THEOREM StrictBuilderCallEntersCompileWithTheReturnedReceiver ==
    ASSUME NEW context, NEW builder, NEW assemble, NEW compile, NEW spec,
           builder.kind = "returned",
           assemble[builder.value] = [kind |-> "returned", value |-> spec]
    PROVE BuilderInvocation(context, builder, assemble, compile) =
               [entries |-> <<BuilderInput(context, spec)>>,
                outcome |-> compile[BuilderInput(context, spec)]]
BY SMT DEF BuilderInvocation, BuilderReceiver, StrictCall

THEOREM NonreturningReceiverDoesNotEnterItsCompile ==
    ASSUME NEW context, NEW builder, NEW assemble, NEW compile,
           BuilderReceiver(builder, assemble).kind # "returned"
    PROVE /\ BuilderInvocation(context, builder, assemble, compile).entries = <<>>
          /\ InvocationPackets(BuilderInvocation(context, builder, assemble, compile)) = <<>>
BY SMT DEF BuilderInvocation, InvocationPackets

THEOREM DivergentBuilderDoesNotEnterItsCompile ==
    ASSUME NEW context, NEW builder, NEW assemble, NEW compile,
           builder.kind = "diverged"
    PROVE /\ BuilderInvocation(context, builder, assemble, compile).entries = <<>>
          /\ InvocationPackets(BuilderInvocation(context, builder, assemble, compile)) = <<>>
          /\ BuilderInvocation(context, builder, assemble, compile).outcome = builder
<1>receiver. BuilderReceiver(builder, assemble) = builder
    BY SMT DEF BuilderReceiver, StrictCall
<1>noEntry. /\ BuilderInvocation(context, builder, assemble, compile).entries = <<>>
            /\ InvocationPackets(BuilderInvocation(context, builder, assemble, compile)) = <<>>
    BY <1>receiver, NonreturningReceiverDoesNotEnterItsCompile, SMT
<1>. QED BY <1>receiver, <1>noEntry, SMT DEF BuilderInvocation

THEOREM AbortedReceiverDoesNotEnterItsCompile ==
    ASSUME NEW context, NEW builder, NEW assemble, NEW compile,
           BuilderReceiver(builder, assemble).kind \in {"threw", "trapped"}
    PROVE /\ BuilderInvocation(context, builder, assemble, compile).entries = <<>>
          /\ InvocationPackets(BuilderInvocation(context, builder, assemble, compile)) = <<>>
          /\ BuilderInvocation(context, builder, assemble, compile).outcome =
                 BuilderReceiver(builder, assemble)
<1>noEntry. /\ BuilderInvocation(context, builder, assemble, compile).entries = <<>>
            /\ InvocationPackets(BuilderInvocation(context, builder, assemble, compile)) = <<>>
    BY NonreturningReceiverDoesNotEnterItsCompile, SMT
<1>. QED BY <1>noEntry, SMT DEF BuilderInvocation

THEOREM AnotherInvocationMayReturnIndependently ==
    ASSUME NEW observations, NEW invocation, NEW other,
           invocation \in DOMAIN observations, other \in DOMAIN observations,
           invocation # other,
           NEW context, NEW builder, NEW assemble, NEW compile,
           observations[invocation] = BuilderInvocation(context, builder, assemble, compile),
           builder.kind = "diverged"
    PROVE /\ observations[invocation].entries = <<>>
          /\ InvocationPackets(observations[invocation]) = <<>>
          /\ (observations[other].outcome.kind = "returned" =>
                InvocationPackets(observations[other]) = <<observations[other].outcome.value>>)
BY DivergentBuilderDoesNotEnterItsCompile, SMT DEF InvocationPackets

====
