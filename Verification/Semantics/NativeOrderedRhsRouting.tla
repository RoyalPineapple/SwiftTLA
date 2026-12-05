---- MODULE NativeOrderedRhsRouting ----
EXTENDS NativeIntAssignmentListRule, NativeMatchedRhsTokens

\* All spellings are source-accurate token lists. A capture's declaration
\* and the parameter forwarded to its child share the same spelling. The
\* ordinal in the wire is the position in that child's incoming scope.
NativeReadSyntaxIsUnambiguous(fieldTokens,localTokens,index) ==
    /\ \A k,l \in Keys : fieldTokens[k]=fieldTokens[l] => k=l
    /\ \A k \in Keys : \A j \in 1..(index-1) : fieldTokens[k] # localTokens[j]
    /\ \A j,l \in 1..(index-1) : localTokens[j]=localTokens[l] => j=l

\* Selection modeled from decodeScalarActions's stateReads + boundReads
\* lookup followed by nativeArithmeticCapture's reads[index].wire. The
\* inputs are the checked visible spellings and the actual lexical scope.
NativeDecodedTokenReference(fieldTokens,localTokens,formalNames,index,token) ==
    LET stateNames == {fieldTokens[key] : key \in Keys}
        localNames == {localTokens[j] : j \in 1..(index-1)}
    IN IF token \in stateNames
       THEN LET key == CHOOSE k \in Keys : fieldTokens[k]=token
            IN <<"state",formalNames[key]>>
       ELSE IF token \in localNames
            THEN LET position == CHOOSE j \in 1..(index-1) : localTokens[j]=token
                 IN <<"capture",position>>
            ELSE "unrecognized native operand"

\* The incoming lexical substitution map uses the source target of each
\* complete prior capture and the declaration token actually accepted for
\* that capture. Reads are selected before installing the current token.
LOCAL NativeReadTokenEntry(fieldTokens) == [key \in Keys |-> fieldTokens[key]]

LOCAL NativeTokenMapUpdates(rows,fieldTokens,localTokens,maps) ==
    maps = [i \in 0..Len(rows) |-> IF i=0 THEN NativeReadTokenEntry(fieldTokens)
        ELSE CopyReplace(Keys,maps[i-1],rows[i].target,localTokens[i])]

NativeScheduledTokenMaps(rows,fieldTokens,localTokens) ==
    CHOOSE maps : NativeTokenMapUpdates(rows,fieldTokens,localTokens,maps)

NativeOperandToken(fieldTokens,localTokens,route) ==
    IF route[1]="capture" THEN localTokens[route[2]] ELSE fieldTokens[route[2]]

\* The token column comes from actual decoded RHS leaves. A represented
\* integer read contributes the tokens of the operand inside the wrapper.
\* Shape excludes routes and can be checked independently against the
\* scheduler's literal/read/add occurrence traversal.
NativeRawCapturesUseTheReadSyntax(raw,rows,fieldTokens,localTokens,formalNames,readTokens) ==
    /\ DOMAIN raw.captures = DOMAIN rows
    /\ \A i \in DOMAIN rows :
        LET got == NativeAssignmentRhsPlan(raw.captures[i])
        IN /\ NativeReadSyntaxIsUnambiguous(fieldTokens,localTokens,i)
           /\ NativeAssignmentColumnRecord(got)
           /\ PhysicalAssignmentOperandsMatch(rows[i],got)
           /\ \A node \in 1..got.count : got.kinds[node]="read" =>
                  got.reads[node] =
                    NativeDecodedTokenReference(fieldTokens,localTokens,formalNames,i,readTokens[i][node])

\* Pair the independently matched operand token with the emitted occurrence
\* certificate. This obligation is about emitter/decoder input, before
\* looking up a wire field or slot. Its production proof must follow the
\* compiled read (and the child inside any accepted integer projection).
NativeReadTokensUseTheScheduledDeclarations(rows,fieldTokens,localTokens,readTokens) ==
    LET maps == NativeScheduledTokenMaps(rows,fieldTokens,localTokens)
    IN \A i \in DOMAIN rows :
        LET source == AssignmentRhsPlan(rows[i])
        IN \A node \in 1..source.count : source.kinds[node]="read" =>
               readTokens[i][node]=maps[i-1][source.reads[node]]

