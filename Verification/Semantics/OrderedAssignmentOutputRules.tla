---- MODULE OrderedAssignmentOutputRules ----
EXTENDS NativeOrderedRhsRouting, RenderedIntAssignmentActionRule, LocallyCheckedAssignmentReads

\* An evaluation occurs at each authored assignment position. Integer RHSs
\* retain their compact arithmetic row; Boolean RHSs are infallible literals.
\* positions is the increasing bijection from compact rows to integer positions.
MixedAssignmentOrder(evaluation, positions) ==
    /\ Len(evaluation) \in Nat
    /\ DOMAIN evaluation = 1..Len(evaluation)
    /\ DOMAIN positions = 1..Len(positions)
    /\ \A row \in DOMAIN positions :
          /\ positions[row] \in DOMAIN evaluation
          /\ evaluation[positions[row]].kind = "integer"
          /\ evaluation[positions[row]].slot = row
          /\ \A later \in DOMAIN positions :
                row < later => positions[row] < positions[later]
    /\ \A i \in DOMAIN evaluation :
          LET occurrence == evaluation[i] IN
          IF occurrence.kind = "integer"
          THEN occurrence.slot \in DOMAIN positions /\ positions[occurrence.slot] = i
          ELSE occurrence.kind = "boolean" /\ occurrence.value \in BOOLEAN

\* Construct only the reached prefix, so a lookup in completed is reached
\* only for an integer occurrence strictly before the failing occurrence.
MixedAssignmentPrefixValues(evaluation, completed, last) ==
    [i \in 1..last |->
        LET occurrence == evaluation[i] IN
        IF occurrence.kind = "integer" THEN completed[occurrence.slot] ELSE occurrence.value]

MixedAssignmentFailurePrefix(evaluation, positions, origins, row, completed) ==
    LET last == positions[row] - 1
        values == MixedAssignmentPrefixValues(evaluation, completed, last)
    IN [i \in 1..last |->
          [binding |-> origins[i].binding, target |-> origins[i].field, value |-> values[i]]]

THEOREM PrecedingMixedOccurrencesUseOnlyCompletedIntegers ==
    ASSUME NEW evaluation, NEW positions, MixedAssignmentOrder(evaluation, positions),
           NEW row \in DOMAIN positions, NEW completed,
           DOMAIN completed = 1..(row - 1)
    PROVE
        LET values == MixedAssignmentPrefixValues(evaluation, completed, positions[row] - 1)
        IN /\ DOMAIN values = 1..(positions[row] - 1)
           /\ \A i \in DOMAIN values :
               LET occurrence == evaluation[i] IN
               IF occurrence.kind = "integer"
               THEN /\ occurrence.slot \in DOMAIN completed
                    /\ values[i] = completed[occurrence.slot]
               ELSE /\ occurrence.kind = "boolean"
                    /\ values[i] = occurrence.value
PROOF
<1>. DEFINE values == MixedAssignmentPrefixValues(evaluation, completed, positions[row] - 1)
<1>domain. DOMAIN values = 1..(positions[row] - 1)
    BY ONLY IsaM("simp") DEF values, MixedAssignmentPrefixValues
