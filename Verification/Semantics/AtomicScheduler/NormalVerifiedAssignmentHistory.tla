---- MODULE NormalVerifiedAssignmentHistory ----
EXTENDS WholeVerifiedAction, LocallyCheckedAssignmentReads, ComparedReturnedRhsSlot,
        NativeIntAssignmentListRule, RenderedIntAssignmentActionRule, CompiledAssignmentEntry

LOCAL PlanAt(check,i) == AssignmentRhsPlan(check.rows[i])
LOCAL NativeAt(check,i) == check.native.captures[i]
LOCAL RenderedAt(check,i) == check.rendered.plans[i]
LOCAL ScheduledReplayRows(check) ==
    [i \in DOMAIN check.rows |->
        [target |-> check.rows[i].target, view |-> check.rows[i].view,
         emitted |-> check.rows[i].emitted, inverse |-> check.rows[i].inverse,
         fallback |-> check.rows[i].fallback, binding |-> check.scheduled[i].name]]

LOCAL THEOREM ScheduledReplayRowsRetainTheCertificate ==
    ASSUME NEW check, SupportedAssignmentList(check.rows)
    PROVE SupportedAssignmentList(ScheduledReplayRows(check))
PROOF
<1>. DEFINE rows == check.rows
            replay == ScheduledReplayRows(check)
<1>shape. Len(rows) \in Nat /\ DOMAIN rows=1..Len(rows)
    BY ONLY SupportedAssignmentList(check.rows) DEF rows,SupportedAssignmentList
<1>domain. DOMAIN replay=DOMAIN rows /\ Len(replay)=Len(rows)
    BY ONLY <1>shape,SMT DEF rows,replay,ScheduledReplayRows
<1>each. \A i \in DOMAIN replay :
           replay[i].target \in Keys /\ AssignmentRhsCertificate(replay[i])
    <2>. TAKE i \in DOMAIN replay
    <2>source. rows[i].target \in Keys /\ AssignmentRhsCertificate(rows[i])
        BY ONLY <1>domain,(i \in DOMAIN replay),SupportedAssignmentList(check.rows),SMT
            DEF rows,SupportedAssignmentList
    <2>. QED BY ONLY <2>source,(i \in DOMAIN replay),SMT DEF rows,replay,ScheduledReplayRows,AssignmentRhsCertificate
<1>. QED BY ONLY <1>shape,<1>domain,<1>each,SMT DEF SupportedAssignmentList

LOCAL ScheduledReadCell(check,i,n) ==
    check.scheduled[i].value[check.rows[i].emitted.origins[n]]
LOCAL DeclarationOperation(check,key,slot) ==
    IF slot=0 THEN <<"state",check.entryIDs[key]>>
    ELSE <<"binding",check.definitions[slot].binder>>

LOCAL DeclaredReadOperation(check,i,n) ==
    DeclarationOperation(check,PlanAt(check,i).reads[n],check.selected[i][n])

LOCAL DistinctReadDeclarationIDs(check,slots) ==
    /\ \A x,y \in Keys : check.entryIDs[x]=check.entryIDs[y] => x=y
    /\ \A x,y \in slots : check.definitions[x].binder=check.definitions[y].binder => x=y

LOCAL DecodedReadUsesOperation(check,prefix,reference,operation) ==
    \/ \E field \in Keys :
         /\ reference= <<"state",field>>
         /\ operation= <<"state",check.entryIDs[field]>>
    \/ \E writer \in 1..prefix :
         /\ reference= <<"capture",writer>>
         /\ operation= <<"binding",check.definitions[writer].binder>>

LOCAL THEOREM TheMatchedOperationIdentifiesTheDecodedDeclaration ==
    ASSUME NEW check, NEW prefix \in Nat, NEW key \in Keys, NEW slot \in 0..prefix,
           DistinctReadDeclarationIDs(check,1..prefix), NEW reference,
           DecodedReadUsesOperation(check,prefix,reference,DeclarationOperation(check,key,slot))
    PROVE reference=DirectCopyReference(key,slot)