THEOREM NativeDecoderRecognizesTheDistinctFieldAndLocalTokens ==
    ASSUME NEW fieldTokens, NEW localTokens, NEW formalNames, NEW index,
           NativeReadSyntaxIsUnambiguous(fieldTokens,localTokens,index)
    PROVE
        /\ \A key \in Keys :
               NativeDecodedTokenReference(fieldTokens,localTokens,formalNames,index,fieldTokens[key]) =
                   <<"state",formalNames[key]>>
        /\ \A j \in 1..(index-1) :
               NativeDecodedTokenReference(fieldTokens,localTokens,formalNames,index,localTokens[j]) = <<"capture",j>>
PROOF
<1>state. \A key \in Keys :
       NativeDecodedTokenReference(fieldTokens,localTokens,formalNames,index,fieldTokens[key]) = <<"state",formalNames[key]>>
    <2>. TAKE key \in Keys
    <2>. DEFINE chosen == CHOOSE k \in Keys : fieldTokens[k]=fieldTokens[key]
    <2>exists. \E k \in Keys : fieldTokens[k]=fieldTokens[key]
        BY ONLY (key \in Keys), SMT
    <2>witness. chosen \in Keys /\ fieldTokens[chosen]=fieldTokens[key]
        BY ONLY <2>exists, SMT DEF chosen
    <2>identity. chosen=key
        BY ONLY (key \in Keys),<2>witness,NativeReadSyntaxIsUnambiguous(fieldTokens,localTokens,index),SMT
            DEF NativeReadSyntaxIsUnambiguous
    <2>. QED BY ONLY (key \in Keys),<2>identity,SMT DEF NativeDecodedTokenReference,chosen
<1>local. \A j \in 1..(index-1) :
       NativeDecodedTokenReference(fieldTokens,localTokens,formalNames,index,localTokens[j]) = <<"capture",j>>
    <2>. TAKE j \in 1..(index-1)
    <2>. DEFINE chosen == CHOOSE p \in 1..(index-1) : localTokens[p]=localTokens[j]
    <2>exists. \E p \in 1..(index-1) : localTokens[p]=localTokens[j]
        BY ONLY (j \in 1..(index-1)),SMT
    <2>witness. chosen \in 1..(index-1) /\ localTokens[chosen]=localTokens[j]
        BY ONLY <2>exists,SMT DEF chosen
    <2>local. /\ chosen=j /\ localTokens[j] \notin {fieldTokens[k] : k \in Keys}
        BY ONLY (j \in 1..(index-1)),<2>witness,NativeReadSyntaxIsUnambiguous(fieldTokens,localTokens,index),
            SMT DEF NativeReadSyntaxIsUnambiguous
    <2>. QED BY ONLY (j \in 1..(index-1)),<2>local,SMT DEF NativeDecodedTokenReference,chosen
<1>. QED BY ONLY <1>state,<1>local

THEOREM NativeScheduledTokenMapsNameEachLatestDeclaration ==
    ASSUME NEW rows, SupportedAssignmentList(rows), NEW fieldTokens, NEW localTokens
    PROVE \A prefix \in 0..Len(rows) : \A key \in Keys :
        NativeScheduledTokenMaps(rows,fieldTokens,localTokens)[prefix][key] =
          NativeOperandToken(fieldTokens,localTokens,DirectCopyRoutes(Keys,rows)[prefix][key])
PROOF
<1>. DEFINE count == Len(rows)
            maps == NativeScheduledTokenMaps(rows,fieldTokens,localTokens)
            routes == DirectCopyRoutes(Keys,rows)
            entry == NativeReadTokenEntry(fieldTokens)
            Advance(before,i) == CopyReplace(Keys,before,rows[i].target,localTokens[i])
            witness == [i \in 0..count |-> [key \in Keys |->
                           NativeOperandToken(fieldTokens,localTokens,routes[i][key])]]
            P(i) == \A key \in Keys :
                maps[i][key]=NativeOperandToken(fieldTokens,localTokens,routes[i][key])