<1>items. \A i \in DOMAIN values :
    LET occurrence == evaluation[i] IN
    IF occurrence.kind = "integer"
    THEN /\ occurrence.slot \in DOMAIN completed /\ values[i] = completed[occurrence.slot]
    ELSE /\ occurrence.kind = "boolean" /\ values[i] = occurrence.value
    <2>. TAKE i \in DOMAIN values
    <2>layout. /\ DOMAIN evaluation = 1..Len(evaluation)
                /\ positions[row] \in DOMAIN evaluation
        BY ONLY (row \in DOMAIN positions), MixedAssignmentOrder(evaluation, positions), SMT
            DEF MixedAssignmentOrder
    <2>position. /\ positions[row] \in Int /\ positions[row] <= Len(evaluation)
        BY ONLY <2>layout, SMT
    <2>interval. i \in 1..(positions[row] - 1)
        BY ONLY <1>domain, (i \in DOMAIN values)
    <2>lower. /\ i \in Int /\ 1 <= i /\ i < positions[row]
        BY ONLY <2>interval, <2>position, SMT
    <2>length. Len(evaluation) \in Nat
        BY ONLY MixedAssignmentOrder(evaluation, positions), Zenon DEF MixedAssignmentOrder
    <2>upper. i <= Len(evaluation)
        BY ONLY <2>lower, <2>position, <2>length, SMT
    <2>contained. i \in 1..Len(evaluation)
        BY ONLY <2>lower, <2>upper, IsaM("auto"), SMT
    <2>prior. i \in DOMAIN evaluation /\ i < positions[row]
        BY ONLY <2>contained, <2>layout, <2>lower, Zenon
    <2>. DEFINE occurrence == evaluation[i]
    <2>integer. CASE occurrence.kind = "integer"
        <3>slot. occurrence.slot \in DOMAIN positions /\ positions[occurrence.slot] = i
            BY ONLY <2>prior, <2>integer, MixedAssignmentOrder(evaluation, positions), SMT
                DEF occurrence, MixedAssignmentOrder
        <3>earlier. occurrence.slot \in 1..(row - 1)
            BY ONLY <3>slot, <2>prior, (row \in DOMAIN positions),
                MixedAssignmentOrder(evaluation, positions), SMT DEF MixedAssignmentOrder
        <3>. QED BY ONLY <3>earlier, <2>integer, <1>domain, (i \in DOMAIN values),
            (DOMAIN completed = 1..(row - 1)), SMT DEF values, MixedAssignmentPrefixValues, occurrence
    <2>boolean. CASE occurrence.kind # "integer"
        BY ONLY <2>prior, <2>boolean, <1>domain, (i \in DOMAIN values),
            MixedAssignmentOrder(evaluation, positions), SMT
            DEF occurrence, values, MixedAssignmentPrefixValues, MixedAssignmentOrder
    <2>. QED BY ONLY <2>integer, <2>boolean
<1>. QED BY ONLY <1>domain, <1>items

MixedAssignmentFailureMeaning(rows, history, evaluation, positions, origins, index) ==
        LET current == history[index]
            row == current.failure.site
            length == positions[row] - 1
            prefix == MixedAssignmentFailurePrefix(evaluation, positions, origins, row, current.completed)
        IN /\ row \in DOMAIN positions
           /\ DOMAIN prefix = 1..length
           /\ \A i \in DOMAIN prefix :
                LET occurrence == evaluation[i] IN
                /\ prefix[i].binding = origins[i].binding
                /\ prefix[i].target = origins[i].field
                /\ IF occurrence.kind = "integer"
                   THEN /\ occurrence.slot \in DOMAIN current.completed
                        /\ SourceAssignmentRHS(rows[occurrence.slot], history[occurrence.slot - 1].bindings)
                              = Success(prefix[i].value)
                   ELSE /\ occurrence.kind = "boolean" /\ prefix[i].value = occurrence.value
           /\ current.failure.before = history[row - 1].bindings
           /\ LET outcome == SourceAssignmentRHS(rows[row], history[row - 1].bindings)
              IN ~outcome.ok /\ current.failure.payload = outcome.failure

THEOREM MixedAssignmentHistoryLiftsTheExactFirstFailurePrefix ==
    ASSUME NEW rows, SupportedAssignmentList(rows), NEW before \in AssignmentBindings,
           NEW history, AssignmentListHistory(FALSE, before, rows, history),
           NEW evaluation, NEW positions, MixedAssignmentOrder(evaluation, positions),
           DOMAIN positions = DOMAIN rows,
           NEW origins, DOMAIN origins = DOMAIN evaluation,
           NEW index \in 0..Len(rows), history[index].failure # <<>>
    PROVE MixedAssignmentFailureMeaning(rows, history, evaluation, positions, origins, index)
