---- MODULE AssignmentCertificateProjection ----
EXTENDS OrderedIntAssignmentListRule

\* The packet chooses a default field for non-read nodes. Actual read
\* operands come from emitted.nodes, independently of that default.
AssignmentCertificateRows(rows, fallbackAt) ==
    [i \in 1..Len(rows) |->
        [target |-> rows[i].target, view |-> rows[i].view, emitted |-> rows[i].emitted,
         inverse |-> rows[i].inverse, fallback |-> fallbackAt[i]]]

THEOREM SupportedRowsProjectToAssignmentCertificateRows ==
    ASSUME NEW rows, SupportedAssignmentList(rows), NEW fallbackAt \in [DOMAIN rows -> Keys]
    PROVE LET certs == AssignmentCertificateRows(rows, fallbackAt)
          IN /\ SupportedAssignmentList(certs) /\ Len(certs) = Len(rows) /\ DOMAIN certs = DOMAIN rows
PROOF
<1>. DEFINE projected == AssignmentCertificateRows(rows, fallbackAt)
<1>width. /\ Len(rows) \in Nat /\ DOMAIN rows = 1..Len(rows)
    BY ONLY SupportedAssignmentList(rows) DEF SupportedAssignmentList
<1>shape. /\ Len(projected) = Len(rows) /\ DOMAIN projected = DOMAIN rows
    <2>. DEFINE values == {projected[i] : i \in DOMAIN projected}
    <2>domain. DOMAIN projected = 1..Len(rows)
        BY ONLY SMT DEF projected, AssignmentCertificateRows
    <2>function. projected \in [1..Len(rows) -> values]
        BY ONLY <2>domain, SMT DEF projected, AssignmentCertificateRows, values
    <2>sequence. projected \in Seq(values)
        BY ONLY <1>width, <2>function, SeqDef, SMT
    <2>. QED BY ONLY <1>width, <2>domain, <2>sequence, LenProperties, SMT
<1>items. \A i \in DOMAIN rows : projected[i].target \in Keys /\ AssignmentRhsCertificate(projected[i])
    <2>. TAKE i \in DOMAIN rows
    <2>source. rows[i].target \in Keys /\ AssignmentRhsCertificate(rows[i])
        BY ONLY SupportedAssignmentList(rows), (i \in DOMAIN rows) DEF SupportedAssignmentList
    <2>key. fallbackAt[i] \in Keys
        BY ONLY (fallbackAt \in [DOMAIN rows -> Keys]), (i \in DOMAIN rows), SMT
    <2>fields. /\ projected[i].target = rows[i].target /\ projected[i].view = rows[i].view
               /\ projected[i].emitted = rows[i].emitted /\ projected[i].inverse = rows[i].inverse
               /\ projected[i].fallback = fallbackAt[i]
        BY ONLY <1>width, (i \in DOMAIN rows), SMT DEF projected, AssignmentCertificateRows
    <2>. QED BY ONLY <2>source, <2>fields, <2>key, SMT DEF AssignmentRhsCertificate, LiteralReadAddCertificate
<1>. QED BY ONLY <1>width, <1>shape, <1>items, SMT DEF SupportedAssignmentList

====