PROOF
<1>. DEFINE operation == DeclarationOperation(check,key,slot)
<1>state. ASSUME NEW field \in Keys, reference= <<"state",field>>,
                 operation= <<"state",check.entryIDs[field]>>
           PROVE reference=DirectCopyReference(key,slot)
    <2>entry. /\ slot=0 /\ check.entryIDs[key]=check.entryIDs[field]
        BY ONLY (operation= <<"state",check.entryIDs[field]>>),SMT DEF operation,DeclarationOperation
    <2>identity. field=key
        BY ONLY DistinctReadDeclarationIDs(check,1..prefix),(key \in Keys),(field \in Keys),<2>entry,SMT
            DEF DistinctReadDeclarationIDs
    <2>. QED BY ONLY <2>entry,<2>identity,(reference= <<"state",field>>),SMT DEF DirectCopyReference
<1>binding. ASSUME NEW writer \in 1..prefix, reference= <<"capture",writer>>,
                   operation= <<"binding",check.definitions[writer].binder>>
             PROVE reference=DirectCopyReference(key,slot)
    <2>local. /\ slot#0 /\ check.definitions[slot].binder=check.definitions[writer].binder
        BY ONLY (operation= <<"binding",check.definitions[writer].binder>>),SMT DEF operation,DeclarationOperation
    <2>inPrefix. slot \in 1..prefix
        BY ONLY <2>local,(slot \in 0..prefix),SMT
    <2>identity. writer=slot
        BY ONLY DistinctReadDeclarationIDs(check,1..prefix),(writer \in 1..prefix),<2>inPrefix,<2>local,SMT
            DEF DistinctReadDeclarationIDs
    <2>. QED BY ONLY <2>local,<2>identity,(reference= <<"capture",writer>>),SMT DEF DirectCopyReference
<1>. QED BY ONLY DecodedReadUsesOperation(check,prefix,reference,DeclarationOperation(check,key,slot)),
                 <1>state,<1>binding,SMT DEF DecodedReadUsesOperation,operation

\* A name check reads the actual substituted source occurrence and the
\* actual physical operands. It compares only the selected declaration.
CheckedDeclaredRead(check,i,n) ==
    /\ PlanAt(check,i).reads[n] \in Keys /\ check.selected[i][n] \in 0..(i-1)
    /\ ScheduledReadCell(check,i,n).kind="read"
    /\ check.nodes[i].original[n].children= <<>> /\ check.nodes[i].value[n].children= <<>>
    /\ check.nodes[i].value[n].resultType="int"
    /\ check.nodes[i].original[n].operation=DeclaredReadOperation(check,i,n)
    /\ ScheduledReadCell(check,i,n).payload =
           StateExprReplaceReadName(check.incoming[i],PlanAt(check,i).reads[n])
    /\ ScheduledReadCell(check,i,n).payload =
           IF check.selected[i][n]=0 THEN PlanAt(check,i).reads[n]
           ELSE check.scheduled[check.selected[i][n]].name
    /\ DecodedReadUsesOperation(check,i-1,NativeAt(check,i).reads[n],check.nodes[i].value[n].operation)
    /\ DecodedReadUsesOperation(check,i-1,RenderedAt(check,i).reads[n],check.nodes[i].value[n].operation)

CheckedDefinitionScalarNodes(plan,nodes) ==
    /\ DOMAIN nodes.original=1..plan.count /\ DOMAIN nodes.value=1..plan.count
    /\ \A n \in 1..plan.count :
        LET original == nodes.original[n]
            value == nodes.value[n]
            left == plan.left[n]
            right == plan.right[n]
        IN /\ value.resultType="int"
           /\ IF plan.kinds[n]="add"
              THEN /\ value.operation="add"
                   /\ original.children = <<nodes.original[left],nodes.original[right]>>
                   /\ value.children = <<nodes.value[left],nodes.value[right]>>
              ELSE /\ original.children = <<>> /\ value.children = <<>>
                   /\ (plan.kinds[n]="literal" => value.operation = <<"literal",plan.literals[n]>>)

LOCAL ScheduledNamesDistinct(check) ==
    \A i \in DOMAIN check.rows :
        /\ check.scheduled[i].name \notin Keys
        /\ \A j \in DOMAIN check.rows : check.scheduled[i].name=check.scheduled[j].name => i=j

