---- MODULE Ballot ----
EXTENDS FiniteSets, Integers, TLC

VARIABLES cast, tally, asked

voters == {"ann", "bo", "cy"}

vars == <<cast, tally, asked>>

everyoneVoted == DOMAIN cast = voters

Init ==
    /\ cast = <<>>
    /\ tally = [choice \in {"yes", "no"} |-> [count |-> 0, closed |-> FALSE]]
    /\ asked = "ann" :> FALSE @@ "bo" :> FALSE @@ "cy" :> FALSE

ask(voter) ==
    /\ ~asked[voter]
    /\ asked' = voter :> TRUE @@ asked
    /\ UNCHANGED <<cast, tally>>

ask_defined == \A voter \in {"ann", "bo", "cy"} : voter \in DOMAIN asked

vote(voter, choice) ==
    /\ (IF voter \in DOMAIN asked THEN asked[voter] ELSE FALSE) /\ voter \notin DOMAIN cast
    /\ ~tally[choice].closed
    /\ cast' = voter :> choice @@ cast
    /\ tally' = choice :> [tally[choice] EXCEPT !.count = tally[choice].count + 1] @@ tally
    /\ UNCHANGED asked

vote_defined == \A voter \in {"ann", "bo", "cy"} : \A choice \in {"yes", "no"} : (IF voter \in DOMAIN asked THEN asked[voter] ELSE FALSE) /\ voter \notin DOMAIN cast => choice \in DOMAIN tally /\ (~tally[choice].closed => choice \in DOMAIN tally /\ choice \in DOMAIN tally)

close(choice) ==
    /\ everyoneVoted
    /\ tally' = choice :> [tally[choice] EXCEPT !.closed = TRUE] @@ tally
    /\ UNCHANGED <<cast, asked>>

close_defined == \A choice \in {"yes", "no"} : everyoneVoted => choice \in DOMAIN tally

Next ==
    \/ \E voter \in {"ann", "bo", "cy"} : ask(voter)
    \/ \E voter \in {"ann", "bo", "cy"} : \E choice \in {"yes", "no"} : vote(voter, choice)
    \/ \E choice \in {"yes", "no"} : close(choice)

Spec == Init /\ [][Next]_vars

countsMatchTheVotes_defined == \A choice2 \in {"yes", "no"} : choice2 \in DOMAIN tally /\ (\A each \in DOMAIN cast : each \in DOMAIN cast)

countsMatchTheVotes == \A choice2 \in {"yes", "no"} : tally[choice2].count = Cardinality({each \in DOMAIN cast : cast[each] = choice2})

askedIsForEveryVoter == asked \in [voters -> {FALSE, TRUE}]

TypeOK ==
    /\ \A key \in DOMAIN cast : key \in {"ann", "bo", "cy"} /\ cast[key] \in {"yes", "no"}
    /\ \A key2 \in DOMAIN tally : key2 \in {"yes", "no"} /\ tally[key2] \in [count: Int, closed: BOOLEAN]
    /\ \A key3 \in DOMAIN asked : key3 \in {"ann", "bo", "cy"} /\ asked[key3] \in BOOLEAN
====
