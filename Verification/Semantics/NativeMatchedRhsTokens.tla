---- MODULE NativeMatchedRhsTokens ----
EXTENDS Integers, TLAPS

\* A normal read return in the native decoder has selected an actual
\* state-field token or an actual incoming capture token.
NativeDecodedOperandUsesADeclaredToken(keys,fieldTokens,localTokens,names,index,token,reference) ==
    \/ \E field \in keys :
           /\ token=fieldTokens[field] /\ reference = <<"state",names[field]>>
    \/ \E slot \in 1..(index-1) :
           /\ token=localTokens[slot] /\ reference = <<"capture",slot>>

THEOREM TheMatchedResolvedReadSelectsItsDeclaredToken ==
    ASSUME NEW keys, NEW fieldTokens, NEW localTokens, NEW names, NEW index,
           \A a,b \in keys : names[a]=names[b] => a=b,
           NEW key \in keys, NEW writer \in 0..(index-1), NEW token, NEW reference,
           NativeDecodedOperandUsesADeclaredToken(keys,fieldTokens,localTokens,names,index,token,reference),
           reference=IF writer=0 THEN <<"state",names[key]>> ELSE <<"capture",writer>>
    PROVE token=IF writer=0 THEN fieldTokens[key] ELSE localTokens[writer]
PROOF
<1>state. CASE \E field \in keys : token=fieldTokens[field] /\ reference = <<"state",names[field]>>
    <2>operand. PICK field \in keys : token=fieldTokens[field] /\ reference = <<"state",names[field]>>
        BY ONLY <1>state
    <2>identity. /\ writer=0 /\ names[field]=names[key]
        BY ONLY <2>operand,(reference=IF writer=0 THEN <<"state",names[key]>> ELSE <<"capture",writer>>),SMT
    <2>. QED BY ONLY <2>operand,<2>identity,(field \in keys),(key \in keys),
        (\A a,b \in keys : names[a]=names[b] => a=b),SMT
<1>local. CASE \E slot \in 1..(index-1) : token=localTokens[slot] /\ reference = <<"capture",slot>>
    <2>operand. PICK slot \in 1..(index-1) : token=localTokens[slot] /\ reference = <<"capture",slot>>
        BY ONLY <1>local
    <2>identity. /\ writer#0 /\ slot=writer
        BY ONLY <2>operand,(reference=IF writer=0 THEN <<"state",names[key]>> ELSE <<"capture",writer>>),SMT
    <2>. QED BY ONLY <2>operand,<2>identity,SMT
<1>. QED BY ONLY <1>state,<1>local,
    NativeDecodedOperandUsesADeclaredToken(keys,fieldTokens,localTokens,names,index,token,reference),
    IsaM("blast"),SMT DEF NativeDecodedOperandUsesADeclaredToken
====
