---- MODULE FailingPayment ----
EXTENDS Integers, Sequences

CONSTANT None

CONSTANTS approved, declined_, partial, timedOut

VARIABLES paying, paid, partlyPaid, declined, retries, position, receipt, error, requestedEffects

vars == <<paying, paid, partlyPaid, declined, retries, position, receipt, error, requestedEffects>>

Init ==
    /\ paying = FALSE
    /\ paid = FALSE
    /\ partlyPaid = FALSE
    /\ declined = FALSE
    /\ retries = 0
    /\ position = "started"
    /\ receipt = None
    /\ error = None
    /\ requestedEffects = <<>>

pay ==
    /\ ~paying /\ ~paid /\ ~declined
    /\ paying' = TRUE
    /\ requestedEffects' = <<>>
    /\ UNCHANGED <<paid, partlyPaid, declined, retries, position, receipt, error>>

started ==
    /\ position = "started"
    /\ paying
    /\ position' = "payments_charge"
    /\ requestedEffects' = <<>>
    /\ UNCHANGED <<paying, paid, partlyPaid, declined, retries, receipt, error>>

payments_charge ==
    /\ position = "payments_charge"
    /\ LET cents == 500 IN \E failed2 \in {FALSE, TRUE} : IF failed2 THEN \E error4 \in {declined_, timedOut} : IF <<FALSE, approved, error4>>[1] THEN position' = "finish" /\ receipt' = <<FALSE, approved, error4>>[2] /\ requestedEffects' = <<>> /\ UNCHANGED <<paying, paid, partlyPaid, declined, retries, error>> ELSE position' = "failed" /\ error' = <<FALSE, approved, error4>>[3] /\ requestedEffects' = <<>> /\ UNCHANGED <<paying, paid, partlyPaid, declined, retries, receipt>> ELSE \E answer \in {approved, partial} : IF <<TRUE, answer, declined_>>[1] THEN position' = "finish" /\ receipt' = <<TRUE, answer, declined_>>[2] /\ requestedEffects' = <<>> /\ UNCHANGED <<paying, paid, partlyPaid, declined, retries, error>> ELSE position' = "failed" /\ error' = <<TRUE, answer, declined_>>[3] /\ requestedEffects' = <<>> /\ UNCHANGED <<paying, paid, partlyPaid, declined, retries, receipt>>

failed ==
    /\ position = "failed"
    /\ LET error2 == error IN LET error3 == error2 IN IF error3 = declined_ THEN paying' = FALSE /\ declined' = TRUE /\ position' = "Done" /\ requestedEffects' = Append(<<>>, [declined |-> <<>>]) /\ UNCHANGED <<paid, partlyPaid, retries, receipt, error>> ELSE retries' = retries + 1 /\ position' = "Done" /\ requestedEffects' = Append(<<>>, [retrying |-> <<>>]) /\ UNCHANGED <<paying, paid, partlyPaid, declined, receipt, error>>

failed_defined == position = "failed" => error /= None

finish ==
    /\ position = "finish"
    /\ LET receipt3 == receipt IN LET receipt2 == receipt3 IN IF receipt2 = approved THEN paying' = FALSE /\ paid' = TRUE /\ position' = "Done" /\ requestedEffects' = Append(<<>>, [paid |-> <<>>]) /\ UNCHANGED <<partlyPaid, declined, retries, receipt, error>> ELSE paying' = FALSE /\ partlyPaid' = TRUE /\ position' = "Done" /\ requestedEffects' = Append(<<>>, [partlyPaid |-> <<>>]) /\ UNCHANGED <<paid, declined, retries, receipt, error>>

finish_defined == position = "finish" => receipt /= None

Terminating ==
    /\ position = "Done"
    /\ UNCHANGED vars

Next ==
    \/ pay
    \/ started
    \/ payments_charge
    \/ failed
    \/ finish
    \/ Terminating

Spec == Init /\ [][Next]_vars /\ WF_vars((started \/ payments_charge \/ failed \/ finish) /\ (~UNCHANGED <<paying, paid, partlyPaid, declined, retries, position, receipt, error>> \/ requestedEffects' /= <<>>))

oneEnd == ~(paid /\ declined)

canBePaid == paid

canBePaid_unreached == ~canBePaid

canBePartlyPaid == partlyPaid

canBePartlyPaid_unreached == ~canBePartlyPaid

canBeDeclined == declined

canBeDeclined_unreached == ~canBeDeclined

canTimeOut == retries > 0

canTimeOut_unreached == ~canTimeOut

TypeOK ==
    /\ paying \in BOOLEAN
    /\ paid \in BOOLEAN
    /\ partlyPaid \in BOOLEAN
    /\ declined \in BOOLEAN
    /\ retries \in Int
    /\ position \in {"started", "payments_charge", "failed", "finish", "Done"}
    /\ receipt \in {approved, partial} \union {None}
    /\ error \in {declined_, timedOut} \union {None}
    /\ DOMAIN requestedEffects = 1..Len(requestedEffects) /\ (\A position2 \in DOMAIN requestedEffects : IF DOMAIN requestedEffects[position2] = {"paid"} THEN requestedEffects[position2].paid = <<>> ELSE IF DOMAIN requestedEffects[position2] = {"partlyPaid"} THEN requestedEffects[position2].partlyPaid = <<>> ELSE IF DOMAIN requestedEffects[position2] = {"declined"} THEN requestedEffects[position2].declined = <<>> ELSE IF DOMAIN requestedEffects[position2] = {"retrying"} THEN requestedEffects[position2].retrying = <<>> ELSE FALSE)
====
