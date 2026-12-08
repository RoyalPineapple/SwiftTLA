---- MODULE ResolvedDefineOperand ----
EXTENDS TLAPS, Sequences, IndexedHistoryRules

\* In the Swift body, the last pair is popped, the four guards run, and
\* zip appends pairs in increasing child order. `typed` is nodeType in the
\* unchanged incoming binder scope. Its Swift implementation is immaterial
\* to this postcondition: any nil result or unequal type rejects.
PairGuard(pair, typed) ==
    /\ Len(pair[1].children) \in Nat
    /\ typed[pair[1]] # <<>>
    /\ pair[1].operation = pair[2].operation
    /\ Len(pair[1].children) = Len(pair[2].children)
    /\ pair[2].resultType = typed[pair[1]][1]

PairedChild(pair,j) == <<pair[1].children[j],pair[2].children[j]>>

AfterZip(stack, width) ==
    LET pair == stack[width]
    IN [k \in 1..(width-1+Len(pair[1].children)) |->
           IF k < width THEN stack[k] ELSE PairedChild(pair,k-width+1)]

\* A normal Swift return follows the LIFO pop and paired append until the
\* pending stack is empty. fuel is the number of actual pops.
SameLoop(fuel, stack, width, typed) ==
    \E history :
        /\ history[0] = [stack |-> stack, width |-> width]
        /\ history[fuel].width = 0
        /\ \A k \in 0..fuel : history[k].width \in Nat
        /\ \A k \in 0..(fuel-1) :
               LET before == history[k]
                   pair == before.stack[before.width]
               IN /\ before.width > 0 /\ PairGuard(pair,typed)
                  /\ history[k+1] = [stack |-> AfterZip(before.stack,before.width),
                                     width |-> before.width-1+Len(pair[1].children)]

SurvivingPair(stack,width,bad) == \E k \in 1..width : stack[k] \in bad

THEOREM AZipStepKeepsASelectedPendingPair ==
    ASSUME NEW bad, NEW typed, NEW stack, NEW width \in Nat,
           SurvivingPair(stack,width,bad),
           PairGuard(stack[width],typed),
           \A pair \in bad : PairGuard(pair,typed) =>
               \E j \in 1..Len(pair[1].children) : PairedChild(pair,j) \in bad
    PROVE SurvivingPair(AfterZip(stack,width),width-1+Len(stack[width][1].children),bad)
PROOF
<1>w. PICK k \in 1..width : stack[k] \in bad
    BY ONLY SurvivingPair(stack,width,bad) DEF SurvivingPair
<1>. DEFINE pair == stack[width]
            arity == Len(pair[1].children)
            next == AfterZip(stack,width)
            total == width-1+arity
<1>guard. width>0 /\ arity \in Nat /\ total \in Nat
    BY ONLY <1>w,(width \in Nat),PairGuard(stack[width],typed),SMT
        DEF PairGuard,pair,arity,total
<1>prior. CASE k<width
    <2>at. k \in 1..total /\ next[k]=stack[k]
        BY ONLY <1>prior,<1>w,<1>guard,SMT DEF next,total,AfterZip,arity,pair
    <2>. QED BY ONLY <2>at,<1>w,SMT DEF SurvivingPair
<1>top. CASE k=width
    <2>child. PICK j \in 1..arity : PairedChild(pair,j) \in bad
        BY ONLY <1>top,<1>w,PairGuard(stack[width],typed),
            (\A pair \in bad : PairGuard(pair,typed) =>
                \E j \in 1..Len(pair[1].children) : PairedChild(pair,j) \in bad),SMT DEF pair,arity
    <2>at. width-1+j \in 1..total /\ next[width-1+j]=PairedChild(pair,j)
        BY ONLY <2>child,<1>guard,SMT DEF next,total,AfterZip,arity,pair
    <2>. QED BY ONLY <2>at,<2>child,SMT DEF SurvivingPair
<1>. QED BY ONLY <1>prior,<1>top,<1>w,SMT DEF next,total,arity,pair

THEOREM TheZipCannotDiscardAMismatchingOccurrence ==
    ASSUME NEW bad, NEW typed, NEW fuel \in Nat, NEW stack, NEW width \in Nat,
           SurvivingPair(stack,width,bad), SameLoop(fuel,stack,width,typed),
           \A pair \in bad : PairGuard(pair,typed) =>
               \E j \in 1..Len(pair[1].children) : PairedChild(pair,j) \in bad
    PROVE FALSE
PROOF
<1>run. PICK history :
        /\ history[0] = [stack |-> stack, width |-> width]
        /\ history[fuel].width = 0
        /\ \A k \in 0..fuel : history[k].width \in Nat
        /\ \A k \in 0..(fuel-1) :
               LET before == history[k]
                   pair == before.stack[before.width]
               IN /\ before.width > 0 /\ PairGuard(pair,typed)
                  /\ history[k+1] = [stack |-> AfterZip(before.stack,before.width),
                                     width |-> before.width-1+Len(pair[1].children)]
    BY ONLY SameLoop(fuel,stack,width,typed) DEF SameLoop
<1>. DEFINE holds(k) == SurvivingPair(history[k].stack,history[k].width,bad)
<1>base. holds(0)
    BY ONLY <1>run,SurvivingPair(stack,width,bad),SMT DEF holds
