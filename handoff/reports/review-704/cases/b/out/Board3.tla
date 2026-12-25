---- MODULE Board3 ----
EXTENDS Integers, TLC

CONSTANT Job3IDs

VARIABLE jobs

SwiftRemovingKey(d, k) == [x \in DOMAIN d \ {k} |-> d[x]]

Init == jobs = <<>>

jobs_begin(copyID) ==
    /\ copyID \in DOMAIN jobs
    /\ LET id == copyID IN jobs[id].position = "begin" /\ (LET __write == id :> [jobs[id] EXCEPT !.step = 1] @@ jobs IN LET output == [began |-> <<>>] IN LET id2 == id IN jobs' = id :> [__write[id] EXCEPT !.position = "end"] @@ __write)

jobs_begin_defined == \A copyID \in Job3IDs : copyID \in DOMAIN jobs => (LET id == copyID IN id \in DOMAIN jobs /\ (jobs[id].position = "begin" => id \in DOMAIN jobs /\ (LET __write == id :> [jobs[id] EXCEPT !.step = 1] @@ jobs IN LET output == [began |-> <<>>] IN LET id2 == id IN id \in DOMAIN __write)))

jobs_end(copyID) ==
    /\ copyID \in DOMAIN jobs
    /\ LET id == copyID IN jobs[id].position = "end" /\ (LET __write2 == id :> [jobs[id] EXCEPT !.step = 2] @@ jobs IN LET output2 == [ended |-> <<>>] IN LET id3 == id IN LET __write3 == id :> [__write2[id] EXCEPT !.position = "Done"] @@ __write2 IN LET copyKey2 == id3 IN jobs' = SwiftRemovingKey(__write3, copyKey2))

jobs_end_defined == \A copyID \in Job3IDs : copyID \in DOMAIN jobs => (LET id == copyID IN id \in DOMAIN jobs /\ (jobs[id].position = "end" => id \in DOMAIN jobs /\ (LET __write2 == id :> [jobs[id] EXCEPT !.step = 2] @@ jobs IN LET output2 == [ended |-> <<>>] IN LET id3 == id IN id \in DOMAIN __write2)))

add(id) ==
    /\ \A worker \in DOMAIN jobs : ~ENABLED (jobs_begin(worker) /\ ~UNCHANGED jobs)
    /\ \A worker \in DOMAIN jobs : ~ENABLED (jobs_end(worker) /\ ~UNCHANGED jobs)
    /\ id \notin DOMAIN jobs
    /\ LET copyKey == id IN jobs' = copyKey :> [step |-> 0, position |-> "begin"] @@ jobs

Terminating ==
    /\ \A id \in DOMAIN jobs : jobs[id].position = "Done"
    /\ ~ENABLED (\E id \in Job3IDs : add(id))
    /\ ~ENABLED (\E copyID \in Job3IDs : jobs_begin(copyID))
    /\ ~ENABLED (\E copyID \in Job3IDs : jobs_end(copyID))
    /\ UNCHANGED jobs

Next ==
    \/ \E id \in Job3IDs : add(id)
    \/ \E copyID \in Job3IDs : jobs_begin(copyID)
    \/ \E copyID \in Job3IDs : jobs_end(copyID)
    \/ Terminating

Spec == Init /\ [][Next]_jobs /\ (\A copyID \in Job3IDs : WF_jobs(jobs_begin(copyID) \/ jobs_end(copyID)))

TypeOK == \A key4 \in DOMAIN jobs : key4 \in Job3IDs /\ jobs[key4] \in [step: Int, position: {"begin", "end", "Done"}]
====
