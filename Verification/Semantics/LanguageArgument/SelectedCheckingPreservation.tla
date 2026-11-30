----------------------- MODULE SelectedCheckingPreservation -----------------------
EXTENDS CheckingSelectionCompilerBinding, IndexedHistoryRules

Targets(edges,s) == {e[3] : e \in {t \in edges : t[1] = s}}
FromStates(edges,ss) == {e \in edges : e[1] \in ss}
Members(xs) == {xs[i] : i \in DOMAIN xs}

\* The abstracted insertion and expansion events are indexed independently
\* of backing-array compaction. edgeRows[s] includes existing targets too.
ExhaustedTraversal(states,labels,initial,edges,insertions,expanded,edgeRows) ==
    LET seen == Members(insertions)
    IN /\ insertions \in Seq(states) /\ initial \subseteq seen
       /\ expanded = seen /\ DOMAIN edgeRows = expanded
       /\ \A i \in DOMAIN insertions :
              insertions[i] \in initial \/
              (\E j \in 1..(i-1), label \in labels :
                  <<insertions[j],label,insertions[i]>> \in edges)
       /\ \A s \in expanded :
              /\ edgeRows[s] = FromStates(edges,{s})
              /\ Targets(edgeRows[s],s) \subseteq seen

THEOREM CompleteExpansionsDetermineReachability ==
    ASSUME NEW states, NEW labels, NEW initial \in SUBSET states,
           NEW edges \in SUBSET (states \X labels \X states),
           NEW ins, NEW expanded, NEW rows, ExhaustedTraversal(states,labels,initial,edges,ins,expanded,rows)
    PROVE LET seen == Members(ins)
          IN /\ seen = SourceCheckingReachable(states,labels,initial,edges)
             /\ UNION {rows[s] : s \in expanded} = FromStates(edges,seen)
    PROOF
    <1>. DEFINE reached == SourceCheckingReachable(states,labels,initial,edges)
                seen == Members(ins)
                P(i) == i = 0 \/ ins[i] \in reached
    <1>seeds. initial \subseteq reached
        BY SMT DEF reached, SourceCheckingReachable, CheckingPath
    <1>extend. ASSUME NEW s \in reached, NEW a \in labels, NEW t \in states, <<s,a,t>> \in edges
               PROVE t \in reached
        <2>1. PICK path \in Seq(states) : CheckingPath(states,labels,initial,edges,path) /\ path[Len(path)] = s
            BY DEF reached,SourceCheckingReachable
        <2>2. CheckingPath(states,labels,initial,edges,Append(path,t))
            BY <2>1, SMT DEF CheckingPath,Append
        <2>. QED BY <2>2, SMT DEF reached,SourceCheckingReachable,Append
    <1>base. P(0) BY DEF P
    <1>step. \A i \in 1..Len(ins) : (\A j \in 0..(i-1) : P(j)) => P(i)
        BY <1>seeds,<1>extend, SMT DEF P,ExhaustedTraversal
    <1>sound. seen \subseteq reached BY <1>base,<1>step,FiniteIndexedPrefixProperty, SMT
        DEF P,seen,Members,ExhaustedTraversal
    <1>closed. \A s \in seen : Targets(edges,s) \subseteq seen
        BY SMT DEF seen,ExhaustedTraversal,FromStates,Targets
    <1>paths. ASSUME NEW path \in Seq(states), CheckingPath(states,labels,initial,edges,path)
              PROVE path[Len(path)] \in seen
        <2>. DEFINE Q(i) == i = 0 \/ path[i] \in seen
        <2>1. Q(0) BY DEF Q
        <2>2. \A i \in 1..Len(path) : (\A j \in 0..(i-1) : Q(j)) => Q(i)
            BY <1>closed, SMT DEF Q,seen,ExhaustedTraversal,CheckingPath,Targets
        <2>. QED BY <2>1,<2>2,FiniteIndexedPrefixProperty, SMT DEF Q,CheckingPath
    <1>. QED BY <1>sound,<1>paths, SMT DEF reached,seen,SourceCheckingReachable,ExhaustedTraversal,FromStates

\* auth and out contain the decoded checking inputs, on a common logical
\* state space. edges denotes the step relation, not a dump of visited edges.
InputTypes(states,labels,properties,errors,m) ==
    /\ m.initial \subseteq states /\ m.edges \subseteq states \X labels \X states
    /\ m.selection.invariants \subseteq properties /\ m.selection.reachability \subseteq properties
    /\ m.selection.deadlock \in BOOLEAN /\ m.claims \in [properties -> [states -> BOOLEAN]]
    /\ m.initialErrors \subseteq errors /\ m.history \in Seq(states \X labels \X errors)

\* MachineValidation.swift:620-622, on the executed compaction branch:
\* Array.removeFirst(head) retains the old suffix, and Swift sets head to zero.
\* A logical insertion position includes the number of previously removed
\* cells. Compaction therefore changes neither the next expansion's identity
\* nor the logical end index used by the queue batches below.
THEOREM CompactingPendingPreservesLogicalQueueIndices ==
    ASSUME NEW entries, NEW pending \in Seq(entries),
           NEW head \in 0..Len(pending), NEW removed \in Nat
    PROVE LET kept == SubSeq(pending,head+1,Len(pending))
              nextRemoved == removed+head
          IN /\ Len(kept)=Len(pending)-head
             /\ nextRemoved+Len(kept)=removed+Len(pending)
             /\ \A j \in 1..Len(kept) :
                   /\ kept[j]=pending[head+j]
                   /\ nextRemoved+j=removed+(head+j)
    BY SubSeqProperties,LenProperties,SMT

QueueBatchStorage(states,seeds,batches,ins,rows) ==
    /\ ins \in Seq(states) /\ DOMAIN batches = 0..Len(ins)
    /\ \A i \in DOMAIN batches : batches[i] \in Seq(states)
    /\ Members(batches[0]) = seeds
    /\ \E ends \in [0..Len(ins) -> 0..Len(ins)] :
       /\ ends[0] = Len(batches[0]) /\ ends[Len(ins)] = Len(ins)
       /\ batches[0] = SubSeq(ins,1,ends[0])
       /\ DOMAIN rows = Members(ins)
       /\ \A i \in 1..Len(ins) :
          LET old == ends[i-1]
              prefix == {ins[j] : j \in 1..old}
          IN /\ i <= old /\ ends[i] = old + Len(batches[i])
             /\ batches[i] = SubSeq(ins,old+1,ends[i])
             /\ Members(batches[i]) = Targets(rows[ins[i]],ins[i]) \ prefix

QueueBatches(states,labels,seeds,edges,batches,ins,rows) ==
    /\ QueueBatchStorage(states,seeds,batches,ins,rows)
    /\ \A i \in DOMAIN ins : rows[ins[i]] = FromStates(edges,{ins[i]})

