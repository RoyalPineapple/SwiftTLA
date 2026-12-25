---- MODULE FairShift ----
EXTENDS Integers, TLC

CONSTANT ShiftWorkerIDs

VARIABLES workers, finished

SwiftRemovingKey(d, k) == [x \in DOMAIN d \ {k} |-> d[x]]

vars == <<workers, finished>>

Init ==
    /\ workers = <<>>
    /\ finished = 0

workers_start(copyID) ==
    /\ copyID \in DOMAIN workers
    /\ LET id == copyID IN workers[id].position = "start" /\ workers[id].jobs > 0 /\ (LET __write == id :> [workers[id] EXCEPT !.jobs = workers[id].jobs - 1] @@ workers IN workers' = id :> [__write[id] EXCEPT !.position = "finish"] @@ __write /\ UNCHANGED finished)

workers_start_defined == \A copyID \in ShiftWorkerIDs : copyID \in DOMAIN workers => (LET id == copyID IN id \in DOMAIN workers /\ (workers[id].position = "start" => id \in DOMAIN workers /\ (workers[id].jobs > 0 => id \in DOMAIN workers /\ id \in DOMAIN workers /\ (LET __write == id :> [workers[id] EXCEPT !.jobs = workers[id].jobs - 1] @@ workers IN id \in DOMAIN __write))))

workers_finish(copyID) ==
    /\ copyID \in DOMAIN workers
    /\ LET id == copyID IN workers[id].position = "finish" /\ (LET output == [finished |-> <<>>] IN LET id2 == id IN LET __write2 == id :> [workers[id] EXCEPT !.position = "Done"] @@ workers IN LET copyKey3 == id2 IN workers' = SwiftRemovingKey(__write2, copyKey3) /\ finished' = 1)

workers_finish_defined == \A copyID \in ShiftWorkerIDs : copyID \in DOMAIN workers => (LET id == copyID IN id \in DOMAIN workers /\ (workers[id].position = "finish" => (LET output == [finished |-> <<>>] IN LET id2 == id IN id \in DOMAIN workers)))

hire(id) ==
    /\ \A worker \in DOMAIN workers : ~ENABLED (workers_start(worker) /\ ~UNCHANGED vars)
    /\ \A worker \in DOMAIN workers : ~ENABLED (workers_finish(worker) /\ ~UNCHANGED vars)
    /\ finished = 0 /\ id \notin DOMAIN workers
    /\ LET copyKey == id IN LET __write3 == copyKey :> [jobs |-> 0, position |-> "start"] @@ workers IN LET copyKey2 == id IN IF ~copyKey2 \notin DOMAIN __write3 THEN workers' = copyKey2 :> [__write3[copyKey2] EXCEPT !.jobs = __write3[copyKey2].jobs + 1] @@ __write3 /\ UNCHANGED finished ELSE workers' = __write3 /\ UNCHANGED finished

hire_defined == \A id \in ShiftWorkerIDs : (\A worker \in DOMAIN workers : ~ENABLED (workers_start(worker) /\ ~UNCHANGED vars)) => ((\A worker \in DOMAIN workers : ~ENABLED (workers_finish(worker) /\ ~UNCHANGED vars)) => (finished = 0 /\ id \notin DOMAIN workers => (LET copyKey == id IN LET __write3 == copyKey :> [jobs |-> 0, position |-> "start"] @@ workers IN LET copyKey2 == id IN ~copyKey2 \notin DOMAIN __write3 => copyKey2 \in DOMAIN __write3 /\ copyKey2 \in DOMAIN __write3)))

Terminating ==
    /\ \A id \in DOMAIN workers : workers[id].position = "Done"
    /\ ~ENABLED (\E id \in ShiftWorkerIDs : hire(id))
    /\ ~ENABLED (\E copyID \in ShiftWorkerIDs : workers_start(copyID))
    /\ ~ENABLED (\E copyID \in ShiftWorkerIDs : workers_finish(copyID))
    /\ UNCHANGED vars

Next ==
    \/ \E id \in ShiftWorkerIDs : hire(id)
    \/ \E copyID \in ShiftWorkerIDs : workers_start(copyID)
    \/ \E copyID \in ShiftWorkerIDs : workers_finish(copyID)
    \/ Terminating

Spec == Init /\ [][Next]_vars /\ WF_vars(\E id \in ShiftWorkerIDs : hire(id)) /\ (\A copyID \in ShiftWorkerIDs : WF_vars(workers_start(copyID) \/ workers_finish(copyID)))

done == <>(finished = 1)

TypeOK ==
    /\ \A key4 \in DOMAIN workers : key4 \in ShiftWorkerIDs /\ workers[key4] \in [jobs: Int, position: {"start", "finish", "Done"}]
    /\ finished \in Int
====
