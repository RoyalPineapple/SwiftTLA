---- MODULE LocallyCheckedAssignmentReads ----
EXTENDS AtomicPriorReadBindings

\* Bindings are the scheduler's returned names. The input carries only the
\* replay's initial and adjacent update equations and this leaf's local checks.
THEOREM TheCheckedScheduledReadHasItsPrewriteDefinition ==
    ASSUME NEW rows, SupportedAssignmentList(rows), NEW incoming,
           RecordedNameMapsFollowRows(rows,incoming),
           NEW i \in DOMAIN rows, NEW key \in Keys, NEW schedulerName, NEW selected \in 0..(i-1),
           schedulerName = StateExprReplaceReadName(incoming[i],key),
           schedulerName = IF selected=0 THEN key ELSE rows[selected].binding,
           \A j \in 1..(i-1) : rows[j].binding \notin Keys,
           \A p,q \in 1..(i-1) : rows[p].binding=rows[q].binding => p=q
    PROVE LastDirectCopy(rows,i-1,key,selected)
PROOF
<1>. DEFINE prefix == i-1
             expected == StateExprReplaceReadName(incoming[i],key)
<1>shape. /\ Len(rows) \in Nat /\ prefix \in 0..Len(rows)
    BY ONLY SupportedAssignmentList(rows),(i \in DOMAIN rows),SMT DEF SupportedAssignmentList,prefix
<1>before. incoming[i] = PriorRootNames(rows,prefix)
    <2>maps. \A p \in 0..Len(rows) : incoming[p+1] = PriorRootNames(rows,p)
        BY ONLY SupportedAssignmentList(rows),RecordedNameMapsFollowRows(rows,incoming),
            ActualIncomingNameMapsFollowTheStrictlyPriorWrites,SMT
    <2>at. incoming[prefix+1] = PriorRootNames(rows,prefix)
        BY ONLY <1>shape,<2>maps,IsaM("blast"),SMT
    <2>natural. i \in Nat
        BY ONLY SupportedAssignmentList(rows),(i \in DOMAIN rows),SMT DEF SupportedAssignmentList
    <2>index. prefix+1=i
        BY ONLY <2>natural,SMT DEF prefix
    <2>. QED BY ONLY <2>at,<2>index,SMT
<1>allWriters. \A pre \in 0..Len(rows) : \E writer \in 0..pre : LastDirectCopy(rows,pre,key,writer)
    BY ONLY <1>shape,EveryFiniteCopyPrefixHasALastWriter,IsaM("blast"),SMTT(25)
<1>writer. PICK w \in 0..prefix : LastDirectCopy(rows,prefix,key,w)
    BY ONLY <1>shape,<1>allWriters,IsaM("blast"),SMT
<1>expected. schedulerName = IF w=0 THEN key ELSE rows[w].binding
    <2>name. StateExprReplaceReadName(PriorRootNames(rows,prefix),key) =
                 IF w=0 THEN key ELSE rows[w].binding
        BY ONLY <1>shape,(key \in Keys),<1>writer,PriorRootNameIsTheLastWriterOrTheEntryName,SMT
    <2>. QED BY ONLY <2>name,<1>before,(schedulerName=StateExprReplaceReadName(incoming[i],key)),SMT
<1>selected. schedulerName = IF selected=0 THEN key ELSE rows[selected].binding
    BY ONLY (schedulerName=IF selected=0 THEN key ELSE rows[selected].binding)
<1>equal. selected=w
    <2>entry. CASE w=0
        <3>name. schedulerName=key
            BY ONLY <2>entry,<1>expected,SMT
        <3>capture. CASE selected#0
            <4>slot. selected \in 1..prefix
                BY ONLY <3>capture,(selected \in 0..(i-1)),SMT DEF prefix
            <4>name. schedulerName=rows[selected].binding
                BY ONLY <3>capture,<1>selected,SMT
            <4>. QED BY ONLY <4>slot,<4>name,<3>name,(key \in Keys),
                (\A j \in 1..(i-1) : rows[j].binding \notin Keys),SMT DEF prefix
        <3>zero. CASE selected=0
            BY ONLY <2>entry,<3>zero
        <3>. QED BY ONLY <3>capture,<3>zero,IsaM("blast"),SMT
    <2>later. CASE w#0
        <3>slot. w \in 1..prefix
            BY ONLY <2>later,(w \in 0..prefix),SMT
        <3>name. schedulerName=rows[w].binding
            BY ONLY <2>later,<1>expected,SMT
        <3>entry. CASE selected=0
            BY ONLY <3>entry,<3>slot,<3>name,<1>selected,(key \in Keys),
                (\A j \in 1..(i-1) : rows[j].binding \notin Keys),SMT DEF prefix
        <3>bound. CASE selected#0
            <4>slot. selected \in 1..prefix
                BY ONLY <3>bound,(selected \in 0..(i-1)),SMT DEF prefix
            <4>name. schedulerName=rows[selected].binding
                BY ONLY <3>bound,<1>selected,SMT
            <4>. QED BY ONLY <4>slot,<4>name,<3>slot,<3>name,
                (\A p,q \in 1..(i-1) : rows[p].binding=rows[q].binding => p=q),SMT DEF prefix
        <3>. QED BY ONLY <3>entry,<3>bound,IsaM("blast"),SMT
    <2>. QED BY ONLY <2>entry,<2>later,IsaM("blast"),SMT
<1>. QED BY ONLY <1>writer,<1>equal,SMT DEF prefix
====