\* Actual MachineValidation.swift source offsets, zero based. The candidate
\* byte loader supplies these tuples as CallerInputByte from the real file.
\* Reviewed Swift interpretation: taken guard returns skip the remaining code;
\* an optional hit binds the existing ID, and insertDiscovered returns its ID.
\* This concerns normally returned inspect calls with no decisive result or
\* throwing observer. It does not model how the visitor obtains its inputs.
NativeInspectionSource(octets) ==
    /\ \A j \in 1..16 : octets[25856+j-1]= <<32, 32, 32, 32, 32, 125, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage1617
    /\ \A j \in 1..16 : octets[25872+j-1]= <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 105, 102, 32, 33, 112>>[j] \* CallerInputPage1618
    /\ \A j \in 1..16 : octets[25888+j-1]= <<101, 114, 109, 105, 116, 116, 101, 100, 32, 123, 10, 32, 32, 32, 32, 32>>[j] \* CallerInputPage1619
    /\ \A j \in 1..16 : octets[26704+j-1]= <<32, 103, 114, 97, 112, 104, 32, 101, 100, 103, 101, 46, 10, 32, 32, 32>>[j] \* CallerInputPage1670
    /\ \A j \in 1..16 : octets[26720+j-1]= <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage1671
    /\ \A j \in 1..16 : octets[26736+j-1]= <<32, 105, 102, 32, 117, 115, 101, 115, 86, 105, 101, 119, 32, 123, 10, 32>>[j] \* CallerInputPage1672
    /\ \A j \in 1..16 : octets[26752+j-1]= <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage1673
    /\ \A j \in 1..16 : octets[26768+j-1]= <<32, 32, 32, 32, 32, 32, 32, 105, 102, 32, 116, 114, 121, 32, 33, 99>>[j] \* CallerInputPage1674
    /\ \A j \in 1..16 : octets[26784+j-1]= <<111, 110, 115, 116, 114, 97, 105, 110, 116, 72, 111, 108, 100, 115, 40, 115>>[j] \* CallerInputPage1675
    /\ \A j \in 1..16 : octets[26800+j-1]= <<117, 99, 99, 101, 115, 115, 111, 114, 41, 32, 123, 10, 32, 32, 32, 32>>[j] \* CallerInputPage1676
    /\ \A j \in 1..16 : octets[27408+j-1]= <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 125, 10, 32, 32, 32, 32>>[j] \* CallerInputPage1714
    /\ \A j \in 1..16 : octets[27424+j-1]= <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage1715
    /\ \A j \in 1..16 : octets[27440+j-1]= <<108, 101, 116, 32, 115, 110, 97, 112, 115, 104, 111, 116, 32, 61, 32, 115>>[j] \* CallerInputPage1716
    /\ \A j \in 1..16 : octets[27456+j-1]= <<117, 99, 99, 101, 115, 115, 111, 114, 46, 115, 110, 97, 112, 115, 104, 111>>[j] \* CallerInputPage1717
    /\ \A j \in 1..16 : octets[27472+j-1]= <<116, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage1718
    /\ \A j \in 1..16 : octets[27488+j-1]= <<32, 32, 32, 32, 32, 32, 108, 101, 116, 32, 118, 97, 108, 117, 101, 32>>[j] \* CallerInputPage1719
    /\ \A j \in 1..16 : octets[27504+j-1]= <<61, 32, 116, 114, 121, 32, 105, 100, 101, 110, 116, 105, 116, 121, 40, 115>>[j] \* CallerInputPage1720
    /\ \A j \in 1..16 : octets[27520+j-1]= <<117, 99, 99, 101, 115, 115, 111, 114, 44, 32, 115, 117, 99, 99, 101, 115>>[j] \* CallerInputPage1721
    /\ \A j \in 1..16 : octets[27536+j-1]= <<115, 111, 114, 76, 101, 118, 101, 108, 41, 10, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage1722
    /\ \A j \in 1..16 : octets[27552+j-1]= <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 108, 101>>[j] \* CallerInputPage1723
    /\ \A j \in 1..16 : octets[27568+j-1]= <<116, 32, 40, 104, 97, 115, 104, 44, 32, 101, 120, 105, 115, 116, 105, 110>>[j] \* CallerInputPage1724
    /\ \A j \in 1..16 : octets[27584+j-1]= <<103, 41, 32, 61, 32, 115, 116, 97, 116, 101, 73, 68, 40, 118, 97, 108>>[j] \* CallerInputPage1725
    /\ \A j \in 1..16 : octets[27600+j-1]= <<117, 101, 41, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage1726
    /\ \A j \in 1..16 : octets[27616+j-1]= <<32, 32, 32, 32, 32, 32, 32, 32, 105, 102, 32, 108, 101, 116, 32, 116>>[j] \* CallerInputPage1727
    /\ \A j \in 1..16 : octets[27632+j-1]= <<97, 114, 103, 101, 116, 32, 61, 32, 101, 120, 105, 115, 116, 105, 110, 103>>[j] \* CallerInputPage1728
    /\ \A j \in 1..16 : octets[27648+j-1]= <<32, 123, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage1729
    /\ \A j \in 1..16 : octets[27664+j-1]= <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 101, 100, 103, 101, 67>>[j] \* CallerInputPage1730
    /\ \A j \in 1..16 : octets[27680+j-1]= <<111, 117, 110, 116, 32, 43, 61, 32, 49, 10, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage1731
    /\ \A j \in 1..16 : octets[27696+j-1]= <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage1732
    /\ \A j \in 1..16 : octets[27712+j-1]= <<32, 32, 116, 114, 121, 32, 101, 109, 105, 116, 69, 118, 101, 110, 116, 40>>[j] \* CallerInputPage1733
    /\ \A j \in 1..16 : octets[27728+j-1]= <<46, 101, 100, 103, 101, 40, 115, 111, 117, 114, 99, 101, 58, 32, 115, 111>>[j] \* CallerInputPage1734
    /\ \A j \in 1..16 : octets[27744+j-1]= <<117, 114, 99, 101, 44, 32, 97, 99, 116, 105, 111, 110, 58, 32, 97, 99>>[j] \* CallerInputPage1735
    /\ \A j \in 1..16 : octets[27760+j-1]= <<116, 105, 111, 110, 44, 32, 116, 97, 114, 103, 101, 116, 58, 32, 116, 97>>[j] \* CallerInputPage1736
    /\ \A j \in 1..16 : octets[27776+j-1]= <<114, 103, 101, 116, 41, 41, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage1737
    /\ \A j \in 1..16 : octets[27792+j-1]= <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 114>>[j] \* CallerInputPage1738
    /\ \A j \in 1..16 : octets[27808+j-1]= <<101, 116, 117, 114, 110, 32, 116, 114, 117, 101, 10, 32, 32, 32, 32, 32>>[j] \* CallerInputPage1739
    /\ \A j \in 1..16 : octets[28464+j-1]= <<10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage1780
    /\ \A j \in 1..16 : octets[28480+j-1]= <<32, 32, 32, 32, 32, 105, 102, 32, 33, 117, 115, 101, 115, 86, 105, 101>>[j] \* CallerInputPage1781
    /\ \A j \in 1..16 : octets[28496+j-1]= <<119, 32, 123, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage1782
    /\ \A j \in 1..16 : octets[28512+j-1]= <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 105, 102, 32, 116>>[j] \* CallerInputPage1783
    /\ \A j \in 1..16 : octets[28528+j-1]= <<114, 121, 32, 33, 99, 111, 110, 115, 116, 114, 97, 105, 110, 116, 72, 111>>[j] \* CallerInputPage1784
    /\ \A j \in 1..16 : octets[28544+j-1]= <<108, 100, 115, 40, 115, 117, 99, 99, 101, 115, 115, 111, 114, 41, 32, 123>>[j] \* CallerInputPage1785
    /\ \A j \in 1..16 : octets[28560+j-1]= <<32, 114, 101, 116, 117, 114, 110, 32, 116, 114, 117, 101, 32, 125, 10, 32>>[j] \* CallerInputPage1786
    /\ \A j \in 1..16 : octets[28576+j-1]= <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage1787
    /\ \A j \in 1..16 : octets[28592+j-1]= <<32, 32, 32, 125, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage1788
    /\ \A j \in 1..16 : octets[28608+j-1]= <<32, 32, 32, 32, 32, 32, 32, 32, 32, 108, 101, 116, 32, 116, 97, 114>>[j] \* CallerInputPage1789
    /\ \A j \in 1..16 : octets[28624+j-1]= <<103, 101, 116, 32, 61, 32, 116, 114, 121, 32, 105, 110, 115, 101, 114, 116>>[j] \* CallerInputPage1790
    /\ \A j \in 1..16 : octets[28640+j-1]= <<68, 105, 115, 99, 111, 118, 101, 114, 101, 100, 40, 115, 117, 99, 99, 101>>[j] \* CallerInputPage1791
    /\ \A j \in 1..16 : octets[28656+j-1]= <<115, 115, 111, 114, 44, 32, 115, 110, 97, 112, 115, 104, 111, 116, 58, 32>>[j] \* CallerInputPage1792
    /\ \A j \in 1..16 : octets[28672+j-1]= <<115, 110, 97, 112, 115, 104, 111, 116, 44, 32, 105, 100, 101, 110, 116, 105>>[j] \* CallerInputPage1793
    /\ \A j \in 1..16 : octets[28688+j-1]= <<116, 121, 58, 32, 118, 97, 108, 117, 101, 44, 32, 104, 97, 115, 104, 58>>[j] \* CallerInputPage1794
    /\ \A j \in 1..16 : octets[28704+j-1]= <<32, 104, 97, 115, 104, 44, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage1795
    /\ \A j \in 1..16 : octets[28720+j-1]= <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 108>>[j] \* CallerInputPage1796
    /\ \A j \in 1..16 : octets[28736+j-1]= <<101, 118, 101, 108, 58, 32, 115, 117, 99, 99, 101, 115, 115, 111, 114, 76>>[j] \* CallerInputPage1797
    /\ \A j \in 1..16 : octets[28752+j-1]= <<101, 118, 101, 108, 44, 32, 105, 110, 105, 116, 105, 97, 108, 58, 32, 102>>[j] \* CallerInputPage1798
    /\ \A j \in 1..16 : octets[28768+j-1]= <<97, 108, 115, 101, 44, 32, 112, 114, 101, 100, 101, 99, 101, 115, 115, 111>>[j] \* CallerInputPage1799
    /\ \A j \in 1..16 : octets[28784+j-1]= <<114, 58, 32, 115, 111, 117, 114, 99, 101, 44, 32, 97, 99, 116, 105, 111>>[j] \* CallerInputPage1800
    /\ \A j \in 1..16 : octets[28800+j-1]= <<110, 58, 32, 97, 99, 116, 105, 111, 110, 41, 10, 32, 32, 32, 32, 32>>[j] \* CallerInputPage1801
    /\ \A j \in 1..16 : octets[28816+j-1]= <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 101>>[j] \* CallerInputPage1802
    /\ \A j \in 1..16 : octets[28832+j-1]= <<100, 103, 101, 67, 111, 117, 110, 116, 32, 43, 61, 32, 49, 10, 32, 32>>[j] \* CallerInputPage1803
    /\ \A j \in 1..16 : octets[28848+j-1]= <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage1804
    /\ \A j \in 1..16 : octets[28864+j-1]= <<32, 32, 116, 114, 121, 32, 101, 109, 105, 116, 69, 118, 101, 110, 116, 40>>[j] \* CallerInputPage1805
    /\ \A j \in 1..16 : octets[28880+j-1]= <<46, 101, 100, 103, 101, 40, 115, 111, 117, 114, 99, 101, 58, 32, 115, 111>>[j] \* CallerInputPage1806
    /\ \A j \in 1..16 : octets[28896+j-1]= <<117, 114, 99, 101, 44, 32, 97, 99, 116, 105, 111, 110, 58, 32, 97, 99>>[j] \* CallerInputPage1807
    /\ \A j \in 1..16 : octets[28912+j-1]= <<116, 105, 111, 110, 44, 32, 116, 97, 114, 103, 101, 116, 58, 32, 116, 97>>[j] \* CallerInputPage1808
    /\ \A j \in 1..16 : octets[28928+j-1]= <<114, 103, 101, 116, 41, 41, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage1809
    /\ \A j \in 1..16 : octets[28944+j-1]= <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 114, 101, 116, 117, 114>>[j] \* CallerInputPage1810
    /\ \A j \in 1..16 : octets[28960+j-1]= <<110, 32, 116, 114, 117, 101, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage1811

NativeInspectedEdges(source,c,usesView) ==
    IF ~c.permitted \/ (usesView /\ ~c.allowed) THEN {}
    ELSE IF c.found THEN {<<source,c.action,c.existing>>}
    ELSE IF ~usesView /\ ~c.allowed THEN {}
    ELSE {<<source,c.action,c.inserted>>}

NativeInspectionTargetsAgree(c,usesView) ==
    /\ c.found \in BOOLEAN /\ c.permitted \in BOOLEAN /\ c.allowed \in BOOLEAN
    /\ (c.found => c.existing=c.target /\ (~usesView => c.allowed))
    /\ (~c.found => c.inserted=c.target)

THEOREM NativeInspectionReportsBothSeenAndFreshAdmittedEdges ==
    ASSUME NEW octets, NativeInspectionSource(octets),
           NEW source, NEW c, NEW usesView \in BOOLEAN,
           NativeInspectionTargetsAgree(c,usesView)
    PROVE NativeInspectedEdges(source,c,usesView)=
            IF c.permitted /\ c.allowed THEN {<<source,c.action,c.target>>} ELSE {}
PROOF
<1>seen. CASE c.found
    BY ONLY <1>seen,(usesView \in BOOLEAN),NativeInspectionTargetsAgree(c,usesView),SMT
       DEF NativeInspectionTargetsAgree,NativeInspectedEdges
<1>fresh. CASE ~c.found
    BY ONLY <1>fresh,(usesView \in BOOLEAN),NativeInspectionTargetsAgree(c,usesView),SMT
       DEF NativeInspectionTargetsAgree,NativeInspectedEdges
<1>. QED BY ONLY <1>seen,<1>fresh,PTL

\* This adapter relates independent admitted labeled edges to callback inputs.
\* The row is built from inspection outputs; no assumed output row equality.
NativeCallbackInputs(edges,ins,usesView,callbacks) ==
    \A s \in Members(ins) :
       /\ \A c \in callbacks[s] : NativeInspectionTargetsAgree(c,usesView)
       /\ {<<s,c.action,c.target>> : c \in {v \in callbacks[s] : v.permitted /\ v.allowed}}=
                FromStates(edges,{s})

NativeCallbackEdgeRows(ins,usesView,callbacks) ==
    [s \in Members(ins) |-> UNION {NativeInspectedEdges(s,c,usesView) : c \in callbacks[s]}]

THEOREM NativeInspectionsSupplyTheCompletedEdgeRows ==
    ASSUME NEW octets, NativeInspectionSource(octets), NEW edges, NEW ins,
           NEW usesView \in BOOLEAN, NEW callbacks,
           NativeCallbackInputs(edges,ins,usesView,callbacks)
    PROVE \A s \in Members(ins) :
              NativeCallbackEdgeRows(ins,usesView,callbacks)[s]=FromStates(edges,{s})
PROOF
<1>. TAKE s \in Members(ins)
<1>inputs. /\ \A c \in callbacks[s] : NativeInspectionTargetsAgree(c,usesView)
           /\ {<<s,c.action,c.target>> : c \in {v \in callbacks[s] : v.permitted /\ v.allowed}}=
                    FromStates(edges,{s})
    BY ONLY NativeCallbackInputs(edges,ins,usesView,callbacks),(s \in Members(ins)),SMT DEF NativeCallbackInputs
<1>output. \A c \in callbacks[s] : NativeInspectedEdges(s,c,usesView)=
               IF c.permitted /\ c.allowed THEN {<<s,c.action,c.target>>} ELSE {}
    BY ONLY <1>inputs,NativeInspectionSource(octets),(usesView \in BOOLEAN),
            NativeInspectionReportsBothSeenAndFreshAdmittedEdges,SMT