PROOF
<1>. DEFINE current == history[index]
            row == current.failure.site
            length == positions[row] - 1
            values == MixedAssignmentPrefixValues(evaluation, current.completed, length)
            prefix == MixedAssignmentFailurePrefix(evaluation, positions, origins, row, current.completed)
<1>meaning. AssignmentPrefixMeaning(before, rows, history, index)
    BY ONLY (SupportedAssignmentList(rows)), (before \in AssignmentBindings),
        AssignmentListHistory(FALSE, before, rows, history), (index \in 0..Len(rows)),
        OrderedAssignmentHistoriesRetainTheExactFirstFailurePrefix
<1>completed. current.completed \in Seq(AssignmentIntValues)
    BY ONLY (index \in 0..Len(rows)), AssignmentListHistory(FALSE, before, rows, history), SMT
        DEF current, AssignmentListHistory, AssignmentPrefixStates
<1>stop. /\ row = Len(current.completed) + 1
         /\ row \in 1..index
         /\ \A j \in 1..Len(current.completed) :
                SourceAssignmentRHS(rows[j], history[j-1].bindings) = Success(current.completed[j])
    BY ONLY <1>meaning, (history[index].failure # <<>>), SMT DEF current, row, AssignmentPrefixMeaning
<1>slots. DOMAIN current.completed = 1..(row - 1)
    BY ONLY <1>completed, <1>stop, LenProperties, SMT
<1>row. row \in DOMAIN positions
    BY ONLY <1>stop, (index \in 0..Len(rows)), (SupportedAssignmentList(rows)),
        (DOMAIN positions = DOMAIN rows), SMT DEF SupportedAssignmentList
<1>reached. /\ row \in DOMAIN positions
            /\ DOMAIN current.completed = 1..(row - 1)
            /\ \A j \in DOMAIN current.completed :
                    SourceAssignmentRHS(rows[j], history[j-1].bindings) = Success(current.completed[j])
    BY ONLY <1>row, <1>slots, <1>stop, SMT
<1>values. /\ DOMAIN values = 1..length
           /\ \A i \in DOMAIN values :
                LET occurrence == evaluation[i] IN
                IF occurrence.kind = "integer"
                THEN /\ occurrence.slot \in DOMAIN current.completed
                     /\ values[i] = current.completed[occurrence.slot]
                ELSE /\ occurrence.kind = "boolean" /\ values[i] = occurrence.value
    BY ONLY <1>reached, MixedAssignmentOrder(evaluation, positions),
        PrecedingMixedOccurrencesUseOnlyCompletedIntegers DEF values, length
<1>domain. DOMAIN prefix = 1..length
    BY ONLY IsaM("simp") DEF prefix, length, MixedAssignmentFailurePrefix
<1>entries. \A i \in DOMAIN prefix :
    prefix[i] = [binding |-> origins[i].binding, target |-> origins[i].field, value |-> values[i]]
    BY ONLY <1>domain, IsaM("simp") DEF prefix, length, values, MixedAssignmentFailurePrefix
<1>. QED BY ONLY <1>domain, <1>values, <1>entries, <1>reached, <1>meaning,
    (history[index].failure # <<>>), SMT DEF current, row, length, prefix, values, AssignmentPrefixMeaning, MixedAssignmentFailureMeaning

\* The terminal state reads the last authored occurrence for each target.
\* The write order is the complete authored list, including Boolean literals.
MixedAssignmentSourceCommit(keys, before, targets, evaluation, completed) ==
    LET count == Len(targets)
        values == MixedAssignmentPrefixValues(evaluation, completed, count)
        writer(key) == DirectCopyWriter(targets, count, key)
    IN [key \in keys |-> IF writer(key) = 0 THEN before[key] ELSE values[writer(key)]]

MixedAssignmentCommitRoutes(keys, targets, routes, writers) ==
    \A key \in keys :
        /\ LastDirectCopy(targets, Len(targets), key, writers[key])
        /\ routes[key] = DirectCopyReference(key, writers[key])

THEOREM MixedAssignmentLastWritersSupplyTheSuccessfulCommit ==
    ASSUME NEW keys, NEW before, NEW targets, Len(targets) \in Nat,
           NEW evaluation, NEW positions, MixedAssignmentOrder(evaluation, positions),
           DOMAIN targets = DOMAIN evaluation, Len(targets) = Len(evaluation),
           NEW completed, DOMAIN completed = DOMAIN positions,
           NEW values,
           values = MixedAssignmentPrefixValues(evaluation, completed, Len(targets)),
           NEW routes, NEW writers, MixedAssignmentCommitRoutes(keys, targets, routes, writers)
    PROVE /\ DOMAIN values = DOMAIN targets
          /\ \A i \in DOMAIN values :
                evaluation[i].kind = "integer" => evaluation[i].slot \in DOMAIN completed
          /\ CopyMaterializedState(keys, before, values, routes) =
                 MixedAssignmentSourceCommit(keys, before, targets, evaluation, completed)
PROOF
<1>. DEFINE count == Len(targets)
<1>covered. DOMAIN values = DOMAIN targets
    BY ONLY (values = MixedAssignmentPrefixValues(evaluation, completed, Len(targets))),
        (Len(targets) = Len(evaluation)), (DOMAIN targets = DOMAIN evaluation),
        MixedAssignmentOrder(evaluation, positions), IsaM("auto"), SMT
        DEF count, MixedAssignmentPrefixValues, MixedAssignmentOrder
<1>complete. \A i \in DOMAIN values :
    evaluation[i].kind = "integer" => evaluation[i].slot \in DOMAIN completed
    BY ONLY <1>covered, (DOMAIN targets = DOMAIN evaluation), (DOMAIN completed = DOMAIN positions),
        MixedAssignmentOrder(evaluation, positions), SMT DEF MixedAssignmentOrder
<1>. DEFINE selected(key) == DirectCopyRoutes(keys, targets)[count][key]
<1>choices. \A key \in keys : selected(key) = routes[key]
    <2>. TAKE key \in keys
    <2>record. /\ LastDirectCopy(targets, count, key, writers[key])
               /\ routes[key] = DirectCopyReference(key, writers[key])
        BY ONLY (key \in keys), MixedAssignmentCommitRoutes(keys, targets, routes, writers), SMT
            DEF count, MixedAssignmentCommitRoutes
    <2>bound. count \in Nat /\ count \in 0..Len(targets)
        BY ONLY (Len(targets) \in Nat), SMT DEF count
    <2>. QED BY ONLY (key \in keys), <2>record, <2>bound, RecordedWriterSuppliesTheProjectedRead
        DEF selected
<1>source. \A key \in keys :
        MixedAssignmentSourceCommit(keys, before, targets, evaluation, completed)[key]
        = CopyReferenceValue(before, values, selected(key))
    BY ONLY (values = MixedAssignmentPrefixValues(evaluation, completed, Len(targets))),
        (Len(targets) \in Nat), SMT DEF MixedAssignmentSourceCommit, selected, count,
        DirectCopyRoutes, DirectCopyReference, CopyReferenceValue
<1>domain. /\ DOMAIN CopyMaterializedState(keys, before, values, routes) = keys
           /\ DOMAIN MixedAssignmentSourceCommit(keys, before, targets, evaluation, completed) = keys
    BY ONLY IsaM("simp") DEF CopyMaterializedState, MixedAssignmentSourceCommit
<1>at. \A key \in keys :
    CopyMaterializedState(keys, before, values, routes)[key] =
        MixedAssignmentSourceCommit(keys, before, targets, evaluation, completed)[key]
    BY ONLY <1>choices, <1>source, SMT DEF CopyMaterializedState
<1>equal. CopyMaterializedState(keys, before, values, routes) =
    MixedAssignmentSourceCommit(keys, before, targets, evaluation, completed)
    BY ONLY <1>domain, <1>at, IsaM("(auto intro!: fcnCong)") DEF CopyMaterializedState, MixedAssignmentSourceCommit
<1>. QED BY ONLY <1>covered, <1>complete, <1>equal

====