<1>width. 0 \in Nat /\ count \in Nat /\ DOMAIN rows=1..count
    BY ONLY SupportedAssignmentList(rows),SMT DEF SupportedAssignmentList,count
<1>routes. /\ routes[0]=CopyEntryRoutes(Keys)
           /\ \A i \in 1..count : routes[i]=CopyReplace(Keys,routes[i-1],rows[i].target,<<"capture",i>>)
    BY ONLY <1>width,DirectCopyRoutesFollowEveryCapture DEF routes,count
<1>entry. witness[0]=entry
    BY ONLY <1>width,<1>routes,SMT,IsaM("auto")
        DEF witness,entry,NativeReadTokenEntry,NativeOperandToken,CopyEntryRoutes
<1>updates. \A i \in 1..count : witness[i]=Advance(witness[i-1],i)
    <2>. TAKE i \in 1..count
    <2>indices. i \in 0..count /\ i-1 \in 0..count
        BY ONLY <1>width,(i \in 1..count),SMT
    <2>domain. DOMAIN witness[i]=Keys /\ DOMAIN Advance(witness[i-1],i)=Keys
        BY ONLY <2>indices,SMT DEF witness,Advance,CopyReplace
    <2>all. \A key \in Keys : witness[i][key]=Advance(witness[i-1],i)[key]
        <3>. TAKE key \in Keys
        <3>update. routes[i]=CopyReplace(Keys,routes[i-1],rows[i].target,<<"capture",i>>)
            BY ONLY (i \in 1..count),<1>routes,SMT
        <3>. QED BY ONLY <2>indices,(key \in Keys),<3>update,SMT
            DEF witness,Advance,CopyReplace,NativeOperandToken
    <2>. QED BY ONLY <2>domain,<2>all,<2>indices,SMT,IsaM("auto") DEF witness,Advance,CopyReplace
<1>witness. witness=[i \in 0..count |-> IF i=0 THEN entry ELSE Advance(witness[i-1],i)]
    BY ONLY <1>width,<1>entry,<1>updates,SMT,IsaM("auto") DEF witness
<1>calls. maps=[i \in 0..count |-> IF i=0 THEN entry ELSE Advance(maps[i-1],i)]
    <2>candidate. NativeTokenMapUpdates(rows,fieldTokens,localTokens,witness)
        BY ONLY <1>witness DEF NativeTokenMapUpdates,entry,Advance,count
    <2>exists. \E candidate : NativeTokenMapUpdates(rows,fieldTokens,localTokens,candidate)
        <3>. WITNESS witness
        <3>. QED BY ONLY <2>candidate
    <2>chosen. NativeTokenMapUpdates(rows,fieldTokens,localTokens,maps)
        BY ONLY <2>exists,Zenon,IsaM("auto"),SMT DEF maps,NativeScheduledTokenMaps
    <2>. QED BY ONLY <2>chosen DEF NativeTokenMapUpdates,entry,Advance,count
<1>first. P(0)
    BY ONLY <1>width,<1>calls,<1>routes,SMT
        DEF P,NativeOperandToken,CopyEntryRoutes,entry,NativeReadTokenEntry
<1>step. \A i \in 1..count : (\A earlier \in 0..(i-1) : P(earlier)) => P(i)
    <2>. SUFFICES ASSUME NEW i \in 1..count, \A earlier \in 0..(i-1) : P(earlier)
                  PROVE P(i)
        OBVIOUS
    <2>prior. P(i-1)
        BY ONLY <1>width,(i \in 1..count),(\A earlier \in 0..(i-1) : P(earlier)),SMT
    <2>assign. maps[i]=Advance(maps[i-1],i)
        BY ONLY <1>width,(i \in 1..count),<1>calls,SMT
    <2>route. routes[i]=CopyReplace(Keys,routes[i-1],rows[i].target,<<"capture",i>>)
        BY ONLY (i \in 1..count),<1>routes,SMT
    <2>same. \A key \in Keys :
          maps[i][key]=NativeOperandToken(fieldTokens,localTokens,routes[i][key])
        <3>. TAKE key \in Keys
        <3>changed. CASE key=rows[i].target
            BY ONLY (key \in Keys),<3>changed,<2>assign,<2>route,SMT DEF Advance,CopyReplace,NativeOperandToken
        <3>kept. CASE key#rows[i].target
            BY ONLY (key \in Keys),<3>kept,<2>prior,<2>assign,<2>route,SMT
                DEF P,Advance,CopyReplace,NativeOperandToken
        <3>. QED BY ONLY <3>changed,<3>kept,SMT,IsaM("blast")
    <2>. QED BY ONLY <2>same DEF P