\* The incoming name maps and the flattened trees are witnesses checked by
\* adjacent and local equations. Neither supplies a latest-writer index.
ComparedAssignmentOutputChecks(check,before) ==
    /\ SupportedAssignmentList(check.rows)
    /\ DOMAIN check.scheduled=DOMAIN check.rows
    /\ RecordedNameMapsFollowRows(ScheduledReplayRows(check),check.incoming)
    /\ DistinctReadDeclarationIDs(check,DOMAIN check.rows)
    /\ ScheduledNamesDistinct(check)
    /\ \A i \in DOMAIN check.rows :
          /\ RootedRhsProjection(PlanAt(check,i),check.nodes[i],check.definitions[i])
          /\ CheckedDefinitionScalarNodes(PlanAt(check,i),check.nodes[i])
          /\ PhysicalAssignmentOperandsMatch(check.rows[i],NativeAt(check,i))
          /\ PhysicalAssignmentOperandsMatch(check.rows[i],RenderedAt(check,i))
          /\ RenderedRhsTerms(RenderedAt(check,i),before,HistoryPrefix(check.rendered.roots,i-1),
                               check.rendered.starts[i],check.rendered.terms[i])
          /\ RenderedRhsGuards(RenderedAt(check,i),check.rendered.terms[i],check.rendered.guards[i])
          /\ check.rendered.roots[i]=check.rendered.terms[i][PlanAt(check,i).count]
          /\ \A n \in 1..PlanAt(check,i).count : PlanAt(check,i).kinds[n]="read" =>
                 CheckedDeclaredRead(check,i,n)

LOCAL ComparedDefinitionAtVisit(comparison,start,i) ==
    LET task == ResolvedComparisonTop(comparison[VerifierAssignmentVisitTime(start,i)])
    IN ResolvedReturnedDefinition(task.first,task.second)

ComparedBlockHistories(check,before,comparison,start) ==
    /\ \A i \in DOMAIN check.rows :
       \A n \in 1..PlanAt(check,i).count : PlanAt(check,i).kinds[n]="read" =>
           /\ LastDirectCopy(check.rows,i-1,PlanAt(check,i).reads[n],check.selected[i][n])
           /\ check.nodes[i].original[n].operation=check.nodes[i].value[n].operation
           /\ check.nodes[i].value[n].operation=DeclaredReadOperation(check,i,n)
           /\ \E depth,path : PairedRhsPath(PlanAt(check,i),check.nodes[i],
                ComparedDefinitionAtVisit(comparison,start,i),n,depth,path)
    /\ \E history :
       /\ AssignmentListHistory(FALSE,before,check.rows,history)
       /\ AssignmentListHistory(TRUE,before,check.rows,history)
       /\ NativeAssignmentCaptureHistory(before,check.native,Len(check.rows),
                    NativeAssignmentProjectedHistory(history,Len(check.rows)))
       /\ \A i \in 0..Len(check.rows) :
             /\ AssignmentPrefixMeaning(before,check.rows,history,i)
             /\ RenderedAssignmentHistoryAt(check.rows,before,check.rendered,history,i)

LOCAL THEOREM EntryComparisonsSupplyBothCertifiedHistories ==
    ASSUME NEW check, NEW before \in AssignmentBindings,
           ComparedAssignmentOutputChecks(check,before),
           NEW first, NEW second, NEW parameters, NEW steps, NEW comparison, NEW observations,
           ActualVerifierNormalReturn(first,second,parameters,steps,comparison,observations,check.definitions),
           NEW rawSpine, NEW start \in Nat, VerifierAssignmentEntry(first,rawSpine,Len(check.rows),start)
    PROVE ComparedBlockHistories(check,before,comparison,start)
PROOF
<1>. DEFINE rows == check.rows
             replay == ScheduledReplayRows(check)
             normal == ActualVerifierNormalReturn(first,second,parameters,steps,comparison,observations,check.definitions)
             pair(i) == VerifierPairedDefinitionAt(comparison,i,start)
             observed(i) == VerifierDefinitionCompareAt(observations,i,start)
             d(i) == ResolvedReturnedDefinition(rawSpine[i],pair(i))
             read(i,n) == PlanAt(check,i).kinds[n]="read"
             writer(i,n) == LastDirectCopy(rows,i-1,PlanAt(check,i).reads[n],check.selected[i][n])
