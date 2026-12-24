---- MODULE FunctionChoice ----
EXTENDS Integers, TLC

CONSTANTS keyA, keyB, signerA, signerB

VARIABLES picked, pairing, shortest, lowest

signers == {signerA, signerB}

keys == {keyA, keyB}

vars == <<picked, pairing, shortest, lowest>>

keyPair == LET candidates == {mapping \in [signers -> keys] : \A key2 \in keys : \E signer \in signers : mapping[signer] = key2} IN CHOOSE first2 \in candidates : \A other3 \in candidates : first2 = other3 \/ (first2 /= other3 /\ (LET differs7 == CHOOSE key4 \in DOMAIN first2 \union DOMAIN other3 : ~(key4 \in DOMAIN first2 /\ key4 \in DOMAIN other3 /\ first2[key4] = other3[key4]) /\ (\A earlier5 \in DOMAIN first2 \union DOMAIN other3 : (IF earlier5 = keyA THEN 0 ELSE IF earlier5 = keyB THEN 1 ELSE IF earlier5 = signerA THEN 2 ELSE 3) < (IF key4 = keyA THEN 0 ELSE IF key4 = keyB THEN 1 ELSE IF key4 = signerA THEN 2 ELSE 3) => earlier5 \in DOMAIN first2 /\ earlier5 \in DOMAIN other3 /\ first2[earlier5] = other3[earlier5]) IN IF differs7 \in DOMAIN first2 /\ differs7 \in DOMAIN other3 THEN (IF first2[differs7] = keyA THEN 0 ELSE IF first2[differs7] = keyB THEN 1 ELSE IF first2[differs7] = signerA THEN 2 ELSE 3) < (IF other3[differs7] = keyA THEN 0 ELSE IF other3[differs7] = keyB THEN 1 ELSE IF other3[differs7] = signerA THEN 2 ELSE 3) ELSE IF differs7 \in DOMAIN first2 THEN \E later6 \in DOMAIN other3 : (IF differs7 = keyA THEN 0 ELSE IF differs7 = keyB THEN 1 ELSE IF differs7 = signerA THEN 2 ELSE 3) < (IF later6 = keyA THEN 0 ELSE IF later6 = keyB THEN 1 ELSE IF later6 = signerA THEN 2 ELSE 3) ELSE ~(\E later6 \in DOMAIN first2 : (IF differs7 = keyA THEN 0 ELSE IF differs7 = keyB THEN 1 ELSE IF differs7 = signerA THEN 2 ELSE 3) < (IF later6 = keyA THEN 0 ELSE IF later6 = keyB THEN 1 ELSE IF later6 = signerA THEN 2 ELSE 3))))

keyPair_defined == (\A mapping \in [signers -> keys] : \A key2 \in keys : \A signer \in signers : signer \in DOMAIN mapping) /\ {mapping \in [signers -> keys] : \A key2 \in keys : \E signer \in signers : mapping[signer] = key2} /= {}

Init ==
    /\ picked = FALSE
    /\ pairing = (LET repeated == keyB IN [key \in {signerB, signerA, keyB, keyA} |-> repeated])
    /\ shortest = <<>>
    /\ lowest = <<>>

