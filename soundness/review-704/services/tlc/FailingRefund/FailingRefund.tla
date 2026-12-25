---- MODULE FailingRefund ----

CONSTANT None

CONSTANTS refused_, unknownOrder

VARIABLES asked, refunded, refused, refusedAgain, noOrder, position_refund, position_recheck, error

vars == <<asked, refunded, refused, refusedAgain, noOrder, position_refund, position_recheck, error>>

Init ==
    /\ asked = FALSE
    /\ refunded = FALSE
    /\ refused = FALSE
    /\ refusedAgain = FALSE
    /\ noOrder = FALSE
    /\ position_refund = "waitForAsk"
    /\ position_recheck = "waitForRecheck"
    /\ error = None

ask ==
    /\ ~asked
    /\ asked' = TRUE
    /\ UNCHANGED <<refunded, refused, refusedAgain, noOrder, position_refund, position_recheck, error>>

waitForAsk ==
    /\ position_refund = "waitForAsk"
    /\ asked
    /\ position_refund' = "payments_refund"
    /\ UNCHANGED <<asked, refunded, refused, refusedAgain, noOrder, position_recheck, error>>

payments_refund ==
    /\ position_refund = "payments_refund"
    /\ \E failed \in {FALSE, TRUE} : IF ~failed THEN position_refund' = "done" /\ UNCHANGED <<asked, refunded, refused, refusedAgain, noOrder, position_recheck, error>> ELSE position_refund' = "gaveUp" /\ UNCHANGED <<asked, refunded, refused, refusedAgain, noOrder, position_recheck, error>>

gaveUp ==
    /\ position_refund = "gaveUp"
    /\ refused' = TRUE
    /\ position_refund' = "Done"
    /\ UNCHANGED <<asked, refunded, refusedAgain, noOrder, position_recheck, error>>

done ==
    /\ position_refund = "done"
    /\ refunded' = TRUE
    /\ position_refund' = "Done"
    /\ UNCHANGED <<asked, refused, refusedAgain, noOrder, position_recheck, error>>

waitForRecheck ==
    /\ position_recheck = "waitForRecheck"
    /\ asked
    /\ position_recheck' = "payments_refund_2"
    /\ UNCHANGED <<asked, refunded, refused, refusedAgain, noOrder, position_refund, error>>

payments_refund_2 ==
    /\ position_recheck = "payments_refund_2"
    /\ \E failed2 \in {FALSE, TRUE} : IF failed2 THEN \E error4 \in {refused_, unknownOrder} : IF <<FALSE, error4>>[1] THEN position_recheck' = "Done" /\ UNCHANGED <<asked, refunded, refused, refusedAgain, noOrder, position_refund, error>> ELSE position_recheck' = "noted" /\ error' = <<FALSE, error4>>[2] /\ UNCHANGED <<asked, refunded, refused, refusedAgain, noOrder, position_refund>> ELSE IF <<TRUE, refused_>>[1] THEN position_recheck' = "Done" /\ UNCHANGED <<asked, refunded, refused, refusedAgain, noOrder, position_refund, error>> ELSE position_recheck' = "noted" /\ error' = <<TRUE, refused_>>[2] /\ UNCHANGED <<asked, refunded, refused, refusedAgain, noOrder, position_refund>>

noted ==
    /\ position_recheck = "noted"
    /\ LET error2 == error IN LET error3 == error2 IN IF error3 = refused_ THEN refusedAgain' = TRUE /\ position_recheck' = "Done" /\ UNCHANGED <<asked, refunded, refused, noOrder, position_refund, error>> ELSE noOrder' = TRUE /\ position_recheck' = "Done" /\ UNCHANGED <<asked, refunded, refused, refusedAgain, position_refund, error>>

noted_defined == position_recheck = "noted" => error /= None

Terminating ==
    /\ position_refund = "Done"
    /\ position_recheck = "Done"
    /\ UNCHANGED vars

Next ==
    \/ ask
    \/ waitForAsk
    \/ payments_refund
    \/ gaveUp
    \/ done
    \/ waitForRecheck
    \/ payments_refund_2
    \/ noted
    \/ Terminating

Spec == Init /\ [][Next]_vars /\ WF_vars(waitForAsk \/ payments_refund \/ gaveUp \/ done) /\ WF_vars(waitForRecheck \/ payments_refund_2 \/ noted)

oneEnd == ~(refunded /\ refused)

canRefund == refunded

canRefund_unreached == ~canRefund

canBeRefused == refused

canBeRefused_unreached == ~canBeRefused

retryCanBeRefused == refusedAgain

retryCanBeRefused_unreached == ~retryCanBeRefused

retryCanFindNoOrder == noOrder

retryCanFindNoOrder_unreached == ~retryCanFindNoOrder

TypeOK ==
    /\ asked \in BOOLEAN
    /\ refunded \in BOOLEAN
    /\ refused \in BOOLEAN
    /\ refusedAgain \in BOOLEAN
    /\ noOrder \in BOOLEAN
    /\ position_refund \in {"waitForAsk", "payments_refund", "gaveUp", "done", "Done"}
    /\ position_recheck \in {"waitForRecheck", "payments_refund_2", "noted", "Done"}
    /\ error \in {refused_, unknownOrder} \union {None}
====