<1>shape. /\ SupportedAssignmentList(rows) /\ Len(rows) \in Nat /\ DOMAIN rows=1..Len(rows)
    BY ONLY ComparedAssignmentOutputChecks(check,before),SMT DEF rows,ComparedAssignmentOutputChecks,SupportedAssignmentList
<1>actual. \A i \in DOMAIN rows :
    /\ ResolvedComparisonTop(comparison[VerifierAssignmentVisitTime(start,i)]).first=rawSpine[i]
    /\ observed(i).pops \in Nat
    /\ AcceptedDefine(rawSpine[i],pair(i),observed(i).types,observed(i).pops)
    /\ check.definitions[i]=d(i)
    <2>. TAKE i \in DOMAIN rows
    <2>bounds. i \in 1..Len(rows)
        BY ONLY <1>shape,(i \in DOMAIN rows),SMT
    <2>. QED BY ONLY normal,<1>shape,<2>bounds,(start \in Nat),VerifierAssignmentEntry(first,rawSpine,Len(check.rows),start),
        TheActualVerifierReturnsEveryDefinitionThatItCompared,SMTT(20) DEF rows,pair,observed,d,VerifierAssignmentVisitTime
<1>maps. RecordedNameMapsFollowRows(replay,check.incoming)
    BY ONLY ComparedAssignmentOutputChecks(check,before) DEF replay,ComparedAssignmentOutputChecks
<1>replayFacts. SupportedAssignmentList(replay) /\ DOMAIN replay=DOMAIN rows
    BY ONLY <1>shape,ScheduledReplayRowsRetainTheCertificate,SMT
        DEF rows,replay,ScheduledReplayRows
<1>replayFields. \A j \in DOMAIN rows :
    /\ replay[j].target=rows[j].target /\ replay[j].binding=check.scheduled[j].name
    BY ONLY SMT DEF rows,replay,ScheduledReplayRows
<1>names. ScheduledNamesDistinct(check)
    BY ONLY ComparedAssignmentOutputChecks(check,before),PTL DEF ComparedAssignmentOutputChecks