<1>. DEFINE row == NativeCallbackEdgeRows(ins,usesView,callbacks)[s]
            admitted == {c \in callbacks[s] : c.permitted /\ c.allowed}
            expected == {<<s,c.action,c.target>> : c \in admitted}
<1>row. row=UNION {NativeInspectedEdges(s,c,usesView) : c \in callbacks[s]}
    BY ONLY (s \in Members(ins)),SMT DEF row,NativeCallbackEdgeRows
<1>sound. row \subseteq expected
    <2>. SUFFICES ASSUME NEW e \in row PROVE e \in expected OBVIOUS
    <2>call. PICK c \in callbacks[s] : e \in NativeInspectedEdges(s,c,usesView)
        BY ONLY <1>row,(e \in row),SMT
    <2>. QED BY ONLY <2>call,<1>output,SMT DEF expected,admitted
<1>complete. expected \subseteq row
    <2>. SUFFICES ASSUME NEW e \in expected PROVE e \in row OBVIOUS
    <2>call. PICK c \in admitted : e= <<s,c.action,c.target>>
        BY ONLY (e \in expected),SMT DEF expected
    <2>reported. e \in NativeInspectedEdges(s,c,usesView)
        BY ONLY <2>call,(c \in admitted),<1>output,SMT DEF admitted
    <2>. QED BY ONLY <2>reported,(c \in admitted),<1>row,SMT DEF admitted
<1>extensional. row=expected
    BY ONLY <1>sound,<1>complete,IsaM("auto"),SMT
<1>selected. expected=FromStates(edges,{s})
    BY ONLY <1>inputs DEF expected,admitted
<1>. QED BY ONLY <1>extensional,<1>selected,SMT DEF row

\* Physical obligation for a normally completed invocation of inspect.
\* stateID determines found for admitted callbacks, and insertDiscovered
\* executes the only pending.append. A logical cursor is the end of pending
\* plus the number of removed cells, so compaction does not affect it.
InsertionPrefix(ins,n) == {ins[i] : i \in 1..n}

NativeCallbackAppendTrace(ins,visits,cursor,old,new) ==
    /\ cursor \in [0..Len(visits) -> 0..Len(ins)]
    /\ cursor[0]=old /\ cursor[Len(visits)]=new
    /\ \A j \in DOMAIN visits :
           LET c == visits[j] before == cursor[j-1]
           IN /\ (c.permitted /\ c.allowed =>
                   (c.found <=> c.target \in InsertionPrefix(ins,before)))
              /\ IF c.permitted /\ c.allowed /\ ~c.found
                 THEN /\ cursor[j]=before+1
                      /\ ins[cursor[j]]=c.target
                 ELSE cursor[j]=before

ReachedCallbackTargets(visits,k) ==
    {visits[j].target : j \in {n \in 1..k : visits[n].permitted /\ visits[n].allowed}}

THEOREM QueueAppendHistoryContainsExactlyFreshCallbackTargets ==
    ASSUME NEW states, NEW ins \in Seq(states), NEW visits, visits \in Seq(Members(visits)),
           NEW old \in 0..Len(ins), NEW new \in 0..Len(ins), NEW cursor,
           NativeCallbackAppendTrace(ins,visits,cursor,old,new)
    PROVE /\ new >= old
          /\ Members(SubSeq(ins,old+1,new)) =
                 ReachedCallbackTargets(visits,Len(visits)) \ InsertionPrefix(ins,old)
PROOF
<1>. DEFINE P(k) ==
                /\ cursor[k]>=old
                /\ {ins[i] : i \in (old+1)..cursor[k]} =
                       ReachedCallbackTargets(visits,k) \ InsertionPrefix(ins,old)
<1>base. P(0)
    BY ONLY NativeCallbackAppendTrace(ins,visits,cursor,old,new),SMT
       DEF P,NativeCallbackAppendTrace,ReachedCallbackTargets
<1>length. Len(visits) \in Nat /\ Len(ins) \in Nat
    BY ONLY (visits \in Seq(Members(visits))),(ins \in Seq(states)),LenProperties,SMT
<1>advance. \A k \in 1..Len(visits) : (\A j \in 0..(k-1) : P(j)) => P(k)
    <2>. TAKE k \in 1..Len(visits)
    <2>. SUFFICES ASSUME \A j \in 0..(k-1) : P(j)
                 PROVE P(k)
        OBVIOUS
    <2>. DEFINE b == cursor[k-1] c == visits[k]
                seen == InsertionPrefix(ins,old)
                appended == {ins[i] : i \in (old+1)..b}
                reached == ReachedCallbackTargets(visits,k-1)
    <2>prev. /\ b>=old /\ appended=reached \ seen
        BY ONLY (k \in 1..Len(visits)),(\A j \in 0..(k-1) : P(j)),SMT
           DEF P,b,appended,reached,seen
    <2>prior. k-1 \in 0..Len(visits)
        BY ONLY (k \in 1..Len(visits)),<1>length,SMT
    <2>bounds. b \in 0..Len(ins)
        BY ONLY <2>prior,NativeCallbackAppendTrace(ins,visits,cursor,old,new),SMT
            DEF NativeCallbackAppendTrace,b
    <2>integer. b \in Nat /\ old \in Nat
        BY ONLY <2>bounds,(old \in 0..Len(ins)),<1>length,SMT
    <2>interval. 1..b = (1..old) \cup ((old+1)..b)
        <3>forward. \A j \in 1..b : j \in (1..old) \cup ((old+1)..b)
            <4>. TAKE j \in 1..b
            <4>bounds. j \in Int /\ 1<=j /\ j<=b
                BY ONLY (j \in 1..b),<2>integer,SMT
            <4>left. CASE j<=old
                BY ONLY <4>left,<4>bounds,<2>integer,IsaM("auto"),SMT
            <4>right. CASE ~(j<=old)
                <5>after. old+1<=j
                    BY ONLY <4>right,<4>bounds,<2>integer,SMT
                <5>. QED BY ONLY <5>after,<4>bounds,<2>integer,IsaM("auto"),SMT
            <4>. QED BY ONLY <4>left,<4>right,PTL
        <3>reverse. \A j \in (1..old) \cup ((old+1)..b) : j \in 1..b
            <4>. TAKE j \in (1..old) \cup ((old+1)..b)
            <4>left. CASE j \in 1..old
                <5>bounds. j \in Int /\ 1<=j /\ j<=old
                    BY ONLY <4>left,<2>integer,SMT
                <5>upper. j<=b
                    BY ONLY <5>bounds,<2>integer,<2>prev,SMT
                <5>. QED BY ONLY <5>bounds,<5>upper,<2>integer,IsaM("auto"),SMT
            <4>right. CASE j \in (old+1)..b
                <5>bounds. j \in Int /\ old+1<=j /\ j<=b
                    BY ONLY <4>right,<2>integer,SMT
                <5>minimum. 1<=j
                    BY ONLY <5>bounds,<2>integer,SMT
                <5>. QED BY ONLY <5>bounds,<5>minimum,<2>integer,IsaM("auto"),SMT
            <4>. QED BY ONLY (j \in (1..old) \cup ((old+1)..b)),<4>left,<4>right,IsaM("blast")
        <3>. QED BY ONLY <3>forward,<3>reverse,IsaM("blast")
    <2>union. InsertionPrefix(ins,b)=seen \cup appended
        BY ONLY <2>interval,IsaM("auto") DEF InsertionPrefix,seen,appended
    <2>admitted. CASE c.permitted /\ c.allowed
        <3>found. CASE c.found
            BY ONLY <3>found,<2>admitted,<2>union,<2>prev,NativeCallbackAppendTrace(ins,visits,cursor,old,new),
                visits \in Seq(Members(visits)),(k \in 1..Len(visits)),SMT
                DEF NativeCallbackAppendTrace,ReachedCallbackTargets,P,c,b,seen,reached,appended
        <3>fresh. CASE ~c.found
            BY ONLY <3>fresh,<2>admitted,<2>union,<2>prev,NativeCallbackAppendTrace(ins,visits,cursor,old,new),
                visits \in Seq(Members(visits)),(k \in 1..Len(visits)),SMT
                DEF NativeCallbackAppendTrace,ReachedCallbackTargets,P,c,b,seen,reached,appended
        <3>. QED BY ONLY <3>found,<3>fresh,PTL
    <2>excluded. CASE ~(c.permitted /\ c.allowed)
        BY ONLY <2>excluded,<2>prev,NativeCallbackAppendTrace(ins,visits,cursor,old,new),
            visits \in Seq(Members(visits)),(k \in 1..Len(visits)),SMT
            DEF NativeCallbackAppendTrace,ReachedCallbackTargets,P,c,b,seen,reached,appended
    <2>. QED BY ONLY <2>admitted,<2>excluded,PTL
<1>count. Len(visits) \in Nat
    BY ONLY <1>length,PTL
<1>induction. \A k \in 0..Len(visits) : P(k)
    BY ONLY <1>count,<1>base,<1>advance,FiniteIndexedPrefixProperty,Isa
<1>terminal. /\ new >= old
              /\ {ins[i] : i \in (old+1)..new} = ReachedCallbackTargets(visits,Len(visits)) \ InsertionPrefix(ins,old)
    BY ONLY <1>length,<1>induction,NativeCallbackAppendTrace(ins,visits,cursor,old,new),SMT DEF P,NativeCallbackAppendTrace
<1>slice. /\ DOMAIN SubSeq(ins,old+1,new) = 1..(new-old)
           /\ \A i \in 1..(new-old) : SubSeq(ins,old+1,new)[i]=ins[old+i]
    BY ONLY (ins \in Seq(states)),(old \in 0..Len(ins)),(new \in 0..Len(ins)),<1>terminal,
        SubSeqProperties,LenProperties,SMT
<1>members. Members(SubSeq(ins,old+1,new)) = {ins[i] : i \in (old+1)..new}
    <2>. DEFINE sub == SubSeq(ins,old+1,new)
    <2>forward. \A x \in Members(sub) : x \in {ins[i] : i \in (old+1)..new}
        <3>. TAKE x \in Members(sub)
        <3>chosen. PICK i \in DOMAIN sub : x=sub[i]
            BY ONLY (x \in Members(sub)),IsaM("auto") DEF Members
        <3>index. old+i \in (old+1)..new
            BY ONLY <3>chosen,<1>slice,(i \in DOMAIN sub),SMT DEF sub
        <3>value. x=ins[old+i]
            BY ONLY <3>chosen,<1>slice,(i \in DOMAIN sub),SMT DEF sub
        <3>. QED BY ONLY <3>index,<3>value,IsaM("auto")
    <2>reverse. \A x \in {ins[i] : i \in (old+1)..new} : x \in Members(sub)
        <3>. TAKE x \in {ins[i] : i \in (old+1)..new}
        <3>chosen. PICK j \in (old+1)..new : x=ins[j]
            BY ONLY (x \in {ins[i] : i \in (old+1)..new}),IsaM("auto")
        <3>index. j-old \in DOMAIN sub
            BY ONLY <3>chosen,<1>slice,(old \in 0..Len(ins)),SMT DEF sub
        <3>value. x=sub[j-old]
            BY ONLY <3>chosen,<3>index,<1>slice,SMT DEF sub
        <3>. QED BY ONLY <3>index,<3>value,IsaM("auto") DEF Members
    <2>. QED BY ONLY <2>forward,<2>reverse,IsaM("blast") DEF sub
