---- MODULE ReturnedRhsProjection ----
EXTENDS Integers, Sequences, IndexedHistoryRules

PairedRhsChild(plan, nodes, p, side, n) ==
    /\ plan.kinds[p] = "add" /\ side \in 1..2
    /\ n = IF side = 1 THEN plan.left[p] ELSE plan.right[p]
    /\ nodes.original[p].children[side] = nodes.original[n]
    /\ nodes.value[p].children[side] = nodes.value[n]

RootedRhsProjection(plan, nodes, d) ==
    /\ plan.count \in Nat \ {0}
    /\ nodes.original[plan.count] = d.original /\ nodes.value[plan.count] = d.value
    /\ \A n \in 1..(plan.count-1) : \E p \in (n+1)..plan.count, side \in 1..2 :
           PairedRhsChild(plan,nodes,p,side,n)

PairedRhsPath(plan,nodes,d,n,depth,path) ==
    /\ depth \in Nat \ {0}
    /\ path[1][1] = plan.count /\ path[depth][1] = n
    /\ nodes.original[path[1][1]] = d.original /\ nodes.value[path[1][1]] = d.value
    /\ \A k \in 2..depth :
           PairedRhsChild(plan,nodes,path[k-1][1],path[k][2],path[k][1])

THEOREM AppendingAComparedChildKeepsItsPhysicalPath ==
    ASSUME NEW plan, NEW nodes, NEW d, NEW p, NEW depth, NEW path, NEW side, NEW n,
           PairedRhsPath(plan,nodes,d,p,depth,path), PairedRhsChild(plan,nodes,p,side,n)
    PROVE PairedRhsPath(plan,nodes,d,n,depth+1,HistoryAppend(path,depth,<<n,side>>))
PROOF
<1>. DEFINE extended == HistoryAppend(path,depth,<<n,side>>)
<1>domain. depth \in Nat \ {0} BY ONLY PairedRhsPath(plan,nodes,d,p,depth,path) DEF PairedRhsPath
<1>prefix. \A k \in 1..depth : extended[k]=path[k]
    BY ONLY <1>domain, SMT DEF extended, HistoryAppend
<1>end. /\ extended[depth+1][1]=n /\ extended[depth+1][2]=side /\ extended[depth][1]=p
    BY ONLY <1>prefix,<1>domain,PairedRhsPath(plan,nodes,d,p,depth,path),SMT DEF extended,HistoryAppend,PairedRhsPath
<1>edges. \A k \in 2..(depth+1) :
    PairedRhsChild(plan,nodes,extended[k-1][1],extended[k][2],extended[k][1])
    <2>. TAKE k \in 2..(depth+1)
    <2>old. CASE k<=depth
        BY ONLY <2>old,(k \in 2..(depth+1)),<1>domain,<1>prefix,PairedRhsPath(plan,nodes,d,p,depth,path),SMT
            DEF PairedRhsPath
    <2>last. CASE k>depth
        BY ONLY <2>last,(k \in 2..(depth+1)),<1>domain,<1>end,PairedRhsChild(plan,nodes,p,side,n),SMT
    <2>. QED BY ONLY <1>domain,(k \in 2..(depth+1)),<2>old,<2>last,SMT
<1>. QED BY ONLY <1>domain,<1>prefix,<1>end,<1>edges,PairedRhsPath(plan,nodes,d,p,depth,path),SMT
    DEF PairedRhsPath,extended

THEOREM EveryPhysicalSlotFollowsBothReturnedRoots ==
    ASSUME NEW plan, NEW nodes, NEW d, RootedRhsProjection(plan,nodes,d)
    PROVE \A n \in 1..plan.count : \E depth,path : PairedRhsPath(plan,nodes,d,n,depth,path)
PROOF
<1>. DEFINE size == plan.count
             reached(k) == k=size \/ (\E depth,path : PairedRhsPath(plan,nodes,d,size-k,depth,path))
<1>size. size \in Nat \ {0} BY ONLY RootedRhsProjection(plan,nodes,d) DEF size,RootedRhsProjection
<1>base. PairedRhsPath(plan,nodes,d,size,1,<< <<size,0>> >>)
    BY ONLY RootedRhsProjection(plan,nodes,d), SMT DEF RootedRhsProjection,PairedRhsPath,size
<1>zero. reached(0)
    BY ONLY <1>base,<1>size,SMT DEF reached
<1>step. \A k \in 1..size :
    (\A j \in 0..(k-1) : reached(j)) => reached(k)
    <2>. SUFFICES ASSUME NEW k \in 1..size, \A j \in 0..(k-1) : reached(j) PROVE reached(k)
        OBVIOUS
    <2>empty. CASE k=size
        BY ONLY <2>empty DEF reached
    <2>nonempty. CASE k#size
        <3>range. size-k \in 1..(size-1) BY ONLY <2>nonempty,<1>size,(k \in 1..size),SMT
        <3>parent. PICK p \in (size-k+1)..size, side \in 1..2 :
            PairedRhsChild(plan,nodes,p,side,size-k)
            BY ONLY <3>range,RootedRhsProjection(plan,nodes,d),SMT DEF RootedRhsProjection,size
        <3>previous. /\ size-p \in 0..(k-1) /\ size-p # size /\ size-(size-p)=p
            BY ONLY <3>range,<3>parent,<1>size,(k \in 1..size),SMT
        <3>path. PICK depth,path : PairedRhsPath(plan,nodes,d,p,depth,path)
            BY ONLY <3>previous,(\A j \in 0..(k-1) : reached(j)),SMT DEF reached
        <3>next. PairedRhsPath(plan,nodes,d,size-k,depth+1,HistoryAppend(path,depth,<<size-k,side>>))
            BY ONLY <3>path,<3>parent,AppendingAComparedChildKeepsItsPhysicalPath,SMT
        <3>. QED BY ONLY <3>next,SMT DEF reached
    <2>. QED BY ONLY <2>empty,<2>nonempty,IsaM("blast")
<1>natural. size \in Nat BY ONLY <1>size,SMT
<1>. HIDE DEF reached,size
<1>all. \A k \in 0..size : reached(k)
    BY ONLY <1>natural,<1>zero,<1>step,FiniteIndexedPrefixProperty
<1>. QED
    <2>. TAKE n \in 1..plan.count
    <2>index. /\ size-n \in 0..size /\ size-n # size /\ size-(size-n)=n
        BY ONLY <1>size,(n \in 1..plan.count),SMT DEF size
    <2>instance. reached(size-n) BY ONLY <1>all,<2>index,SMT
    <2>. QED BY ONLY <2>instance,<2>index,SMT DEF reached
====