<1>next. \A k \in 1..fuel : (\A j \in 0..(k-1) : holds(j)) => holds(k)
    <2>. TAKE k \in 1..fuel
    <2>. SUFFICES ASSUME \A j \in 0..(k-1) : holds(j)
                  PROVE holds(k) BY PTL
    <2>. DEFINE before == history[k-1]
                pair == before.stack[before.width]
    <2>index. k-1 \in 0..(fuel-1) /\ k-1 \in 0..fuel /\ k-1 \in 0..(k-1)
        BY ONLY (fuel \in Nat),(k \in 1..fuel),SMT
    <2>survivor. SurvivingPair(before.stack,before.width,bad)
        BY ONLY <2>index,(\A j \in 0..(k-1) : holds(j)),SMT DEF holds,before
    <2>step. /\ before.width \in Nat /\ PairGuard(pair,typed)
             /\ history[k] = [stack |-> AfterZip(before.stack,before.width),
                               width |-> before.width-1+Len(pair[1].children)]
        BY ONLY <2>index,<1>run,SMT DEF before,pair
    <2>advance. SurvivingPair(AfterZip(before.stack,before.width),before.width-1+Len(pair[1].children),bad)
        BY ONLY <2>survivor,<2>step,AZipStepKeepsASelectedPendingPair,
            (\A pair \in bad : PairGuard(pair,typed) =>
                 \E j \in 1..Len(pair[1].children) : PairedChild(pair,j) \in bad),
            IsaM("blast"),SMTT(25) DEF pair
    <2>. QED BY ONLY <2>advance,<2>step,SMT DEF holds
<1>. DEFINE flags == [k \in 0..fuel |-> IF holds(k) THEN TRUE ELSE FALSE]
<1>flagType. flags \in [0..fuel -> BOOLEAN]
    BY ONLY (fuel \in Nat),SMT DEF flags
<1>flagBase. flags[0]
    BY ONLY (fuel \in Nat),<1>base,SMT DEF flags
<1>flagNext. \A k \in 1..fuel :
              ((\A earlier \in 0..(k-1) : flags[earlier]) => flags[k])
    BY ONLY (fuel \in Nat),<1>next,SMT DEF flags
<1>all. \A k \in 0..fuel : holds(k)
    <2>allFlags. \A k \in 0..fuel : flags[k]
        BY ONLY (fuel \in Nat),<1>flagType,<1>flagBase,<1>flagNext,FiniteBooleanPrefixProperty
    <2>. QED BY ONLY <2>allFlags,SMT DEF flags
<1>. QED BY ONLY <1>all,<1>run,(fuel \in Nat),SMT DEF holds,SurvivingPair

\* pairs may index beyond the right tree. Only the *left* operand must
\* supply the selected child. Equality of arities at every parent follows
\* by using the same theorem at that prefix.
AuthoredChildPath(pairs,count) ==
    \A k \in 1..(count-1) :
        \E j \in 1..Len(pairs[k][1].children) : pairs[k+1]=PairedChild(pairs[k],j)

THEOREM AcceptedDefineRhsPreservesEverySelectedOperation ==
    ASSUME NEW raw, NEW resolved, NEW typed, NEW fuel \in Nat,
           NEW pairs, NEW count \in Nat, count>0,
           pairs[1]= <<raw,resolved>>, AuthoredChildPath(pairs,count),
           SameLoop(fuel,<< <<raw,resolved>> >>,1,typed)
    PROVE PairGuard(pairs[count],typed)
PROOF
<1>. SUFFICES ASSUME ~PairGuard(pairs[count],typed) PROVE FALSE BY SMT
<1>. DEFINE bad == {pairs[k] : k \in 1..count}
<1>closed. \A pair \in bad : PairGuard(pair,typed) =>
                 \E j \in 1..Len(pair[1].children) : PairedChild(pair,j) \in bad
    <2>. TAKE pair \in bad
    <2>. SUFFICES ASSUME PairGuard(pair,typed)
                  PROVE \E j \in 1..Len(pair[1].children) : PairedChild(pair,j) \in bad BY SMT
    <2>k. PICK k \in 1..count : pair=pairs[k] BY ONLY (pair \in bad),SMT DEF bad
    <2>interior. /\ k \in 1..(count-1) /\ k+1 \in 1..count
        BY ONLY <2>k,~PairGuard(pairs[count],typed),PairGuard(pair,typed),(count \in Nat),SMT
    <2>next. PICK j \in 1..Len(pair[1].children) : pairs[k+1]=PairedChild(pair,j)
        BY ONLY <2>k,<2>interior,AuthoredChildPath(pairs,count),SMT DEF AuthoredChildPath
    <2>. QED BY ONLY <2>next,<2>interior,SMT DEF bad
<1>head. SurvivingPair(<< <<raw,resolved>> >>,1,bad)
    BY ONLY (pairs[1]= <<raw,resolved>>),(count>0),(count \in Nat),SMT DEF bad,SurvivingPair
<1>one. 1 \in Nat BY SMT
<1>. QED BY ONLY <1>closed,<1>head,TheZipCannotDiscardAMismatchingOccurrence,
            <1>one,(fuel \in Nat),SameLoop(fuel,<< <<raw,resolved>> >>,1,typed),
            IsaM("blast"),SMTT(25)



\* first/second are the .define values in the actual pair statement. The
\* compiler invokes verifyResolved after resolve() on the matching action.
\* Swift pattern matching, zip, popLast, and successful guard interpretation
\* are reviewed. This interface only covers a completed comparator call.
AcceptedDefine(first,second,types,fuel) ==
    /\ first.binder=second.binder
    /\ types[first.value] # <<>>
    /\ SameLoop(fuel,<< <<first.value,second.value>> >>,1,types)
====