<1>. QED BY ONLY <1>terminal,<1>members,SMT

NativeQueueBatches(ins,ends) ==
    [i \in 0..Len(ins) |-> IF i=0 THEN SubSeq(ins,1,ends[0])
                          ELSE SubSeq(ins,ends[i-1]+1,ends[i])]

\* ends[i] is seen.count after the i-th complete visitor. cursor[i] gives
\* the logical append counts observed during that actual visitor's callbacks.
\* Both must be supplied from the actual run before applying the induction.
NativeQueueOperationTrace(states,seeds,ins,ends,visits,cursors,callbacks) ==
    /\ ins \in Seq(states)
    /\ ends \in [0..Len(ins) -> 0..Len(ins)] /\ ends[Len(ins)]=Len(ins)
    /\ InsertionPrefix(ins,ends[0])=seeds
    /\ \A i \in DOMAIN ins :
           /\ i <= ends[i-1]
           /\ visits[i] \in Seq(callbacks[ins[i]])
           /\ Members(visits[i])=callbacks[ins[i]]
           /\ NativeCallbackAppendTrace(ins,visits[i],cursors[i],ends[i-1],ends[i])

THEOREM ActualAppendRecurrencesSupplyQueueStorage ==
    ASSUME NEW states, NEW seeds, NEW ins, NEW ends, NEW visits, NEW cursors, NEW callbacks,
           NEW usesView \in BOOLEAN, NEW edges,
           NativeQueueOperationTrace(states,seeds,ins,ends,visits,cursors,callbacks),
           NativeCallbackInputs(edges,ins,usesView,callbacks),
           NEW octets, NativeInspectionSource(octets)
    PROVE QueueBatchStorage(states,seeds,NativeQueueBatches(ins,ends),ins,
                             NativeCallbackEdgeRows(ins,usesView,callbacks))
PROOF
<1>. DEFINE b == NativeQueueBatches(ins,ends)
            rows == NativeCallbackEdgeRows(ins,usesView,callbacks)
<1>prefix. \A e \in 0..Len(ins) : Members(SubSeq(ins,1,e))=InsertionPrefix(ins,e)
    BY ONLY NativeQueueOperationTrace(states,seeds,ins,ends,visits,cursors,callbacks),
       SubSeqProperties,LenProperties,SMT DEF NativeQueueOperationTrace,Members,InsertionPrefix
<1>shape. /\ ins \in Seq(states) /\ DOMAIN ins=1..Len(ins)
           /\ DOMAIN b=0..Len(ins) /\ Len(ins) \in Nat
           /\ DOMAIN rows=Members(ins)
           /\ ends \in [0..Len(ins) -> 0..Len(ins)] /\ ends[Len(ins)]=Len(ins)
    BY ONLY NativeQueueOperationTrace(states,seeds,ins,ends,visits,cursors,callbacks),LenProperties,SMT
       DEF NativeQueueOperationTrace,NativeQueueBatches,NativeCallbackEdgeRows,b,rows
<1>seed. /\ b[0] = SubSeq(ins,1,ends[0]) /\ b[0] \in Seq(states)
          /\ Len(b[0]) = ends[0] /\ Members(b[0]) = seeds
    <2>first. b[0]=SubSeq(ins,1,ends[0]) /\ ends[0] \in 0..Len(ins)
        BY ONLY <1>shape,SMT DEF b,NativeQueueBatches
    <2>slice. b[0] \in Seq(states) /\ Len(b[0])=ends[0]
        BY ONLY <2>first,<1>shape,SubSeqProperties,SMT
    <2>seeds. Members(b[0])=seeds
        BY ONLY <2>first,<1>prefix,NativeQueueOperationTrace(states,seeds,ins,ends,visits,cursors,callbacks),
            SMT DEF NativeQueueOperationTrace
    <2>. QED BY ONLY <2>first,<2>slice,<2>seeds,PTL
<1>batch. \A i \in DOMAIN ins :
              /\ i <= ends[i-1]
              /\ b[i] = SubSeq(ins,ends[i-1]+1,ends[i]) /\ b[i] \in Seq(states)
              /\ ends[i]=ends[i-1]+Len(b[i])
              /\ Members(b[i])=Targets(rows[ins[i]],ins[i]) \ InsertionPrefix(ins,ends[i-1])
    <2>. TAKE i \in DOMAIN ins
    <2>. DEFINE old == ends[i-1] new == ends[i] v == visits[i] s == ins[i]
    <2>trace. /\ old \in 0..Len(ins) /\ new \in 0..Len(ins)
              /\ v \in Seq(Members(v)) /\ Members(v)=callbacks[s]
              /\ NativeCallbackAppendTrace(ins,v,cursors[i],old,new)
        BY ONLY NativeQueueOperationTrace(states,seeds,ins,ends,visits,cursors,callbacks),(i \in DOMAIN ins),SMT
           DEF NativeQueueOperationTrace,old,new,v,s
    <2>appended. /\ new>=old
                 /\ Members(SubSeq(ins,old+1,new))=ReachedCallbackTargets(v,Len(v)) \ InsertionPrefix(ins,old)
        BY ONLY <2>trace,NativeQueueOperationTrace(states,seeds,ins,ends,visits,cursors,callbacks),
           QueueAppendHistoryContainsExactlyFreshCallbackTargets,SMT DEF NativeQueueOperationTrace
    <2>row. \A c \in callbacks[s] :
              NativeInspectedEdges(s,c,usesView)=IF c.permitted /\ c.allowed THEN {<<s,c.action,c.target>>} ELSE {}
        BY ONLY (i \in DOMAIN ins),NativeCallbackInputs(edges,ins,usesView,callbacks),NativeInspectionSource(octets),
           (usesView \in BOOLEAN),NativeInspectionReportsBothSeenAndFreshAdmittedEdges,SMT DEF NativeCallbackInputs,Members,s
    <2>targets. Targets(rows[s],s)=ReachedCallbackTargets(v,Len(v))
        BY ONLY <2>trace,<2>row,(i \in DOMAIN ins),SMT
           DEF rows,NativeCallbackEdgeRows,Targets,ReachedCallbackTargets,Members,s
    <2>same. b[i]=SubSeq(ins,old+1,new)
        BY ONLY <1>shape,(i \in DOMAIN ins),SMT DEF b,NativeQueueBatches
    <2>shape. /\ SubSeq(ins,old+1,new) \in Seq(states) /\ Len(SubSeq(ins,old+1,new))=new-old
        BY ONLY <1>shape,<2>trace,<2>appended,SubSeqProperties,SMT
    <2>slice. /\ b[i]=SubSeq(ins,old+1,new) /\ b[i] \in Seq(states) /\ Len(b[i])=new-old
        BY ONLY <2>same,<2>shape,SMT
    <2>live. i <= old
        BY ONLY (i \in DOMAIN ins),NativeQueueOperationTrace(states,seeds,ins,ends,visits,cursors,callbacks),SMT
           DEF NativeQueueOperationTrace,old
    <2>length. new=old+Len(b[i])
        BY ONLY <2>slice,<2>trace,SMT
    <2>members. Members(b[i])=Targets(rows[s],s) \ InsertionPrefix(ins,old)
        BY ONLY <2>slice,<2>appended,<2>targets,SMT
    <2>. QED BY ONLY <2>live,<2>slice,<2>length,<2>members,SMT DEF old,new,s
<1>batches. \A i \in DOMAIN b : b[i] \in Seq(states)
    BY ONLY <1>shape,<1>seed,<1>batch,SMT
<1>witness. \E e :
       /\ e \in [0..Len(ins) -> 0..Len(ins)]
       /\ e[0]=Len(b[0]) /\ e[Len(ins)]=Len(ins)
       /\ b[0]=SubSeq(ins,1,e[0]) /\ DOMAIN rows=Members(ins)
       /\ \A i \in 1..Len(ins) :
              LET old == e[i-1]
              IN /\ i <= old /\ e[i]=old+Len(b[i])
                 /\ b[i]=SubSeq(ins,old+1,e[i])
                 /\ Members(b[i])=Targets(rows[ins[i]],ins[i]) \ InsertionPrefix(ins,old)
    <2>. WITNESS ends
    <2>. QED BY ONLY <1>shape,<1>seed,<1>batch,SMT
<1>. QED BY ONLY <1>shape,<1>seed,<1>batches,<1>witness,SMT DEF QueueBatchStorage,InsertionPrefix


THEOREM QueueBatchesEstablishExhaustedTraversal ==
    ASSUME NEW states, NEW labels, NEW seeds \in SUBSET states,
           NEW edges \in SUBSET (states \X labels \X states),
           NEW b, NEW ins, NEW rows, QueueBatches(states,labels,seeds,edges,b,ins,rows)
    PROVE ExhaustedTraversal(states,labels,seeds,edges,ins,Members(ins),rows)
    PROOF
    <1>1. PICK e \in [0..Len(ins) -> 0..Len(ins)] :
          /\ e[0] = Len(b[0]) /\ e[Len(ins)] = Len(ins) /\ b[0] = SubSeq(ins,1,e[0])
          /\ \A i \in DOMAIN ins :
                /\ i <= e[i-1] /\ e[i] = e[i-1]+Len(b[i])
                /\ b[i] = SubSeq(ins,e[i-1]+1,e[i])
                /\ Members(b[i]) = Targets(rows[ins[i]],ins[i]) \ {ins[j] : j \in 1..e[i-1]}
        BY DEF QueueBatches,QueueBatchStorage
    <1>. DEFINE P(k) == \A j \in 1..e[k] :
          ins[j] \in seeds \/ \E h \in 1..(j-1), a \in labels : <<ins[h],a,ins[j]>> \in edges
    <1>2. P(0) BY <1>1, SMT DEF P,QueueBatches,QueueBatchStorage,Members,SubSeq
    <1>3. ASSUME NEW k \in DOMAIN ins, P(k-1)
          PROVE P(k)
        <2>1. \A j \in (e[k-1]+1)..e[k] : ins[j] \in Members(b[k])
            BY <1>1, SMT DEF Members,SubSeq
        <2>. QED BY <1>1,<2>1, SMT DEF P,Targets,QueueBatches,QueueBatchStorage,FromStates
    <1>4. P(Len(ins)) BY <1>2,<1>3,FiniteIndexedPrefixProperty, SMT DEF QueueBatches,QueueBatchStorage
    <1>5. \A i \in DOMAIN ins : Targets(rows[ins[i]],ins[i]) \subseteq Members(ins)
        BY <1>1, SMT DEF Members,SubSeq,QueueBatches,QueueBatchStorage
    <1>. QED BY <1>1,<1>4,<1>5, SMT DEF P,ExhaustedTraversal,QueueBatches,QueueBatchStorage,Members,SubSeq