<1>reads. \A i \in DOMAIN rows : \A n \in 1..PlanAt(check,i).count : read(i,n) =>
    /\ writer(i,n)
    /\ check.nodes[i].original[n].operation=check.nodes[i].value[n].operation
    /\ check.nodes[i].value[n].operation=DeclaredReadOperation(check,i,n)
    /\ \E depth,path : PairedRhsPath(PlanAt(check,i),check.nodes[i],d(i),n,depth,path)
    <2>. TAKE i \in DOMAIN rows
    <2>. TAKE n \in 1..PlanAt(check,i).count
    <2>. SUFFICES ASSUME read(i,n) PROVE
         /\ writer(i,n)
         /\ check.nodes[i].original[n].operation=check.nodes[i].value[n].operation
         /\ check.nodes[i].value[n].operation=DeclaredReadOperation(check,i,n)
         /\ \E depth,path : PairedRhsPath(PlanAt(check,i),check.nodes[i],d(i),n,depth,path)
        OBVIOUS
    <2>checked. CheckedDeclaredRead(check,i,n)
        BY ONLY ComparedAssignmentOutputChecks(check,before),(i \in DOMAIN rows),
           (n \in 1..PlanAt(check,i).count),read(i,n),SMT DEF rows,ComparedAssignmentOutputChecks,read
    <2>recordedRoot. RootedRhsProjection(PlanAt(check,i),check.nodes[i],check.definitions[i])
        BY ONLY ComparedAssignmentOutputChecks(check,before),(i \in DOMAIN rows),SMT
           DEF rows,ComparedAssignmentOutputChecks
    <2>returnedDefinition. check.definitions[i]=d(i)
        BY ONLY <1>actual,(i \in DOMAIN rows),SMT
    <2>root. RootedRhsProjection(PlanAt(check,i),check.nodes[i],d(i))
        BY ONLY <2>recordedRoot,<2>returnedDefinition,SMT
    <2>comparison. /\ observed(i).pops \in Nat
                     /\ AcceptedDefine(rawSpine[i],pair(i),observed(i).types,observed(i).pops)
        BY ONLY <1>actual,(i \in DOMAIN rows),SMT
    <2>projectionRoots. /\ d(i).original=rawSpine[i].value /\ d(i).value=pair(i).value
        BY ONLY SMT DEF d,ResolvedReturnedDefinition
    <2>scalarShape. CheckedDefinitionScalarNodes(PlanAt(check,i),check.nodes[i])
        BY ONLY ComparedAssignmentOutputChecks(check,before),(i \in DOMAIN rows),SMT
           DEF rows,ComparedAssignmentOutputChecks
    <2>arity. \A p \in 1..PlanAt(check,i).count : PlanAt(check,i).kinds[p]="add" =>
                  Len(check.nodes[i].original[p].children)=2
        BY ONLY <2>scalarShape,IsaM("simp"),SMT DEF CheckedDefinitionScalarNodes
    <2>certificate. AssignmentRhsCertificate(rows[i])
        BY ONLY <1>shape,(i \in DOMAIN rows),SMT DEF SupportedAssignmentList
    <2>. DEFINE plan == PlanAt(check,i)
    <2>expression. PartialExpressionPlan(plan.count,plan.kinds,plan.literals,plan.reads,
                              plan.left,plan.right,Keys,before)
        BY ONLY <2>certificate,(before \in AssignmentBindings),LiteralReadAddCertificateSuppliesExpressionParent,SMT
           DEF plan,PlanAt,rows,AssignmentRhsCertificate,AssignmentRhsPlan,AssignmentBindings,AssignmentIntValues
    <2>ranges. \A p \in 1..plan.count : plan.kinds[p]="add" =>
                   /\ plan.left[p] \in 1..plan.count /\ plan.right[p] \in 1..plan.count
        BY ONLY <2>expression,SMT DEF PartialExpressionPlan,ExpressionPlan
    <2>addSlots. ReturnedAddSlotsAreInBounds(plan,check.nodes[i])
        BY ONLY <2>arity,<2>ranges,SMT DEF ReturnedAddSlotsAreInBounds,plan
    <2>sameOperation. check.nodes[i].original[n].operation=check.nodes[i].value[n].operation
        BY ONLY <2>root,<2>comparison,<2>projectionRoots,<2>addSlots,(n \in 1..PlanAt(check,i).count),
            TheReturnedVerifierPairAgreesAtThePhysicalSlot,SMT DEF plan
    <2>rawOperation. check.nodes[i].original[n].operation=DeclaredReadOperation(check,i,n)
        BY ONLY <2>checked,PTL DEF CheckedDeclaredRead
    <2>returnedOperation. check.nodes[i].value[n].operation=DeclaredReadOperation(check,i,n)
        BY ONLY <2>rawOperation,<2>sameOperation,SMT
    <2>path. \E depth,path : PairedRhsPath(PlanAt(check,i),check.nodes[i],d(i),n,depth,path)
        BY ONLY <2>root,(n \in 1..PlanAt(check,i).count),EveryPhysicalSlotFollowsBothReturnedRoots,SMT
    <2>. DEFINE slot == check.selected[i][n]
                key == PlanAt(check,i).reads[n]
                rawName == ScheduledReadCell(check,i,n).payload
    <2>selectedBounds. /\ key \in Keys /\ slot \in 0..(i-1)
        BY ONLY <2>checked,PTL DEF slot,key,CheckedDeclaredRead
    <2>incomingLookup. rawName=StateExprReplaceReadName(check.incoming[i],key)
        BY ONLY <2>checked,PTL DEF key,rawName,CheckedDeclaredRead
    <2>prefix. 1..(i-1) \subseteq DOMAIN rows
        BY ONLY (i \in DOMAIN rows),<1>shape,SMT
    <2>sourceName. rawName=IF slot=0 THEN key ELSE check.scheduled[slot].name
        BY ONLY <2>checked,PTL DEF slot,key,rawName,CheckedDeclaredRead
    <2>selectedName. rawName=IF slot=0 THEN key ELSE replay[slot].binding
        BY ONLY <2>sourceName,<2>selectedBounds,<2>prefix,<1>replayFields,SMT
    <2>fresh. /\ \A earlier \in 1..(i-1) : replay[earlier].binding \notin Keys
              /\ \A p,q \in 1..(i-1) : replay[p].binding=replay[q].binding => p=q
        BY ONLY <2>prefix,<1>replayFields,<1>names,SMT DEF ScheduledNamesDistinct,rows
    <2>replayWriter. LastDirectCopy(replay,i-1,key,slot)
        BY ONLY (i \in DOMAIN rows),<1>replayFacts,<1>maps,<2>selectedBounds,<2>incomingLookup,<2>selectedName,<2>fresh,
            TheCheckedScheduledReadHasItsPrewriteDefinition,SMT
    <2>writer. writer(i,n)
        BY ONLY <2>replayWriter,<2>prefix,<1>replayFields,SMT
            DEF writer,slot,key,LastDirectCopy
    <2>. QED BY ONLY <2>writer,<2>path,<2>sameOperation,<2>returnedOperation