pick ==
    /\ ~picked
    /\ picked' = TRUE
    /\ pairing' = keyPair
    /\ shortest' = (LET candidates8 == {each \in {keyA :> 1 @@ keyB :> 5, keyA :> 1, keyB :> 0} : TRUE} IN CHOOSE first9 \in candidates8 : \A other10 \in candidates8 : first9 = other10 \/ (first9 /= other10 /\ (LET differs14 == CHOOSE key11 \in DOMAIN first9 \union DOMAIN other10 : ~(key11 \in DOMAIN first9 /\ key11 \in DOMAIN other10 /\ first9[key11] = other10[key11]) /\ (\A earlier12 \in DOMAIN first9 \union DOMAIN other10 : (IF earlier12 = keyA THEN 0 ELSE IF earlier12 = keyB THEN 1 ELSE IF earlier12 = signerA THEN 2 ELSE 3) < (IF key11 = keyA THEN 0 ELSE IF key11 = keyB THEN 1 ELSE IF key11 = signerA THEN 2 ELSE 3) => earlier12 \in DOMAIN first9 /\ earlier12 \in DOMAIN other10 /\ first9[earlier12] = other10[earlier12]) IN IF differs14 \in DOMAIN first9 /\ differs14 \in DOMAIN other10 THEN first9[differs14] < other10[differs14] ELSE IF differs14 \in DOMAIN first9 THEN \E later13 \in DOMAIN other10 : (IF differs14 = keyA THEN 0 ELSE IF differs14 = keyB THEN 1 ELSE IF differs14 = signerA THEN 2 ELSE 3) < (IF later13 = keyA THEN 0 ELSE IF later13 = keyB THEN 1 ELSE IF later13 = signerA THEN 2 ELSE 3) ELSE ~(\E later13 \in DOMAIN first9 : (IF differs14 = keyA THEN 0 ELSE IF differs14 = keyB THEN 1 ELSE IF differs14 = signerA THEN 2 ELSE 3) < (IF later13 = keyA THEN 0 ELSE IF later13 = keyB THEN 1 ELSE IF later13 = signerA THEN 2 ELSE 3)))))
    /\ lowest' = (LET candidates15 == {each2 \in {keyA :> 2, keyA :> 1 @@ keyB :> 5, keyB :> 0} : TRUE} IN CHOOSE first16 \in candidates15 : \A other17 \in candidates15 : first16 = other17 \/ (first16 /= other17 /\ (LET differs21 == CHOOSE key18 \in DOMAIN first16 \union DOMAIN other17 : ~(key18 \in DOMAIN first16 /\ key18 \in DOMAIN other17 /\ first16[key18] = other17[key18]) /\ (\A earlier19 \in DOMAIN first16 \union DOMAIN other17 : (IF earlier19 = keyA THEN 0 ELSE IF earlier19 = keyB THEN 1 ELSE IF earlier19 = signerA THEN 2 ELSE 3) < (IF key18 = keyA THEN 0 ELSE IF key18 = keyB THEN 1 ELSE IF key18 = signerA THEN 2 ELSE 3) => earlier19 \in DOMAIN first16 /\ earlier19 \in DOMAIN other17 /\ first16[earlier19] = other17[earlier19]) IN IF differs21 \in DOMAIN first16 /\ differs21 \in DOMAIN other17 THEN first16[differs21] < other17[differs21] ELSE IF differs21 \in DOMAIN first16 THEN \E later20 \in DOMAIN other17 : (IF differs21 = keyA THEN 0 ELSE IF differs21 = keyB THEN 1 ELSE IF differs21 = signerA THEN 2 ELSE 3) < (IF later20 = keyA THEN 0 ELSE IF later20 = keyB THEN 1 ELSE IF later20 = signerA THEN 2 ELSE 3) ELSE ~(\E later20 \in DOMAIN first16 : (IF differs21 = keyA THEN 0 ELSE IF differs21 = keyB THEN 1 ELSE IF differs21 = signerA THEN 2 ELSE 3) < (IF later20 = keyA THEN 0 ELSE IF later20 = keyB THEN 1 ELSE IF later20 = signerA THEN 2 ELSE 3)))))

pick_defined == ~picked => keyPair_defined /\ ({each \in {keyA :> 1 @@ keyB :> 5, keyA :> 1, keyB :> 0} : TRUE} /= {} /\ {each2 \in {keyA :> 2, keyA :> 1 @@ keyB :> 5, keyB :> 0} : TRUE} /= {})

Next == pick

Spec == Init /\ [][Next]_vars

picksTheFirstInFormalOrder_defined == ~picked \/ (signerA \in DOMAIN pairing /\ (pairing[signerA] = keyA => signerB \in DOMAIN pairing))

picksTheFirstInFormalOrder == IF ~picked THEN TRUE ELSE pairing[signerA] = keyA /\ pairing[signerB] = keyB /\ shortest = keyA :> 1 /\ lowest = keyA :> 1 @@ keyB :> 5

TypeOK ==
    /\ picked \in BOOLEAN
    /\ \A key22 \in DOMAIN pairing : key22 \in {signerB, signerA, keyB, keyA} /\ pairing[key22] \in {signerB, signerA, keyB, keyA}
    /\ \A key23 \in DOMAIN shortest : key23 \in {signerB, signerA, keyB, keyA} /\ shortest[key23] \in Int
    /\ \A key24 \in DOMAIN lowest : key24 \in {signerB, signerA, keyB, keyA} /\ lowest[key24] \in Int
====