<1>all. \A prefix \in 0..count : P(prefix)
    BY ONLY <1>width,<1>first,<1>step,FiniteIndexedPrefixProperty,Isa
<1>. QED BY ONLY <1>all DEF P,maps,routes,count

\* The matcher identifies the resolved declaration. The decoder supplies
\* the token of the physical operand from the same RHS occurrence.
NativeMatchedReadAt(rows,raw,fieldTokens,localTokens,names,readTokens,matched,i,n) ==
    LET key == AssignmentRhsPlan(rows[i]).reads[n]
        writer == matched[i][n][3]
        reference == NativeAssignmentRhsPlan(raw.captures[i]).reads[n]
    IN /\ key \in Keys /\ writer \in 0..(i-1)
       /\ LastDirectCopy(rows,i-1,key,writer)
       /\ reference=IF writer=0 THEN <<"state",names[key]>> ELSE <<"capture",writer>>
       /\ NativeDecodedOperandUsesADeclaredToken(Keys,fieldTokens,localTokens,names,i,readTokens[i][n],reference)

NativeMatchedReadEvidence(rows,raw,fieldTokens,localTokens,names,readTokens,matched) ==
    \A i \in DOMAIN rows :
        LET plan == AssignmentRhsPlan(rows[i])
        IN \A n \in 1..plan.count : plan.kinds[n]="read" =>
               NativeMatchedReadAt(rows,raw,fieldTokens,localTokens,names,readTokens,matched,i,n)

THEOREM MatchedNativeReadsSupplyScheduledDeclarations ==
    ASSUME NEW rows, SupportedAssignmentList(rows), NEW raw,
           NEW fieldTokens, NEW localTokens, NEW names, NEW readTokens, NEW matched,
           \A a,b \in Keys : names[a]=names[b] => a=b,
           NativeMatchedReadEvidence(rows,raw,fieldTokens,localTokens,names,readTokens,matched)
    PROVE NativeReadTokensUseTheScheduledDeclarations(rows,fieldTokens,localTokens,readTokens)
PROOF
<1>. DEFINE plan(i) == AssignmentRhsPlan(rows[i])
            cell(i,n) == NativeMatchedReadAt(rows,raw,fieldTokens,localTokens,names,readTokens,matched,i,n)
<1>. SUFFICES \A i \in DOMAIN rows : \A n \in 1..plan(i).count : plan(i).kinds[n]="read" =>
          readTokens[i][n]=NativeScheduledTokenMaps(rows,fieldTokens,localTokens)[i-1][plan(i).reads[n]]
    BY DEF NativeReadTokensUseTheScheduledDeclarations,plan
<1>. TAKE i \in DOMAIN rows
<1>row. \A n \in 1..plan(i).count : plan(i).kinds[n]="read" => cell(i,n)
    BY ONLY NativeMatchedReadEvidence(rows,raw,fieldTokens,localTokens,names,readTokens,matched),(i \in DOMAIN rows),
        Zenon,SMT DEF NativeMatchedReadEvidence,plan,cell
<1>. TAKE n \in 1..plan(i).count
<1>. SUFFICES ASSUME plan(i).kinds[n]="read"
             PROVE readTokens[i][n]=NativeScheduledTokenMaps(rows,fieldTokens,localTokens)[i-1][plan(i).reads[n]]
    OBVIOUS