<1>declarationIDs. DistinctReadDeclarationIDs(check,DOMAIN rows)
    BY ONLY ComparedAssignmentOutputChecks(check,before),PTL DEF rows,ComparedAssignmentOutputChecks
<1>routes. \A i \in DOMAIN rows :
    /\ PhysicalAssignmentReadsMatchRoutes(rows,i,NativeAt(check,i))
    /\ PhysicalAssignmentReadsMatchRoutes(rows,i,RenderedAt(check,i))
    <2>. TAKE i \in DOMAIN rows
    <2>shape. /\ i-1 \in 0..Len(rows) /\ i-1 \in Nat
              /\ 1..(i-1) \subseteq DOMAIN rows
              /\ PhysicalAssignmentOperandsMatch(rows[i],NativeAt(check,i))
              /\ PhysicalAssignmentOperandsMatch(rows[i],RenderedAt(check,i))
        BY ONLY <1>shape,(i \in DOMAIN rows),ComparedAssignmentOutputChecks(check,before),SMT
            DEF rows,ComparedAssignmentOutputChecks
    <2>distinct. DistinctReadDeclarationIDs(check,1..(i-1))
        BY ONLY <2>shape,<1>declarationIDs,SMT DEF DistinctReadDeclarationIDs
    <2>reads. \A n \in 1..PlanAt(check,i).count : read(i,n) =>
        LET key == PlanAt(check,i).reads[n]
            routes == DirectCopyRoutes(Keys,rows)[i-1]
        IN /\ key \in Keys /\ NativeAt(check,i).reads[n]=routes[key]
           /\ RenderedAt(check,i).reads[n]=routes[key]
        <3>. TAKE n \in 1..PlanAt(check,i).count
        <3>. SUFFICES ASSUME read(i,n) PROVE
            LET key == PlanAt(check,i).reads[n]
                routes == DirectCopyRoutes(Keys,rows)[i-1]
            IN /\ key \in Keys /\ NativeAt(check,i).reads[n]=routes[key]
               /\ RenderedAt(check,i).reads[n]=routes[key]
            OBVIOUS
        <3>. DEFINE key == PlanAt(check,i).reads[n]
                    slot == check.selected[i][n]
                    route == DirectCopyReference(key,slot)
        <3>checks. CheckedDeclaredRead(check,i,n)
            BY ONLY ComparedAssignmentOutputChecks(check,before),(i \in DOMAIN rows),
                (n \in 1..PlanAt(check,i).count),read(i,n),SMT
                DEF rows,read,ComparedAssignmentOutputChecks
        <3>position. /\ key \in Keys /\ slot \in 0..(i-1)
            BY ONLY <3>checks,PTL DEF key,slot,CheckedDeclaredRead
        <3>decoded. /\ DecodedReadUsesOperation(check,i-1,NativeAt(check,i).reads[n],check.nodes[i].value[n].operation)
                    /\ DecodedReadUsesOperation(check,i-1,RenderedAt(check,i).reads[n],check.nodes[i].value[n].operation)
            BY ONLY <3>checks,PTL DEF CheckedDeclaredRead
        <3>returned. check.nodes[i].value[n].operation=DeclaredReadOperation(check,i,n)
            BY ONLY <1>reads,(i \in DOMAIN rows),(n \in 1..PlanAt(check,i).count),read(i,n),SMT
        <3>actual. check.nodes[i].value[n].operation=DeclarationOperation(check,key,slot)
            BY ONLY <3>returned,PTL DEF DeclaredReadOperation,key,slot
        <3>named. /\ DecodedReadUsesOperation(check,i-1,NativeAt(check,i).reads[n],DeclarationOperation(check,key,slot))
                   /\ DecodedReadUsesOperation(check,i-1,RenderedAt(check,i).reads[n],DeclarationOperation(check,key,slot))
            BY ONLY <3>decoded,<3>actual,SMT
        <3>nativeRead. NativeAt(check,i).reads[n]=route
            BY ONLY <2>shape,<2>distinct,<3>position,<3>named,TheMatchedOperationIdentifiesTheDecodedDeclaration,SMT
                DEF route
        <3>renderedRead. RenderedAt(check,i).reads[n]=route
            BY ONLY <2>shape,<2>distinct,<3>position,<3>named,TheMatchedOperationIdentifiesTheDecodedDeclaration,SMT
                DEF route
        <3>writer. LastDirectCopy(rows,i-1,key,slot)
            BY ONLY <1>reads,(i \in DOMAIN rows),(n \in 1..PlanAt(check,i).count),read(i,n),SMT
                DEF writer,key,slot
        <3>recorded. DirectCopyRoutes(Keys,rows)[i-1][key]=route
            BY ONLY <1>shape,<2>shape,<3>position,<3>writer,RecordedWriterSuppliesTheProjectedRead,SMT DEF route
        <3>. QED BY ONLY <3>position,<3>nativeRead,<3>renderedRead,<3>recorded
    <2>. QED BY ONLY <2>shape,<2>reads,SMT DEF PlanAt,rows,read,PhysicalAssignmentReadsMatchRoutes
