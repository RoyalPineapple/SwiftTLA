---- MODULE ComparedReturnedRhsSlot ----
EXTENDS ResolvedDefineOperand, ReturnedRhsProjection

ReturnedAddSlotsAreInBounds(plan,nodes) ==
    \A p \in 1..plan.count : plan.kinds[p]="add" =>
        /\ plan.left[p] \in 1..plan.count /\ plan.right[p] \in 1..plan.count
        /\ Len(nodes.original[p].children)=2

THEOREM TheReturnedVerifierPairAgreesAtThePhysicalSlot ==
    ASSUME NEW first, NEW second, NEW types, NEW fuel \in Nat,
           AcceptedDefine(first,second,types,fuel),
           NEW plan, NEW nodes, NEW d, RootedRhsProjection(plan,nodes,d),
           d.original=first.value, d.value=second.value,
           ReturnedAddSlotsAreInBounds(plan,nodes), NEW n \in 1..plan.count
    PROVE nodes.original[n].operation=nodes.value[n].operation
PROOF
<1>path. PICK depth,path : PairedRhsPath(plan,nodes,d,n,depth,path)
    BY ONLY RootedRhsProjection(plan,nodes,d),(n \in 1..plan.count),
        EveryPhysicalSlotFollowsBothReturnedRoots,SMT
<1>. DEFINE slot(k) == path[k][1]
            side(k) == path[k+1][2]
            inside(k) == k=0 \/ slot(k) \in 1..plan.count
            pairs == [k \in 1..depth |-> <<nodes.original[slot(k)],nodes.value[slot(k)]>>]
<1>depth. depth \in Nat /\ depth>0 /\ 1 \in 1..depth /\ depth \in 1..depth
    BY ONLY <1>path,SMT DEF PairedRhsPath
<1>bounds. plan.count \in Nat \ {0} /\ slot(1)=plan.count /\ slot(depth)=n
    BY ONLY <1>path,RootedRhsProjection(plan,nodes,d),SMT DEF PairedRhsPath,RootedRhsProjection,slot
<1>successor. \A k \in 2..depth : PairedRhsChild(plan,nodes,slot(k-1),path[k][2],slot(k))
    BY ONLY <1>path DEF PairedRhsPath,slot
<1>base. inside(0) BY DEF inside
<1>step. \A k \in 1..depth : (\A j \in 0..(k-1) : inside(j)) => inside(k)
    <2>. SUFFICES ASSUME NEW k \in 1..depth, \A j \in 0..(k-1) : inside(j) PROVE inside(k)
        OBVIOUS
    <2>first. CASE k=1 BY ONLY <2>first,<1>bounds,SMT DEF inside
    <2>after. CASE k#1
        <3>prior. k-1 \in 1..depth /\ k-1 \in 0..(k-1) /\ k \in 2..depth
            BY ONLY <2>after,<1>depth,(k \in 1..depth),SMT
        <3>slot. slot(k-1) \in 1..plan.count
            BY ONLY <3>prior,(\A j \in 0..(k-1) : inside(j)),SMT DEF inside
        <3>child. PairedRhsChild(plan,nodes,slot(k-1),path[k][2],slot(k))
            BY ONLY <1>successor,<3>prior,SMT
        <3>. QED BY ONLY <3>slot,<3>child,ReturnedAddSlotsAreInBounds(plan,nodes),SMT
            DEF ReturnedAddSlotsAreInBounds,PairedRhsChild,inside
    <2>. QED BY ONLY <2>first,<2>after,IsaM("blast")
<1>natural. depth \in Nat BY ONLY <1>depth
<1>. HIDE DEF inside
<1>all. \A k \in 0..depth : inside(k)
    BY ONLY <1>natural,<1>base,<1>step,FiniteIndexedPrefixProperty
<1>ends. pairs[1]= <<first.value,second.value>> /\ pairs[depth]= <<nodes.original[n],nodes.value[n]>>
    BY ONLY <1>depth,<1>bounds,<1>path,(d.original=first.value),(d.value=second.value),SMT
        DEF PairedRhsPath,pairs,slot
<1>edges. AuthoredChildPath(pairs,depth)
    <2>. SUFFICES \A k \in 1..(depth-1) : \E j \in 1..Len(pairs[k][1].children) :
            pairs[k+1]=PairedChild(pairs[k],j)
        BY DEF AuthoredChildPath
    <2>. TAKE k \in 1..(depth-1)
    <2>indices. k \in 1..depth /\ k+1 \in 2..depth /\ k+1 \in 1..depth /\ (k+1)-1=k
        BY ONLY <1>depth,(k \in 1..(depth-1)),SMT
    <2>slot. slot(k) \in 1..plan.count
        BY ONLY <1>all,<2>indices,<1>depth,SMT DEF inside
    <2>edge. PairedRhsChild(plan,nodes,slot(k),side(k),slot(k+1))
        BY ONLY <2>indices,<1>successor,SMT DEF side
    <2>side. side(k) \in 1..Len(pairs[k][1].children)
        BY ONLY <2>slot,<2>edge,<2>indices,ReturnedAddSlotsAreInBounds(plan,nodes),SMT
            DEF pairs,PairedRhsChild,ReturnedAddSlotsAreInBounds
    <2>pair. pairs[k+1]=PairedChild(pairs[k],side(k))
        BY ONLY <2>indices,<2>edge,SMT DEF pairs,PairedChild,PairedRhsChild
    <2>. USE <2>side
    <2>. WITNESS side(k) \in 1..Len(pairs[k][1].children)
    <2>. QED BY ONLY <2>pair
<1>loop. SameLoop(fuel,<< <<first.value,second.value>> >>,1,types)
    BY ONLY AcceptedDefine(first,second,types,fuel) DEF AcceptedDefine
<1>guard. PairGuard(pairs[depth],types)
    BY ONLY <1>ends,<1>edges,<1>loop,<1>depth,(fuel \in Nat),AcceptedDefineRhsPreservesEverySelectedOperation,SMT
<1>. QED BY ONLY <1>ends,<1>guard,SMT DEF PairGuard
====