<1>cell. cell(i,n)
    BY ONLY <1>row,(n \in 1..plan(i).count),(plan(i).kinds[n]="read"),Zenon,SMT
<1>. DEFINE key == plan(i).reads[n]
            writer == matched[i][n][3]
            token == readTokens[i][n]
            reference == NativeAssignmentRhsPlan(raw.captures[i]).reads[n]
<1>writer. /\ key \in Keys /\ writer \in 0..(i-1) /\ LastDirectCopy(rows,i-1,key,writer)
    BY ONLY <1>cell DEF cell,NativeMatchedReadAt,key,plan,writer
<1>wire. reference=IF writer=0 THEN <<"state",names[key]>> ELSE <<"capture",writer>>
    BY ONLY <1>cell DEF cell,NativeMatchedReadAt,key,plan,writer,reference
<1>decoded. NativeDecodedOperandUsesADeclaredToken(Keys,fieldTokens,localTokens,names,i,token,reference)
    BY ONLY <1>cell DEF cell,NativeMatchedReadAt,token,reference
<1>selected. token=IF writer=0 THEN fieldTokens[key] ELSE localTokens[writer]
    <2>state. ASSUME NEW field \in Keys, token=fieldTokens[field], reference= <<"state",names[field]>>
              PROVE token=IF writer=0 THEN fieldTokens[key] ELSE localTokens[writer]
        <3>matched. /\ writer=0 /\ names[field]=names[key]
            BY ONLY <1>wire,(reference= <<"state",names[field]>>),SMT
        <3>key. field=key
            BY ONLY <1>writer,<3>matched,(field \in Keys),(\A a,b \in Keys : names[a]=names[b] => a=b),SMT
        <3>. QED BY ONLY <3>matched,<3>key,(token=fieldTokens[field]),SMT
    <2>capture. ASSUME NEW slot \in 1..(i-1), token=localTokens[slot], reference= <<"capture",slot>>
                PROVE token=IF writer=0 THEN fieldTokens[key] ELSE localTokens[writer]
        <3>matched. /\ writer#0 /\ slot=writer
            BY ONLY <1>wire,(reference= <<"capture",slot>>),SMT
        <3>. QED BY ONLY <3>matched,(token=localTokens[slot]),SMT
    <2>. QED BY ONLY <1>decoded,<2>state,<2>capture,Zenon,SMT DEF NativeDecodedOperandUsesADeclaredToken
<1>prefix. i-1 \in 0..Len(rows)
    BY ONLY SupportedAssignmentList(rows),(i \in DOMAIN rows),SMT DEF SupportedAssignmentList
<1>route. DirectCopyRoutes(Keys,rows)[i-1][key]=DirectCopyReference(key,writer)
    BY ONLY <1>prefix,<1>writer,SupportedAssignmentList(rows),RecordedWriterSuppliesTheProjectedRead,SMT
        DEF SupportedAssignmentList
<1>mapped. NativeScheduledTokenMaps(rows,fieldTokens,localTokens)[i-1][key]=
    NativeOperandToken(fieldTokens,localTokens,DirectCopyRoutes(Keys,rows)[i-1][key])
    BY ONLY <1>prefix,<1>writer,SupportedAssignmentList(rows),NativeScheduledTokenMapsNameEachLatestDeclaration,SMT
<1>scheduled. token=NativeScheduledTokenMaps(rows,fieldTokens,localTokens)[i-1][key]
    BY ONLY <1>selected,<1>route,<1>mapped,SMT DEF NativeOperandToken,DirectCopyReference
<1>. QED BY ONLY <1>scheduled DEF key,token