THEOREM ExhaustedMachineSuppliesSelectedCheckingParent ==
    ASSUME NEW states, NEW labels, NEW properties, NEW errors, NEW auth, NEW out,
           InputTypes(states,labels,properties,errors,auth), InputTypes(states,labels,properties,errors,out),
           auth.initial = out.initial, auth.initialErrors = out.initialErrors, auth.edges = out.edges,
           auth.selection = out.selection, DOMAIN auth.history = DOMAIN out.history,
           \A i \in DOMAIN auth.history : auth.history[i] = out.history[i],
           \A k \in auth.selection.invariants \cup auth.selection.reachability, s \in states :
              auth.claims[k][s] = out.claims[k][s],
           NEW batches, NEW ins, NEW rows, QueueBatches(states,labels,out.initial,out.edges,batches,ins,rows)
    PROVE LET a == auth.selection
              b == out.selection
          IN SourceCheckingObservation(states,labels,auth.initial,auth.edges,a.invariants,a.reachability,
                    auth.claims,auth.initialErrors,ActionFailureEventSet(auth.history),a.deadlock)
             = GeneratedCheckingObservation(labels,out.initial,out.edges,Members(ins),b.invariants,b.reachability,
                    out.claims,out.initialErrors,ActionFailureEventSet(out.history),b.deadlock)
    BY QueueBatchesEstablishExhaustedTraversal,CompleteExpansionsDetermineReachability,
       ExhaustiveSelectedCheckingWithOrderedActionFailures, SMT DEF InputTypes

THEOREM ExhaustedNativeInspectionSuppliesSelectedCheckingParent ==
    ASSUME NEW states, NEW labels, NEW properties, NEW errors, NEW auth, NEW out,
           InputTypes(states,labels,properties,errors,auth), InputTypes(states,labels,properties,errors,out),
           auth.initial = out.initial, auth.initialErrors = out.initialErrors, auth.edges = out.edges,
           auth.selection = out.selection, DOMAIN auth.history = DOMAIN out.history,
           \A i \in DOMAIN auth.history : auth.history[i] = out.history[i],
           \A k \in auth.selection.invariants \cup auth.selection.reachability, s \in states :
              auth.claims[k][s] = out.claims[k][s],
           NEW octets, NativeInspectionSource(octets), NEW usesView \in BOOLEAN, NEW callbacks,
           NEW batches, NEW ins, NativeCallbackInputs(out.edges,ins,usesView,callbacks),
           QueueBatchStorage(states,out.initial,batches,ins,NativeCallbackEdgeRows(ins,usesView,callbacks))
    PROVE LET a == auth.selection
              b == out.selection
          IN SourceCheckingObservation(states,labels,auth.initial,auth.edges,a.invariants,a.reachability,
                    auth.claims,auth.initialErrors,ActionFailureEventSet(auth.history),a.deadlock)
             = GeneratedCheckingObservation(labels,out.initial,out.edges,Members(ins),b.invariants,b.reachability,
                    out.claims,out.initialErrors,ActionFailureEventSet(out.history),b.deadlock)
PROOF
<1>. DEFINE rows == NativeCallbackEdgeRows(ins,usesView,callbacks)
<1>edgeRows. \A s \in Members(ins) : rows[s]=FromStates(out.edges,{s})
    BY ONLY NativeInspectionSource(octets),(usesView \in BOOLEAN),
            NativeCallbackInputs(out.edges,ins,usesView,callbacks),NativeInspectionsSupplyTheCompletedEdgeRows
       DEF rows
<1>queue. QueueBatches(states,labels,out.initial,out.edges,batches,ins,rows)
    BY ONLY <1>edgeRows,QueueBatchStorage(states,out.initial,batches,ins,NativeCallbackEdgeRows(ins,usesView,callbacks)),SMT
       DEF QueueBatches,Members,rows
<1>. QED BY <1>queue,ExhaustedMachineSuppliesSelectedCheckingParent

\* Constraint checks decide which raw successes enter the graph. Properties
\* may also observe the endpoint of the first excluded edge.
AdmittedEdges(raw,allowed,permit) == {e \in raw : e[3] \in allowed /\ e \in permit}
ProbedStates(seeds,raw,expanded) == seeds \cup {e[3] : e \in FromStates(raw,expanded)}
RawDeadlocks(expanded,raw,failures) ==
    {s \in expanded : Targets(raw,s) = {} /\ ~ (\E f \in failures : f[1] = s)}