<1>inventory. RenderedAssignmentInventory(rows,before,check.rendered)
    <2>expanded. \A i \in DOMAIN rows :
        LET plan == check.rendered.plans[i]
        IN /\ PhysicalAssignmentReadsMatchRoutes(rows,i,plan)
           /\ RenderedRhsTerms(plan,before,HistoryPrefix(check.rendered.roots,i-1),
                               check.rendered.starts[i],check.rendered.terms[i])
           /\ RenderedRhsGuards(plan,check.rendered.terms[i],check.rendered.guards[i])
           /\ check.rendered.roots[i]=check.rendered.terms[i][plan.count]
        <3>. TAKE i \in DOMAIN rows
        <3>route. PhysicalAssignmentReadsMatchRoutes(rows,i,RenderedAt(check,i))
            BY ONLY <1>routes,(i \in DOMAIN rows),SMT
        <3>tables. /\ RenderedRhsTerms(RenderedAt(check,i),before,HistoryPrefix(check.rendered.roots,i-1),
                                       check.rendered.starts[i],check.rendered.terms[i])
                    /\ RenderedRhsGuards(RenderedAt(check,i),check.rendered.terms[i],check.rendered.guards[i])
                    /\ check.rendered.roots[i]=check.rendered.terms[i][PlanAt(check,i).count]
            BY ONLY ComparedAssignmentOutputChecks(check,before),(i \in DOMAIN rows),SMT
                DEF rows,ComparedAssignmentOutputChecks
        <3>shape. PhysicalAssignmentOperandsMatch(rows[i],RenderedAt(check,i))
            BY ONLY <3>route,PTL DEF PhysicalAssignmentReadsMatchRoutes
        <3>count. RenderedAt(check,i).count=PlanAt(check,i).count
            BY ONLY <3>shape,SMT DEF rows,PlanAt,PhysicalAssignmentOperandsMatch
        <3>. QED BY ONLY <3>route,<3>tables,<3>count,SMT DEF RenderedAt
    <2>. QED BY ONLY <2>expanded,SMT DEF RenderedAssignmentInventory
<1>history. PICK history :
    /\ AssignmentListHistory(FALSE,before,rows,history)
    /\ AssignmentListHistory(TRUE,before,rows,history)
    /\ \A i \in 0..Len(rows) : AssignmentPrefixMeaning(before,rows,history,i)
    BY ONLY <1>shape,(before \in AssignmentBindings),CertifiedOrderedAssignmentListConstructsCompleteActionOutcome