THEOREM NativeRhsRoutesFollowDecodedReadTokens ==
    ASSUME NEW rows, SupportedAssignmentList(rows),
           NEW raw, NEW fieldTokens, NEW localTokens, NEW names, NEW counter, NEW readTokens,
           NativeCopyKnownRoles(raw,Keys,names,counter),
           NativeRawCapturesUseTheReadSyntax(raw,rows,fieldTokens,localTokens,names,readTokens),
           NativeReadTokensUseTheScheduledDeclarations(rows,fieldTokens,localTokens,readTokens)
    PROVE LET physical == NativeAssignmentRekey(raw,names,counter).captures
          IN /\ NativeAssignmentReadNamesAreKnown(raw,names)
             /\ DOMAIN physical=DOMAIN rows
             /\ \A i \in DOMAIN rows : PhysicalAssignmentReadsNameWriters(rows,i,physical[i])
             /\ \A i \in DOMAIN rows : PhysicalAssignmentReadsMatchRoutes(rows,i,physical[i])
PROOF
<1>. DEFINE physical == NativeAssignmentRekey(raw,names,counter).captures
            count == Len(rows)
            decoded(i) == NativeAssignmentRhsPlan(raw.captures[i])
            maps == NativeScheduledTokenMaps(rows,fieldTokens,localTokens)
<1>shape. count \in Nat /\ DOMAIN rows=1..count /\ DOMAIN raw.captures=DOMAIN rows
    BY ONLY SupportedAssignmentList(rows),
        NativeRawCapturesUseTheReadSyntax(raw,rows,fieldTokens,localTokens,names,readTokens),
        SMT DEF SupportedAssignmentList,NativeRawCapturesUseTheReadSyntax,count
<1>inverse. \A key \in Keys : NativeCopyKey(Keys,names,counter,names[key])=key
    BY ONLY NativeCopyKnownRoles(raw,Keys,names,counter),SMT DEF NativeCopyKnownRoles,NativeCopyKey
<1>tokenMaps. \A prefix \in 0..count : \A key \in Keys :
         maps[prefix][key]=NativeOperandToken(fieldTokens,localTokens,DirectCopyRoutes(Keys,rows)[prefix][key])
    BY ONLY SupportedAssignmentList(rows),NativeScheduledTokenMapsNameEachLatestDeclaration DEF maps,count
<1>allWriters. \A key : \A prefix \in 0..count :
    \E writer \in 0..prefix : LastDirectCopy(rows,prefix,key,writer)
    BY ONLY <1>shape,EveryFiniteCopyPrefixHasALastWriter,IsaM("blast"),SMT DEF count
<1>domain. DOMAIN physical = DOMAIN rows
    BY ONLY <1>shape,SMT DEF physical,NativeAssignmentRekey
