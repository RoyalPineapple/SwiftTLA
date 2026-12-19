---- MODULE Thermostat ----
EXTENDS Integers

VARIABLES room, mode, changes

SwiftAbs(n) == IF n < 0 THEN -n ELSE n

SwiftDiv(a, b) == IF (a < 0) = (b < 0) THEN SwiftAbs(a) \div SwiftAbs(b) ELSE -SwiftAbs(a) \div SwiftAbs(b)

SwiftRem(a, b) == a - b * SwiftDiv(a, b)

low == 18

high == 22

vars == <<room, mode, changes>>

tooCold == room < low

tooWarm == room > high

wanted == IF tooCold THEN "heat" ELSE IF tooWarm THEN "cool" ELSE "off"

after(drift2) == room + drift2

within(value, limit) == value >= -limit /\ value <= limit

share(total) == SwiftDiv(total, changes)

share_defined(total) == changes /= 0

Init ==
    /\ room = 20
    /\ mode = "off"
    /\ changes = 0

drift(by) ==
    /\ within(after(by) - 20, 4)
    /\ IF mode /= (IF after(by) < low THEN "heat" ELSE IF after(by) > high THEN "cool" ELSE "off") THEN IF changes < 3 THEN room' = after(by) /\ mode' = (IF after(by) < low THEN "heat" ELSE IF after(by) > high THEN "cool" ELSE "off") /\ changes' = changes + 1 ELSE room' = after(by) /\ mode' = (IF after(by) < low THEN "heat" ELSE IF after(by) > high THEN "cool" ELSE "off") /\ UNCHANGED changes ELSE room' = after(by) /\ UNCHANGED <<mode, changes>>

Next == \E by \in -1..1 : drift(by)

Spec == Init /\ [][Next]_vars

modeFollowsTheRoom == mode = wanted

changesAreCounted_defined == changes = 0 \/ share_defined(changes)

changesAreCounted == IF changes = 0 THEN TRUE ELSE share(changes) = 1

TypeOK ==
    /\ room \in Int
    /\ mode \in {"off", "heat", "cool"}
    /\ changes \in Int
====