SafetyAnswers(signature,claims,probed,deadlocks) ==
    [violated |-> {p \in signature.invariants : \E s \in probed : ~claims[p][s]},
     reached |-> {p \in signature.reachability : \E s \in probed : claims[p][s]},
     deadlock |-> IF signature.deadlock THEN deadlocks # {} ELSE "disabled"]

THEOREM ExhaustedConstrainedChecksIncludeBoundaryProbes ==
    ASSUME NEW states, NEW labels, NEW seeds \in SUBSET states, NEW allowed \in SUBSET states,
           NEW raw \in SUBSET (states \X labels \X states), NEW permit \in SUBSET raw,
           NEW failures, NEW sig, NEW claims, NEW ins, NEW expanded, NEW rows,
           ExhaustedTraversal(states,labels,seeds \cap allowed,AdmittedEdges(raw,allowed,permit),ins,expanded,rows),
           NEW tested, NEW observedDeadlocks,
           tested = seeds \cup UNION {Targets(raw,s) : s \in expanded},
           \A s : (s \in observedDeadlocks) <=>
                (s \in expanded /\ FromStates(raw,{s}) = {} /\ ~ (\E f \in failures : f[1] = s))
    PROVE LET reachable == SourceCheckingReachable(states,labels,seeds \cap allowed,AdmittedEdges(raw,allowed,permit))
          IN SafetyAnswers(sig,claims,tested,observedDeadlocks) =
             SafetyAnswers(sig,claims,ProbedStates(seeds,raw,reachable),RawDeadlocks(reachable,raw,failures))
    BY CompleteExpansionsDetermineReachability, SMT
       DEF ExhaustedTraversal,AdmittedEdges,ProbedStates,Targets,FromStates,RawDeadlocks

SequenceShape(xs) == Len(xs) \in Nat /\ xs = [i \in 1..Len(xs) |-> xs[i]]
LabeledTrace(initial,edges,ss,aa) ==
    /\ SequenceShape(ss) /\ SequenceShape(aa)
    /\ Len(ss) = Len(aa)+1 /\ ss[1] \in initial
    /\ \A i \in 1..Len(aa) : <<ss[i],aa[i],ss[i+1]>> \in edges

\* An inspected boundary endpoint may violate a property without admission.
ProbeTrace(seeds,allowed,raw,permit,ss,aa) ==
    /\ SequenceShape(ss) /\ SequenceShape(aa)
    /\ IF Len(aa) = 0
       THEN Len(ss) = 1 /\ ss[1] \in seeds
       ELSE /\ Len(ss) = Len(aa)+1
            /\ LabeledTrace(seeds \cap allowed,AdmittedEdges(raw,allowed,permit),
                            SubSeq(ss,1,Len(ss)-1),SubSeq(aa,1,Len(aa)-1))
            /\ <<ss[Len(aa)],aa[Len(aa)],ss[Len(ss)]>> \in raw

THEOREM DecisiveEndpointWasActuallyProbed ==
    ASSUME NEW states, NEW labels, NEW ss \in Seq(states), NEW aa \in Seq(labels),
           NEW seeds \in SUBSET states, NEW allowed \in SUBSET states,
           NEW raw \in SUBSET (states \X labels \X states), NEW permit \in SUBSET raw,
           ProbeTrace(seeds,allowed,raw,permit,ss,aa)
    PROVE LET reached == SourceCheckingReachable(states,labels,seeds \cap allowed,AdmittedEdges(raw,allowed,permit))
          IN ss[Len(ss)] \in ProbedStates(seeds,raw,reached)
    PROOF
    <1>zero. CASE Len(aa) = 0 BY <1>zero, SMT DEF ProbeTrace,ProbedStates
    <1>step. CASE Len(aa) > 0
        <2>. DEFINE path == SubSeq(ss,1,Len(ss)-1)
                    edges == AdmittedEdges(raw,allowed,permit)
        <2>1. CheckingPath(states,labels,seeds \cap allowed,edges,path)
            BY <1>step, SMT DEF path,edges,ProbeTrace,LabeledTrace,CheckingPath,SubSeq
        <2>2. ss[Len(aa)] \in SourceCheckingReachable(states,labels,seeds \cap allowed,edges)
            BY <2>1,<1>step, SMT DEF path,SourceCheckingReachable,ProbeTrace,SubSeq
        <2>. QED BY <2>2,<1>step, SMT DEF ProbeTrace,ProbedStates,FromStates,edges
    <1>. QED BY <1>zero,<1>step, SMT

NegatedTargetResult(result) ==
    CASE result = "violated" -> "reached"
      [] result = "satisfied" -> "unreachable"
      [] OTHER -> "unavailable"

THEOREM CheckingANegatedTargetUsesTheExistentialPolarity ==
    ASSUME NEW domain, domain # {}, NEW holds \in [domain -> BOOLEAN]
    PROVE NegatedTargetResult(IF \A s \in domain : ~holds[s] THEN "satisfied" ELSE "violated")
           = IF \E s \in domain : holds[s] THEN "reached" ELSE "unreachable"
    BY SMT DEF NegatedTargetResult

\* Each entry in traces represents one actual onTrace callback. A trace
\* that ends on a rejected boundary has a probe witness for its last step.
SampleShape(t,seeds,allowed,raw,permit,maxDepth) ==
    /\ SequenceShape(t.states) /\ SequenceShape(t.actions)
    /\ t.stop \in {"maximumDepth","deadEnd","safetyWitness","deadlockWitness","temporalWitness"}
    /\ Len(t.actions) <= maxDepth
    /\ t.result = (IF t.stop \in {"maximumDepth","deadEnd"} THEN "inconclusive" ELSE "counterexample")
    /\ IF t.stop = "safetyWitness"
       THEN ProbeTrace(seeds,allowed,raw,permit,t.states,t.actions)
       ELSE LabeledTrace(seeds \cap allowed,AdmittedEdges(raw,allowed,permit),t.states,t.actions)
    /\ (t.stop = "maximumDepth" => Len(t.actions) = maxDepth)
    /\ (t.stop = "deadEnd" =>
          Targets(AdmittedEdges(raw,allowed,permit),t.states[Len(t.states)]) = {})

SampleBatch(traces,requested,maxDepth,seeds,allowed,raw,permit) ==
    /\ SequenceShape(traces)
    /\ requested \in Nat \ {0} /\ maxDepth \in Nat \ {0}
    /\ Len(traces) \in 1..requested
    /\ \A i \in DOMAIN traces : SampleShape(traces[i],seeds,allowed,raw,permit,maxDepth)
    /\ \A i \in 1..(Len(traces)-1) : traces[i].result = "inconclusive"
    /\ (Len(traces) < requested => traces[Len(traces)].result # "inconclusive")

\* labels include arguments and the choice identity when the witness promises it.
LassoWalk(initial,edges,w) ==
    /\ LabeledTrace(initial,edges,w.prefix,w.prefixLabels)
    /\ LabeledTrace({w.prefix[Len(w.prefix)]},edges,w.cycle,w.cycleLabels)
    /\ Len(w.cycleLabels) > 0 /\ w.cycle[Len(w.cycle)] = w.cycle[1]
FairLoop(w,obligations,kind,Enabled(_, _),Taken(_, _, _, _)) ==
    \A ob \in obligations :
      LET positions == 1..Len(w.cycleLabels)
          enabled == {i \in positions : Enabled(ob,w.cycle[i])}
          taken == {i \in positions : Taken(ob,w.cycle[i],w.cycleLabels[i],w.cycle[i+1])}
      IN /\ kind[ob] \in {"weak","strong"}
         /\ ((IF kind[ob] = "weak" THEN enabled = positions ELSE enabled # {}) => taken # {})

\* For a selected finite-state temporal obligation, connect its accepting
\* cycle test to the independent violation language in both directions.
VisitedEnabled(w,ob,Enabled(_,_)) ==
    {i \in DOMAIN w.cycle : Enabled(ob,w.cycle[i])}
VisitedDisabled(w,ob,Enabled(_,_)) ==
    {i \in DOMAIN w.cycle : ~Enabled(ob,w.cycle[i])}
TraversedScope(w,ob,Taken(_,_,_,_)) ==
    {i \in DOMAIN w.cycleLabels : Taken(ob,w.cycle[i],w.cycleLabels[i],w.cycle[i+1])}

THEOREM ClosingCycleFlagsGiveExactlyTheSelectedFairness ==
    ASSUME NEW s, NEW l, NEW w, w.cycle \in Seq(s), w.cycleLabels \in Seq(l),
           Len(w.cycleLabels)>0, Len(w.cycle)=Len(w.cycleLabels)+1,
           w.cycle[1]=w.cycle[Len(w.cycle)], NEW obs,
           NEW kind \in [obs -> {"weak","strong"}], NEW En(_,_), NEW Hit(_,_,_,_)
    PROVE FairLoop(w,obs,kind,En,Hit) <=>
          (\A ob \in obs :
              TraversedScope(w,ob,Hit) # {} \/
              IF kind[ob]="strong" THEN VisitedEnabled(w,ob,En)={}
              ELSE VisitedDisabled(w,ob,En)#{})
    BY SMT DEF FairLoop,TraversedScope,VisitedEnabled,VisitedDisabled

THEOREM PruningAStrongScopeKeepsEveryUntakenFairCycle ==
    ASSUME NEW states, NEW labels, NEW w, w.cycle \in Seq(states), w.cycleLabels \in Seq(labels),
           Len(w.cycleLabels)>0, Len(w.cycle)=Len(w.cycleLabels)+1,
           w.cycle[1]=w.cycle[Len(w.cycle)], NEW obs, NEW ob \in obs,
           NEW kind \in [obs -> {"weak","strong"}], NEW En(_,_), NEW Hit(_,_,_,_),
           FairLoop(w,obs,kind,En,Hit), TraversedScope(w,ob,Hit)={}
    PROVE IF kind[ob]="strong" THEN \A i \in DOMAIN w.cycle : ~En(ob,w.cycle[i])
          ELSE \E i \in DOMAIN w.cycle : ~En(ob,w.cycle[i])
    BY ClosingCycleFlagsGiveExactlyTheSelectedFairness, SMT DEF VisitedEnabled,VisitedDisabled

CycleStart(root,required,scopes,En(_,_)) ==
    [state |-> root, required |-> root \in required, taken |-> {},
     enabled |-> {o \in scopes : En(o,root)}, disabled |-> {o \in scopes : ~En(o,root)}]
CycleNext(c,e,required,scopes,En(_,_),Hit(_,_,_,_)) ==
    [state |-> e[3],required |-> c.required \/ e[3] \in required,
     taken |-> c.taken \cup {o \in scopes : Hit(o,e[1],e[2],e[3])},
     enabled |-> c.enabled \cup {o \in scopes : En(o,e[3])},
     disabled |-> c.disabled \cup {o \in scopes : ~En(o,e[3])}]
ClosingKey(c,root,required,scopes,kind) ==
    /\ c.state=root /\ (required={} \/ c.required)
    /\ \A o \in scopes : o \in c.taken \/ IF kind[o]="strong" THEN o \notin c.enabled ELSE o \in c.disabled
CycleKeyAt(w,j,required,scopes,En(_,_),Hit(_,_,_,_)) ==
    [state |-> w.cycle[j+1],
     required |-> \E i \in 1..(j+1) : w.cycle[i] \in required,
     taken |-> {o \in scopes : \E i \in 1..j : Hit(o,w.cycle[i],w.cycleLabels[i],w.cycle[i+1])},
     enabled |-> {o \in scopes : \E i \in 1..(j+1) : En(o,w.cycle[i])},
     disabled |-> {o \in scopes : \E i \in 1..(j+1) : ~En(o,w.cycle[i])}]
ClosedCycleTrials(expanded,root,required,scopes,kind,edges,En(_,_),Hit(_,_,_,_)) ==
    /\ CycleStart(root,required,scopes,En) \in expanded
    /\ \A c \in expanded : \A e \in FromStates(edges,{c.state}) :
        LET next == CycleNext(c,e,required,scopes,En,Hit)
        IN next \in expanded /\ ~ClosingKey(next,root,required,scopes,kind)

THEOREM ExhaustedCycleKeyTrialsExcludeAFairReturn ==
    ASSUME NEW initial, NEW graph, NEW w, LassoWalk(initial,graph,w),
           NEW required, NEW scopes, NEW kind \in [scopes -> {"weak","strong"}],
           NEW En(_,_), NEW Hit(_,_,_,_), FairLoop(w,scopes,kind,En,Hit),
           required={} \/ (\E j \in DOMAIN w.cycleLabels : w.cycle[j] \in required),
           NEW edges, \A j \in DOMAIN w.cycleLabels : <<w.cycle[j],w.cycleLabels[j],w.cycle[j+1]>> \in edges,
           NEW expanded
    PROVE ~ClosedCycleTrials(expanded,w.cycle[1],required,scopes,kind,edges,En,Hit)
    PROOF
    <1>1. SUFFICES ASSUME ClosedCycleTrials(expanded,w.cycle[1],required,scopes,kind,edges,En,Hit) PROVE FALSE BY SMT
    <1>. DEFINE K(j) == CycleKeyAt(w,j,required,scopes,En,Hit)
                E(j) == <<w.cycle[j],w.cycleLabels[j],w.cycle[j+1]>>
                P(j) == K(j) \in expanded /\ (j>0 => ~ClosingKey(K(j),w.cycle[1],required,scopes,kind))
                n == Len(w.cycleLabels)
    <1>2. P(0) BY SMT DEF P,K,ClosedCycleTrials,CycleStart,CycleKeyAt
    <1>3. \A j \in 1..n : K(j)=CycleNext(K(j-1),E(j),required,scopes,En,Hit)
        BY SMT DEF K,E,CycleNext,CycleKeyAt
    <1>4. \A j \in 1..n : P(j-1) => P(j)
        BY <1>3, SMT DEF P,K,E,ClosedCycleTrials,FromStates,CycleKeyAt,n,LassoWalk,LabeledTrace,SequenceShape
    <1>5. P(n) BY <1>2,<1>4,FiniteIndexedPrefixProperty, SMT DEF n
    <1>6. ClosingKey(K(n),w.cycle[1],required,scopes,kind)
        BY SMT DEF K,n,CycleKeyAt,ClosingKey,LassoWalk,LabeledTrace,FairLoop,SequenceShape
    <1>. QED BY <1>5,<1>6, SMT DEF n,P,LassoWalk

UnboundedTimes(T) == \A n \in Nat : \E i \in T : i>=n
FiniteCeiling(values) == CHOOSE n \in Nat : \A i \in DOMAIN values : values[i]<=n
THEOREM AnyFiniteListOfTimesHasACeiling ==
    ASSUME NEW xs \in Seq(Nat)
    PROVE /\ FiniteCeiling(xs) \in Nat
          /\ \A i \in DOMAIN xs : xs[i]<=FiniteCeiling(xs)
    PROOF
    <1>. DEFINE P(k) == \E n \in Nat : \A i \in 1..k : xs[i]<=n
    <1>1. P(0) BY SMT DEF P
    <1>2. ASSUME NEW k \in DOMAIN xs, P(k-1) PROVE P(k)
        <2>1. PICK n \in Nat : \A i \in 1..(k-1) : xs[i]<=n BY DEF P
        <2>. QED BY <2>1, SMT DEF P
    <1>. QED BY <1>1,<1>2,FiniteIndexedPrefixProperty, SMT DEF P,FiniteCeiling

RunSlice(s,a,m,n) ==
    [prefix |-> [i \in 1..(m+1) |-> s[i-1]],
     prefixLabels |-> [i \in 1..m |-> a[i-1]],
     cycle |-> [i \in 1..(n-m+1) |-> s[m+i-1]],
     cycleLabels |-> [i \in 1..(n-m) |-> a[m+i-1]]]
SelectedFairTimes(O,kinds,E,H) ==
    \A ob \in O :
        IF kinds[ob]="strong" THEN UnboundedTimes(E[ob]) => UnboundedTimes(H[ob])
        ELSE UnboundedTimes(Nat \ E[ob]) \/ UnboundedTimes(H[ob])

THEOREM FairRecurringViolationsHaveConcreteLoopWitnesses ==
    ASSUME NEW states, NEW labels, NEW vs \in Seq(states),
           NEW s \in [Nat -> states], NEW a \in [Nat -> labels],
           NEW seeds, s[0] \in seeds, NEW edges,
           \A i \in Nat : <<s[i],a[i],s[i+1]>> \in edges,
           states=Members(vs), NEW scopes, NEW obs \in Seq(scopes), Members(obs)=scopes,
           NEW kinds \in [scopes -> {"weak","strong"}], NEW En(_,_), NEW Hit(_,_,_,_),
           NEW bad \in SUBSET states, UnboundedTimes({i \in Nat : s[i] \in bad}),
           SelectedFairTimes(scopes,kinds,
             [ob \in scopes |-> {i \in Nat : En(ob,s[i])}],
             [ob \in scopes |-> {i \in Nat : Hit(ob,s[i],a[i],s[i+1])}])
    PROVE \E w : LassoWalk(seeds,edges,w) /\ FairLoop(w,scopes,kinds,En,Hit) /\
                 \E j \in DOMAIN w.cycleLabels : w.cycle[j] \in bad
    PROOF
    <1>. DEFINE E(ob) == {i \in Nat : En(ob,s[i])}
                H(ob) == {i \in Nat : Hit(ob,s[i],a[i],s[i+1])}
                cutoff(T) == CHOOSE n \in Nat : \A i \in T : i<n
                restricted(ob) == kinds[ob]="strong" /\ ~UnboundedTimes(H(ob))
                limits == [j \in DOMAIN obs |-> IF restricted(obs[j]) THEN cutoff(E(obs[j])) ELSE 0]
    <1>1. PICK v \in states : UnboundedTimes({i \in Nat : s[i]=v})
        <2>1. SUFFICES ASSUME \A v \in states : ~UnboundedTimes({i \in Nat : s[i]=v}) PROVE FALSE BY SMT
        <2>. DEFINE bounds == [j \in DOMAIN vs |-> cutoff({i \in Nat : s[i]=vs[j]})]
        <2>2. bounds \in Seq(Nat) /\ \A j \in DOMAIN vs : s[FiniteCeiling(bounds)]#vs[j]
            BY AnyFiniteListOfTimesHasACeiling, SMT DEF bounds,cutoff,UnboundedTimes
        <2>. QED BY <2>2, SMT DEF Members,FiniteCeiling
    <1>2. limits \in Seq(Nat) /\ \A ob \in scopes : restricted(ob) =>
              \A t \in E(ob) : t<FiniteCeiling(limits)
        BY AnyFiniteListOfTimesHasACeiling, SMT DEF SelectedFairTimes,limits,restricted,UnboundedTimes,cutoff,E,H,Members
    <1>3. PICK m \in Nat : s[m]=v /\ m>=FiniteCeiling(limits)
        BY <1>1,<1>2,AnyFiniteListOfTimesHasACeiling, SMT DEF UnboundedTimes,FiniteCeiling
    <1>. DEFINE times(ob) == IF UnboundedTimes(H(ob)) THEN H(ob)
                              ELSE IF kinds[ob]="weak" THEN Nat \ E(ob) ELSE Nat
                witnesses == [j \in DOMAIN obs |-> CHOOSE i \in times(obs[j]) : i>=m]
    <1>4. witnesses \in Seq(Nat) /\ \A j \in DOMAIN obs : witnesses[j]>=m /\ witnesses[j] \in times(obs[j])
        BY SMT DEF SelectedFairTimes,UnboundedTimes,times,witnesses,E,H,Members
    <1>5. PICK b \in Nat : b>=m /\ s[b] \in bad BY DEF UnboundedTimes
    <1>6. PICK n \in Nat : s[n]=v /\ n>b /\ n>FiniteCeiling(witnesses)
        BY <1>1,<1>4,<1>5,AnyFiniteListOfTimesHasACeiling, SMT DEF UnboundedTimes,FiniteCeiling
    <1>7. LassoWalk(seeds,edges,RunSlice(s,a,m,n))
        BY <1>3,<1>5,<1>6, SMT DEF RunSlice,LassoWalk,LabeledTrace,SequenceShape
    <1>8. FairLoop(RunSlice(s,a,m,n),scopes,kinds,En,Hit)
        BY <1>2,<1>3,<1>4,<1>5,<1>6,AnyFiniteListOfTimesHasACeiling, SMT
           DEF FairLoop,RunSlice,times,restricted,E,H,Members
    <1>. QED BY <1>5,<1>6,<1>7,<1>8, SMT DEF RunSlice

TemporalSearchContract(fairRuns,BadRun(_),candidates,Accept(_),realize,extract) ==
    /\ \A w \in candidates : Accept(w) =>
          realize[w] \in fairRuns /\ BadRun(realize[w])
    /\ \A r \in fairRuns : BadRun(r) =>
          extract[r] \in candidates /\ Accept(extract[r])

THEOREM ExhaustingAcceptingCyclesDecidesTheSelectedObligation ==
    ASSUME NEW runs, NEW Bad(_), NEW candidates, NEW Accept(_), NEW realize, NEW extract,
           TemporalSearchContract(runs,Bad,candidates,Accept,realize,extract)
    PROVE ({w \in candidates : Accept(w)} = {}) <=> (\A r \in runs : ~Bad(r))
    BY SMT DEF TemporalSearchContract

RefinementDefects(seeds,edges,map,abstractInitial,abstractEdges) ==
    [initial |-> {s \in seeds : map[s] \notin abstractInitial},
     steps |-> {e \in edges :
        map[e[1]] # map[e[3]] /\ map[e[3]] \notin Targets(abstractEdges,map[e[1]])}]
THEOREM ADefectFreeStepMappingCoversEachReportedPath ==
    ASSUME NEW states, NEW labels, NEW seeds, NEW edges, NEW map, NEW ai, NEW ae,
           NEW ss \in Seq(states), NEW aa \in Seq(labels), LabeledTrace(seeds,edges,ss,aa),
           RefinementDefects(seeds,edges,map,ai,ae) = [initial |-> {},steps |-> {}]
    PROVE /\ map[ss[1]] \in ai
          /\ \A i \in DOMAIN aa :
              map[ss[i+1]] = map[ss[i]] \/ map[ss[i+1]] \in Targets(ae,map[ss[i]])
    BY SMT DEF RefinementDefects,LabeledTrace

\* Every projected step must lift from the current representative, even if a
\* different member of its class was the one inserted by the visited table.
QuotientSteps(states,raw,quotient,View(_),Label(_, _)) ==
    \A s \in states :
      FromStates(quotient,{View(s)}) =
        {<<View(e[1]),Label(s,e[2]),View(e[3])>> : e \in FromStates(raw,{s})}

THEOREM EachRepresentativeCanLiftTheReportedNextStep ==
    ASSUME NEW states, NEW edges, NEW quotient, NEW View(_), NEW Label(_, _),
           QuotientSteps(states,edges,quotient,View,Label), NEW s \in states,
           NEW a, NEW dest, <<View(s),a,dest>> \in quotient
    PROVE \E e \in edges : e[1] = s /\ Label(s,e[2]) = a /\ View(e[3]) = dest
    BY SMT DEF QuotientSteps,FromStates


\* k is an independently selected declaration (or a distinguished phase
\* check). m contains the authored machine and its selected checking profile.
PhaseCounterStates == {<<0,0>>,<<1,1>>,<<0,2>>}
PhaseCounterEdges == {<<s,"advance",<<1-s[1],s[2]+1>>>> : s \in {x \in PhaseCounterStates : x[2]<2}}
PhaseCounterViewEdges == {<<e[1][1],e[2],e[3][1]>> : e \in PhaseCounterEdges}

THEOREM PhaseViewHasAPathThatCannotBeLifted ==
    LET ss == <<0,1,0,1>>
        aa == <<"advance","advance","advance">>
    IN /\ LabeledTrace({0},PhaseCounterViewEdges,ss,aa)
       /\ ~(\E path \in Seq(PhaseCounterStates) :
                 LabeledTrace({<<0,0>>},PhaseCounterEdges,path,aa) /\
                 [i \in DOMAIN path |-> path[i][1]]=ss)
    PROOF
    <1>1. PhaseCounterEdges={<<<<0,0>>,"advance",<<1,1>>>>,<<<<1,1>>,"advance",<<0,2>>>>}
        BY SMT DEF PhaseCounterEdges,PhaseCounterStates
    <1>2. PhaseCounterViewEdges={<<0,"advance",1>>,<<1,"advance",0>>}
        BY <1>1, SMT DEF PhaseCounterViewEdges
    <1>. QED BY <1>1,<1>2, SMT DEF SequenceShape,LabeledTrace

ProbeAnswer(k,ss,aa,m) ==
    LET finish == ss[Len(ss)]
    IN CASE k \in m.sig.invariants ->
             ProbeTrace(m.seeds,m.allowed,m.raw,m.permit,ss,aa) /\ ~m.claims[k][finish]
         [] k \in m.sig.reachability ->
             ProbeTrace(m.seeds,m.allowed,m.raw,m.permit,ss,aa) /\ m.claims[k][finish]
         [] OTHER -> FALSE
ReachIn(m) == SourceCheckingReachable(m.states,m.labels,m.seeds \cap m.allowed,
                                      AdmittedEdges(m.raw,m.allowed,m.permit))
DeadlockWitness(m,t) ==
    /\ LabeledTrace(m.seeds \cap m.allowed,AdmittedEdges(m.raw,m.allowed,m.permit),t.states,t.actions)
    /\ t.states[Len(t.states)] \in RawDeadlocks(ReachIn(m),m.raw,m.failures)

TraceEdges(t) == {<<t.states[i],t.actions[i],t.states[i+1]>> : i \in DOMAIN t.actions}
CycleInSample(w,t,stutters) ==
    LET sampled == Members(t.states)
        silent == {e \in stutters : e[1] \in sampled /\ e[1] = e[3]}
    IN LassoWalk({t.states[1]},TraceEdges(t) \cup silent,w)
TemporalWitness(m,k,w,BadCycle(_, _),Enabled(_, _),Taken(_, _, _, _)) ==
    /\ LassoWalk(m.seeds \cap m.allowed,m.temporalEdges,w)
    /\ FairLoop(w,m.fairness,m.fairKind,Enabled,Taken)
    /\ BadCycle(k,w)

\* Non-graph verdicts retain their stage. An unavailable result must carry
\* a cause allowed by the request and actually encountered by the decoder.
SelectedClaim(m,k,e,v,BadCycle(_, _),Enabled(_, _),Taken(_, _, _, _)) ==
    /\ e.kind \in m.allowedEvidence[k]
    /\ CASE e.kind = "exhaustion" ->
          LET ans == SafetyAnswers(m.sig,m.claims,ProbedStates(m.seeds,m.raw,ReachIn(m)),
                                   RawDeadlocks(ReachIn(m),m.raw,m.failures))
          IN /\ e.completion = "exhausted" /\ e.assumptionsAccepted
             /\ m.seeds \cap m.allowed # {} /\ m.initialErrors = {}
             /\ ReachableCheckingFailures(ReachIn(m),m.failures) = {}
             /\ v = CASE k \in m.sig.invariants -> IF k \in ans.violated THEN "violated" ELSE "satisfied"
                      [] k \in m.sig.reachability -> IF k \in ans.reached THEN "reached" ELSE "unreachable"
                      [] k = m.deadlockKey /\ m.sig.deadlock -> IF ans.deadlock THEN "violated" ELSE "satisfied"
             /\ (k \in m.sig.invariants \cup m.sig.reachability \/ (k = m.deadlockKey /\ m.sig.deadlock))
        [] e.kind = "decisive" ->
             /\ ProbeAnswer(k,e.trace.states,e.trace.actions,m)
             /\ v = IF k \in m.sig.reachability THEN "reached" ELSE "violated"
        [] e.kind = "sample" ->
             /\ SampleBatch(e.traces,m.traceBudget,m.depthBudget,m.seeds,m.allowed,m.raw,m.permit)
             /\ LET last == e.traces[Len(e.traces)]
                IN CASE v = "inconclusive" -> \A i \in DOMAIN e.traces : e.traces[i].result = "inconclusive"
                     [] v = "violated" ->
                          /\ last.result = "counterexample" /\ k \in last.properties
                          /\ CASE last.stop = "safetyWitness" ->
                                  k \in m.sig.invariants /\ ProbeAnswer(k,last.states,last.actions,m)
                               [] last.stop = "deadlockWitness" ->
                                  k = m.deadlockKey /\ m.sig.deadlock /\ DeadlockWitness(m,last)
                               [] last.stop = "temporalWitness" ->
                                  CycleInSample(last.lasso,last,m.permittedStutters) /\
                                  TemporalWitness(m,k,last.lasso,BadCycle,Enabled,Taken)
                               [] OTHER -> FALSE
                     [] OTHER -> FALSE
        [] e.kind = "bounded" -> v = "inconclusive" /\ e.stop \in m.allowedLimits /\ e.limitHit
        [] e.kind = "temporal" ->
             /\ k \in m.temporal /\ e.complete
             /\ IF v = "violated" THEN TemporalWitness(m,k,e.witness,BadCycle,Enabled,Taken)
                ELSE v = "satisfied" /\ (\A r \in m.fairRuns : r \notin m.badRuns[k])
        [] e.kind = "refinement" ->
             LET defects == RefinementDefects(m.seeds \cap m.allowed,
                            FromStates(AdmittedEdges(m.raw,m.allowed,m.permit),ReachIn(m)),
                            m.mapping[k],m.abstractInitial[k],m.abstractEdges[k])
             IN /\ k \in m.refinements /\ e.complete
                /\ IF v = "satisfied" THEN defects = [initial |-> {},steps |-> {}]
                   ELSE v = "violated" /\ (e.witness \in defects.initial \/ e.witness \in defects.steps)
        [] e.kind = "assumption" ->
             k \in m.assumptions /\ v = IF m.assumptionValue[k] THEN "accepted" ELSE "rejected"
        [] e.kind = "postcondition" ->
             /\ k \in m.postconditions /\ e.complete /\ e.summary = m.expectedSummary
             /\ v = IF m.postValue[k][e.summary] THEN "accepted" ELSE "rejected"
        [] e.kind = "initialFailure" ->
             k = m.initialFailureKey /\ v = "evaluationFailure" /\ e.event \in m.initialErrors
        [] e.kind = "actionFailure" ->
             k = m.actionFailureKey /\ v = "evaluationFailure" /\
             e.occurrence \in ReachableCheckingFailures(ReachIn(m),m.failures)
        [] e.kind = "noInitialStates" ->
             k = m.initializationKey /\ m.seeds \cap m.allowed = {} /\ m.initialErrors = {} /\ v = "noInitialStates"
        [] e.kind = "unavailable" ->
             v = "unavailable" /\ e.cause \in m.allowedCauses[k] /\ e.cause \in e.encounteredCauses
        [] OTHER -> FALSE

SelectedReportContract(m,report,evidence,BadCycle(_, _),Enabled(_, _),Taken(_, _, _, _)) ==
    /\ DOMAIN report = m.request /\ DOMAIN evidence = m.request
    /\ \A k \in m.request : SelectedClaim(m,k,evidence[k],report[k],BadCycle,Enabled,Taken)

\* Each key and its declaration are recovered from the returned row. The
\* decoder must reject duplicate rows; a function built with last-write-wins
\* would conceal one wrong result for an otherwise correctly named check.
DecodedTLCProperty(name,outcome,reachability,temporal,readableJSON) ==
    CASE outcome="completed" -> IF name \in reachability THEN "unreachable" ELSE "satisfied"
      [] outcome="temporalTautology" /\ name \in temporal -> "satisfied"
      [] OTHER ->
          LET hit == IF name="deadlock" THEN outcome="deadlock"
                     ELSE outcome \in {"safetyViolation","livenessViolation"}
          IN IF hit /\ readableJSON
             THEN IF name \in reachability THEN "reached" ELSE "violated"
             ELSE "invalidOutcome"

THEOREM ReadableCounterexampleJSONDoesNotIdentifyARealizablePath ==
    ASSUME NEW name, name#"deadlock", NEW reach, name \notin reach, NEW temporal,
           NEW withPath, NEW emptyObject, NEW validJSON, NEW hasWitness,
           validJSON[withPath], validJSON[emptyObject], hasWitness[withPath], ~hasWitness[emptyObject]
    PROVE /\ DecodedTLCProperty(name,"safetyViolation",reach,temporal,validJSON[withPath])="violated"
          /\ DecodedTLCProperty(name,"safetyViolation",reach,temporal,validJSON[emptyObject])="violated"
          /\ ~hasWitness[emptyObject]
    BY SMT DEF DecodedTLCProperty

StableProbeRepresentatives(full,seen,Key(_),props,claims) ==
    /\ seen \subseteq full
    /\ \A s \in full : \E t \in seen :
         Key(s)=Key(t) /\ \A p \in props : claims[p][s]=claims[p][t]

THEOREM StableVisitedPredicatesPreserveSafetyAnswers ==
    ASSUME NEW full, NEW seen, NEW Key(_), NEW sig, NEW claims,
           StableProbeRepresentatives(full,seen,Key,sig.invariants \cup sig.reachability,claims),
           NEW rawDead, NEW visitedDead, sig.deadlock => ((rawDead={}) <=> (visitedDead={}))
    PROVE SafetyAnswers(sig,claims,full,rawDead)=SafetyAnswers(sig,claims,seen,visitedDead)
    PROOF
    <1>1. \A p \in sig.invariants :
             (\E s \in full : ~claims[p][s]) <=> (\E t \in seen : ~claims[p][t])
        BY SMT DEF StableProbeRepresentatives
    <1>2. \A p \in sig.reachability :
             (\E s \in full : claims[p][s]) <=> (\E t \in seen : claims[p][t])
        BY SMT DEF StableProbeRepresentatives
    <1>. QED BY <1>1,<1>2, SMT DEF SafetyAnswers

ReportRows(request,rows) ==
    /\ SequenceShape(rows) /\ {rows[i].key : i \in DOMAIN rows} = request
    /\ \A i,j \in DOMAIN rows : rows[i].key = rows[j].key => i = j
ReportRow(rows,k) == rows[CHOOSE i \in DOMAIN rows : rows[i].key = k]

DecodedReportVerdicts(request,rows) == [k \in request |-> ReportRow(rows,k).verdict]
DecodedReportEvidence(request,rows) == [k \in request |-> ReportRow(rows,k).evidence]

THEOREM SelectedRowsComposeForTheWholeProgram ==
    ASSUME NEW m, NEW rows, ReportRows(m.request,rows),
           NEW Bad(_, _), NEW En(_, _), NEW Hit(_, _, _, _),
           \A i \in DOMAIN rows : SelectedClaim(m,rows[i].key,rows[i].evidence,rows[i].verdict,Bad,En,Hit)
    PROVE /\ SelectedReportContract(m,DecodedReportVerdicts(m.request,rows),
                                    DecodedReportEvidence(m.request,rows),Bad,En,Hit)
          /\ \A i \in DOMAIN rows : DecodedReportVerdicts(m.request,rows)[rows[i].key] = rows[i].verdict
    BY SMT DEF SelectedReportContract,ReportRows,DecodedReportVerdicts,DecodedReportEvidence,ReportRow

SafetyVerdict(m,k,ans) ==
    CASE k \in m.sig.invariants -> IF k \in ans.violated THEN "violated" ELSE "satisfied"
      [] k \in m.sig.reachability -> IF k \in ans.reached THEN "reached" ELSE "unreachable"
      [] k=m.deadlockKey /\ m.sig.deadlock -> IF ans.deadlock THEN "violated" ELSE "satisfied"

THEOREM RepresentativeProbesSupplyExhaustedRows ==
    ASSUME NEW m, NEW rows, ReportRows(m.request,rows),
           NEW seen, NEW visitedDead, NEW Key(_), NEW Bad(_,_), NEW En(_,_), NEW Hit(_,_,_,_),
           StableProbeRepresentatives(ProbedStates(m.seeds,m.raw,ReachIn(m)),seen,Key,
                                      m.sig.invariants \cup m.sig.reachability,m.claims),
           m.sig.deadlock => ((RawDeadlocks(ReachIn(m),m.raw,m.failures)={}) <=> (visitedDead={})),
           m.seeds \cap m.allowed # {}, m.initialErrors={},
           ReachableCheckingFailures(ReachIn(m),m.failures)={},
           \A i \in DOMAIN rows :
             LET r == rows[i]
             IN /\ r.evidence.kind="exhaustion" /\ r.evidence.completion="exhausted"
                /\ "exhaustion" \in m.allowedEvidence[r.key] /\ r.evidence.assumptionsAccepted
                /\ (r.key \in m.sig.invariants \cup m.sig.reachability \/ (r.key=m.deadlockKey /\ m.sig.deadlock))
                /\ r.verdict=SafetyVerdict(m,r.key,SafetyAnswers(m.sig,m.claims,seen,visitedDead))
    PROVE /\ \A i \in DOMAIN rows :
               SelectedClaim(m,rows[i].key,rows[i].evidence,rows[i].verdict,Bad,En,Hit)
          /\ SelectedReportContract(m,DecodedReportVerdicts(m.request,rows),
                                      DecodedReportEvidence(m.request,rows),Bad,En,Hit)
    PROOF
    <1>1. SafetyAnswers(m.sig,m.claims,seen,visitedDead)=
           SafetyAnswers(m.sig,m.claims,ProbedStates(m.seeds,m.raw,ReachIn(m)),RawDeadlocks(ReachIn(m),m.raw,m.failures))
        BY StableVisitedPredicatesPreserveSafetyAnswers
    <1>2. \A i \in DOMAIN rows :
            SelectedClaim(m,rows[i].key,rows[i].evidence,rows[i].verdict,Bad,En,Hit)
        BY <1>1, SMT DEF SelectedClaim,SafetyVerdict
    <1>. QED BY <1>2,SelectedRowsComposeForTheWholeProgram

THEOREM AnExhaustedFairLoopSearchSuppliesTheSelectedPersistenceRow ==
    ASSUME NEW m, NEW k \in m.temporal, NEW e, e.kind="temporal", e.complete,
           e.kind \in m.allowedEvidence[k], NEW vertices \in Seq(m.states), Members(vertices)=m.states,
           NEW obs \in Seq(m.fairness), Members(obs)=m.fairness,
           m.fairKind \in [m.fairness -> {"weak","strong"}], NEW Bad(_,_), NEW En(_,_), NEW Hit(_,_,_,_),
           NEW bad \in SUBSET m.states, NEW labels, NEW ss, NEW aa,
           \A r \in m.fairRuns \cap m.badRuns[k] :
              LET s == ss[r]
                  a == aa[r]
              IN /\ s \in [Nat -> m.states] /\ a \in [Nat -> labels] /\ s[0] \in m.seeds \cap m.allowed
                 /\ \A i \in Nat : <<s[i],a[i],s[i+1]>> \in m.temporalEdges
                 /\ UnboundedTimes({i \in Nat : s[i] \in bad})
                 /\ SelectedFairTimes(m.fairness,m.fairKind,
                       [ob \in m.fairness |-> {i \in Nat : En(ob,s[i])}],
                       [ob \in m.fairness |-> {i \in Nat : Hit(ob,s[i],a[i],s[i+1])}]),
           NEW searches,
           \A t \in searches : ClosedCycleTrials(t.expanded,t.root,t.required,m.fairness,m.fairKind,t.edges,En,Hit),
           \A w : LassoWalk(m.seeds \cap m.allowed,m.temporalEdges,w) /\
                  FairLoop(w,m.fairness,m.fairKind,En,Hit) /\
                  (\E j \in DOMAIN w.cycleLabels : w.cycle[j] \in bad) =>
                    \E t \in searches :
                       /\ t.root=w.cycle[1]
                       /\ \E j \in DOMAIN w.cycleLabels : w.cycle[j] \in t.required
                       /\ \A j \in DOMAIN w.cycleLabels : <<w.cycle[j],w.cycleLabels[j],w.cycle[j+1]>> \in t.edges
    PROVE SelectedClaim(m,k,e,"satisfied",Bad,En,Hit)
    PROOF
    <1>1. m.fairRuns \cap m.badRuns[k]={}
        BY FairRecurringViolationsHaveConcreteLoopWitnesses,ExhaustedCycleKeyTrialsExcludeAFairReturn, SMT
    <1>. QED BY <1>1, SMT DEF SelectedClaim

\* Contract for the public return, including routes that exit before
\* assembling any per-property report. Required replies come from the
\* independent request and its resource conditions.
CheckingReturn(m,r,Bad(_, _),En(_, _),Hit(_, _, _, _)) ==
    CASE r.kind = "report" ->
          /\ ReportRows(m.request,r.rows)
          /\ \A i \in DOMAIN r.rows :
               SelectedClaim(m,r.rows[i].key,r.rows[i].evidence,r.rows[i].verdict,Bad,En,Hit)
      [] r.kind = "diagnostic" ->
          /\ ~m.requiresReport /\ <<r.stage,r.reason>> \in m.allowedDiagnostics
          /\ <<r.stage,r.reason>> \in r.encountered
      [] OTHER -> FALSE

THEOREM PartialCheckingCannotSupplyANegativeSearchConclusion ==
    ASSUME NEW m, NEW report, NEW ev, NEW Bad(_, _), NEW En(_, _), NEW Hit(_, _, _, _),
           SelectedReportContract(m,report,ev,Bad,En,Hit), NEW k \in m.request,
           ev[k].kind \in {"decisive","sample","bounded","unavailable"}
    PROVE report[k] \notin {"satisfied","unreachable"}
    BY SMT DEF SelectedReportContract,SelectedClaim

=============================================================================