<1>rows. \A i \in DOMAIN rows :
    /\ PhysicalAssignmentReadsNameWriters(rows,i,physical[i])
    /\ \A node \in 1..decoded(i).count :
           (decoded(i).kinds[node]="read" /\ decoded(i).reads[node][1]="state") =>
               decoded(i).reads[node][2] \in {names[key] : key \in Keys}
    <2>. TAKE i \in DOMAIN rows
    <2>. DEFINE row == rows[i]
                original == AssignmentRhsPlan(row)
                got == decoded(i)
                out == physical[i]
                prefix == i-1
                view == row.view
    <2>index. i \in 1..count /\ prefix \in 0..count /\ prefix \in Nat
        BY ONLY (i \in DOMAIN rows),<1>shape,SMT DEF prefix
    <2>input. /\ NativeReadSyntaxIsUnambiguous(fieldTokens,localTokens,i)
              /\ NativeAssignmentColumnRecord(got)
              /\ PhysicalAssignmentOperandsMatch(row,got)
              /\ \A node \in 1..got.count : got.kinds[node]="read" =>
                    got.reads[node]=NativeDecodedTokenReference(fieldTokens,localTokens,names,i,readTokens[i][node])
        BY ONLY (i \in DOMAIN rows),NativeRawCapturesUseTheReadSyntax(raw,rows,fieldTokens,localTokens,names,readTokens),SMT
            DEF NativeRawCapturesUseTheReadSyntax,row,got,decoded
    <2>tokenScope.
        /\ \A k \in Keys :
              NativeDecodedTokenReference(fieldTokens,localTokens,names,i,fieldTokens[k]) = <<"state",names[k]>>
        /\ \A j \in 1..prefix :
              NativeDecodedTokenReference(fieldTokens,localTokens,names,i,localTokens[j]) = <<"capture",j>>
        BY ONLY <2>input,NativeDecoderRecognizesTheDistinctFieldAndLocalTokens DEF prefix
    <2>sameShape. /\ got.count=original.count /\ PhysicalAssignmentOperandsMatch(row,out)
        BY ONLY <2>input,<1>shape,(i \in DOMAIN rows),SMT
            DEF PhysicalAssignmentOperandsMatch,NativeAssignmentColumnRecord,original,got,decoded,out,physical,NativeAssignmentRekey
    <2>source. /\ row.emitted.origins \in [1..row.emitted.count -> DOMAIN view.kinds]
               /\ AllNodePayloadsMatchSource(view,row.emitted)
               /\ TypedVisitedSourceInputs(view,row.emitted)
        BY ONLY (i \in DOMAIN rows),SupportedAssignmentList(rows),SMT
            DEF SupportedAssignmentList,AssignmentRhsCertificate,LiteralReadAddCertificate,row,view
    <2>reads. \A node \in 1..original.count : original.kinds[node]="read" =>
        LET key == original.reads[node]
        IN /\ key \in Keys
           /\ CopyReceiptNamesWriter(rows,prefix,key,out.reads[node])
           /\ (got.reads[node][1]="state" => got.reads[node][2]=names[key])
        <3>. TAKE node \in 1..original.count
        <3>. SUFFICES ASSUME original.kinds[node]="read"
                      PROVE /\ original.reads[node] \in Keys
                            /\ CopyReceiptNamesWriter(rows,prefix,original.reads[node],out.reads[node])
                            /\ (got.reads[node][1]="state" => got.reads[node][2]=names[original.reads[node]])
            OBVIOUS
        <3>. DEFINE key == original.reads[node]
                    origin == row.emitted.origins[node]
                    token == readTokens[i][node]
        <3>nodes. /\ node \in 1..row.emitted.count /\ row.emitted.nodes[node].kind="read"
                  /\ key=row.emitted.nodes[node].payload /\ node \in 1..got.count /\ got.kinds[node]="read"
            BY ONLY (node \in 1..original.count),(original.kinds[node]="read"),<2>input,SMT
                DEF key,original,AssignmentRhsPlan,ExtractedNodePlan,PhysicalAssignmentOperandsMatch
        <3>aligned. /\ origin \in DOMAIN view.kinds /\ view.kinds[origin]="read" /\ key=view.reads[origin] /\ key \in Keys
            BY ONLY <3>nodes,<2>source,SMT DEF origin,AllNodePayloadsMatchSource,NodePayloadMatchesSource,TypedVisitedSourceInputs
        <3>writer. PICK j \in 0..prefix : LastDirectCopy(rows,prefix,key,j)
            BY ONLY <2>index,<1>allWriters,SMT
        <3>route. DirectCopyRoutes(Keys,rows)[prefix][key]=DirectCopyReference(key,j)
            BY ONLY <2>index,<3>writer,<3>aligned,RecordedWriterSuppliesTheProjectedRead,SMT DEF count
        <3>spelling. token=maps[prefix][key]
            BY ONLY (i \in DOMAIN rows),(node \in 1..original.count),(original.kinds[node]="read"),
                NativeReadTokensUseTheScheduledDeclarations(rows,fieldTokens,localTokens,readTokens),SMT
                DEF NativeReadTokensUseTheScheduledDeclarations,token,maps,original,row,prefix,key
        <3>token. token=IF j=0 THEN fieldTokens[key] ELSE localTokens[j]
            BY ONLY <3>spelling,<1>tokenMaps,<2>index,<3>aligned,<3>route,SMT
                DEF NativeOperandToken,DirectCopyReference
        <3>lookup. got.reads[node]=NativeDecodedTokenReference(fieldTokens,localTokens,names,i,token)
            BY ONLY <3>nodes,<2>input,SMT DEF token
        <3>read. got.reads[node]=IF j=0 THEN <<"state",names[key]>> ELSE <<"capture",j>>
            <4>state. CASE j=0
                BY ONLY <4>state,<3>token,<3>lookup,<3>aligned,<2>tokenScope,SMT
            <4>local. CASE j#0
                <5>prior. j \in 1..prefix
                    BY ONLY <4>local,(j \in 0..prefix),<2>index,SMT
                <5>. QED BY ONLY <4>local,<5>prior,<3>token,<3>lookup,<2>tokenScope,SMT
            <4>. QED BY ONLY <4>state,<4>local,SMT,IsaM("blast")
        <3>rekey. out.reads[node] =
                  IF got.reads[node][1]="state" THEN <<"state",NativeCopyKey(Keys,names,counter,got.reads[node][2])>>
                  ELSE got.reads[node]
            BY ONLY <1>shape,(i \in DOMAIN rows),<3>nodes,<2>input,SMT
                DEF out,physical,got,decoded,NativeAssignmentRekey,NativeAssignmentColumnRecord
        <3>same. out.reads[node]=DirectCopyReference(key,j)
            BY ONLY <3>rekey,<3>read,<3>aligned,<1>inverse,SMT DEF DirectCopyReference
        <3>last. CopyReceiptNamesWriter(rows,prefix,key,out.reads[node])
            BY ONLY <3>writer,<3>same,SMT DEF CopyReceiptNamesWriter,CopyReceiptOrdinal,DirectCopyReference
        <3>. QED BY ONLY <3>aligned,<3>last,<3>read,SMT DEF key
    <2>. QED BY ONLY <2>sameShape,<2>reads,<2>input,SMT
        DEF PhysicalAssignmentReadsNameWriters,PhysicalAssignmentOperandsMatch,row,original,prefix,out,got
