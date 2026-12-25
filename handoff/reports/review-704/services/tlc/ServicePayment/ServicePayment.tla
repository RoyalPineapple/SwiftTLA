---- MODULE ServicePayment ----
EXTENDS Integers, Sequences

CONSTANT None

CONSTANTS approved, declined_

VARIABLES paying, paid, declined, position, receipt, requestedEffects

vars == <<paying, paid, declined, position, receipt, requestedEffects>>

Init ==
    /\ paying = FALSE
    /\ paid = FALSE
    /\ declined = FALSE
    /\ position = "started"
    /\ receipt = None
    /\ requestedEffects = <<>>

pay ==
    /\ ~paying
    /\ paying' = TRUE
    /\ paid' = FALSE
    /\ declined' = FALSE
    /\ requestedEffects' = <<>>
    /\ UNCHANGED <<position, receipt>>

started ==
    /\ position = "started"
    /\ paying
    /\ position' = "payments_charge"
    /\ requestedEffects' = <<>>
    /\ UNCHANGED <<paying, paid, declined, receipt>>

payments_charge ==
    /\ position = "payments_charge"
    /\ LET cents == 500 IN \E answer \in {approved, declined_} : position' = "finish" /\ receipt' = answer /\ requestedEffects' = <<>> /\ UNCHANGED <<paying, paid, declined>>

finish ==
    /\ position = "finish"
    /\ LET receipt3 == receipt IN LET receipt2 == receipt3 IN IF receipt2 = approved THEN paying' = FALSE /\ paid' = TRUE /\ position' = "started" /\ requestedEffects' = Append(<<>>, [paid |-> <<>>]) /\ UNCHANGED <<declined, receipt>> ELSE paying' = FALSE /\ declined' = TRUE /\ position' = "started" /\ requestedEffects' = Append(<<>>, [declined |-> <<>>]) /\ UNCHANGED <<paid, receipt>>

finish_defined == position = "finish" => receipt /= None

Terminating ==
    /\ position = "Done"
    /\ UNCHANGED vars

Next ==
    \/ pay
    \/ started
    \/ payments_charge
    \/ finish
    \/ Terminating

Spec == Init /\ [][Next]_vars /\ WF_vars((started \/ payments_charge \/ finish) /\ (~UNCHANGED <<paying, paid, declined, position, receipt>> \/ requestedEffects' /= <<>>))

oneAnswer == ~(paid /\ declined)

canBePaid == paid

canBePaid_unreached == ~canBePaid

canBeDeclined == declined

canBeDeclined_unreached == ~canBeDeclined

answered == <>~paying

TypeOK ==
    /\ paying \in BOOLEAN
    /\ paid \in BOOLEAN
    /\ declined \in BOOLEAN
    /\ position \in {"started", "payments_charge", "finish", "Done"}
    /\ receipt \in {approved, declined_} \union {None}
    /\ DOMAIN requestedEffects = 1..Len(requestedEffects) /\ (\A position2 \in DOMAIN requestedEffects : IF DOMAIN requestedEffects[position2] = {"paid"} THEN requestedEffects[position2].paid = <<>> ELSE IF DOMAIN requestedEffects[position2] = {"declined"} THEN requestedEffects[position2].declined = <<>> ELSE FALSE)
====