<1>native. NativeAssignmentCaptureHistory(before,check.native,Len(rows),NativeAssignmentProjectedHistory(history,Len(rows)))
    BY ONLY <1>shape,<1>routes,<1>history,(before \in AssignmentBindings),
        PhysicalNativeCapturePlansUseTheCertifiedAssignmentHistory,SMT DEF NativeAt
<1>rendered. \A i \in 0..Len(rows) : RenderedAssignmentHistoryAt(rows,before,check.rendered,history,i)
    BY ONLY <1>shape,<1>inventory,<1>history,(before \in AssignmentBindings),
        PhysicalGuardedAssignmentTablesDetermineTheCompleteOutcome,SMT
<1>outcome. \E history :
    /\ AssignmentListHistory(FALSE,before,rows,history)
    /\ AssignmentListHistory(TRUE,before,rows,history)
    /\ NativeAssignmentCaptureHistory(before,check.native,Len(rows),NativeAssignmentProjectedHistory(history,Len(rows)))
    /\ \A i \in 0..Len(rows) :
          /\ AssignmentPrefixMeaning(before,rows,history,i)
          /\ RenderedAssignmentHistoryAt(rows,before,check.rendered,history,i)
    <2>. WITNESS history
    <2>. QED BY ONLY <1>history,<1>native,<1>rendered,SMT
<1>source. \A i \in DOMAIN rows : d(i)=ComparedDefinitionAtVisit(comparison,start,i)
    BY ONLY <1>actual,SMT DEF d,pair,ComparedDefinitionAtVisit,VerifierPairedDefinitionAt
<1>. QED BY ONLY <1>reads,<1>source,<1>outcome,SMT DEF rows,read,writer,ComparedBlockHistories

\* The source column is the normalized action input to verifyCompiled.
\* The verifier receives the body returned by this same lowering call.
THEOREM TheActualComparedBlockSuppliesBothCertifiedHistories ==
    ASSUME NEW check, NEW before \in AssignmentBindings,
           ComparedAssignmentOutputChecks(check,before),
           NEW action, NEW sourceDefs, NEW start \in Nat,
           SourceAssignmentEntry(action.body,sourceDefs,Len(check.rows),start),
           NEW targetIDs, NEW walk, NEW walkSteps, NEW returned,
           ActualReturnedCompiledAction(action,targetIDs,walk,walkSteps,returned),
           NEW second, NEW parameters, NEW steps, NEW comparison, NEW observations,
           ActualVerifierNormalReturn(returned.body,second,parameters,steps,comparison,
                                      observations,check.definitions)
    PROVE ComparedBlockHistories(check,before,comparison,start)
PROOF
<1>width. Len(check.rows) \in Nat
    BY ONLY ComparedAssignmentOutputChecks(check,before),SMT DEF ComparedAssignmentOutputChecks,SupportedAssignmentList
<1>raw. PICK raw :
    /\ CompiledAssignmentEntryShape(returned.body,raw,Len(check.rows),start)
    /\ \A i \in 1..(Len(check.rows)+1) :
           /\ start+i-1 \in 0..walkSteps
           /\ walk[start+i-1]= << <<sourceDefs[i],raw[i]>> >>
    BY ONLY <1>width,(start \in Nat),
        SourceAssignmentEntry(action.body,sourceDefs,Len(check.rows),start),
        ActualReturnedCompiledAction(action,targetIDs,walk,walkSteps,returned),
        TheReturnedCompiledActionSuppliesItsDefinitionEntry,IsaM("blast")
<1>entry. VerifierAssignmentEntry(returned.body,raw,Len(check.rows),start)
    BY ONLY <1>raw,SMT DEF CompiledAssignmentEntryShape,CompiledFrameEntryPrefix,
        CompiledFrameDefinitionColumn,CompiledFrameEntryBody,VerifierAssignmentEntry,
        VerifierControlledEntry,VerifierCompiledDefinitionSpine
<1>. QED BY ONLY <1>entry,(before \in AssignmentBindings),(start \in Nat),
    ComparedAssignmentOutputChecks(check,before),
    ActualVerifierNormalReturn(returned.body,second,parameters,steps,comparison,observations,check.definitions),
    EntryComparisonsSupplyBothCertifiedHistories
====