<1>known. NativeAssignmentReadNamesAreKnown(raw,names)
    BY ONLY <1>shape,<1>rows,SMT DEF NativeAssignmentReadNamesAreKnown,decoded
<1>routes. \A i \in DOMAIN rows : PhysicalAssignmentReadsMatchRoutes(rows,i,physical[i])
    BY ONLY <1>shape,<1>rows,NamedAssignmentOperandsMatchTheirRoutes,SMT
<1>. QED BY ONLY <1>known,<1>domain,<1>rows,<1>routes

THEOREM NativeDecodedReadsUseTheCertifiedAssignmentHistory ==
    ASSUME NEW rows, SupportedAssignmentList(rows),
           NEW raw, NEW fieldTokens, NEW localTokens, NEW names, NEW counter, NEW readTokens,
           NativeCopyKnownRoles(raw,Keys,names,counter),
           NativeRawCapturesUseTheReadSyntax(raw,rows,fieldTokens,localTokens,names,readTokens),
           NativeReadTokensUseTheScheduledDeclarations(rows,fieldTokens,localTokens,readTokens),
           NEW before \in AssignmentBindings, NEW shared, AssignmentListHistory(FALSE,before,rows,shared)
    PROVE LET plan == NativeAssignmentRekey(raw,names,counter)
          IN /\ \A i \in DOMAIN rows : PhysicalAssignmentReadsMatchRoutes(rows,i,plan.captures[i])
             /\ NativeAssignmentCaptureHistory(before,plan,Len(rows),
                    NativeAssignmentProjectedHistory(shared,Len(rows)))
PROOF
<1>. DEFINE plan == NativeAssignmentRekey(raw,names,counter)
<1>routes. \A i \in DOMAIN rows : PhysicalAssignmentReadsMatchRoutes(rows,i,plan.captures[i])
    BY NativeRhsRoutesFollowDecodedReadTokens DEF plan
<1>history. NativeAssignmentCaptureHistory(before,plan,Len(rows),
                   NativeAssignmentProjectedHistory(shared,Len(rows)))
    BY ONLY <1>routes,SupportedAssignmentList(rows),(before \in AssignmentBindings),
        AssignmentListHistory(FALSE,before,rows,shared),PhysicalNativeCapturePlansUseTheCertifiedAssignmentHistory,SMT
        DEF SupportedAssignmentList
<1>. QED BY ONLY <1>routes,<1>history DEF plan
====
