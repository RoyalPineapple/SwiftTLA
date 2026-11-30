----------------------- MODULE ProductionCertificatePass -----------------------
EXTENDS OrderedIntExpressionRule

CONSTANTS Start(_, _), Tick(_), Halted(_), Output(_),
          AtAllocation(_, _, _, _), AtTraversal(_, _, _, _, _), AtReturn(_, _, _, _)

AfterTicks(s,n) ==
    LET state[k \in Nat] == IF k=0 THEN s ELSE Tick(state[k-1])
    IN state[n]
Drives(s,n) == n \in Nat /\ \A j \in 0..(n-1) : ~Halted(AfterTicks(s,j))
Segment(s,t) == \E n \in Nat \ {0} : Drives(s,n) /\ AfterTicks(s,n) = t

THEOREM ConsecutiveDriverSegmentsCompose ==
    ASSUME NEW s, NEW n \in Nat, NEW m \in Nat,
           Drives(s,n), Drives(AfterTicks(s,n),m)
    PROVE Drives(s,n+m) /\ AfterTicks(s,n+m) = AfterTicks(AfterTicks(s,n),m)
    PROOF
    <1>. DEFINE P(k) == Drives(s,n+k) /\ AfterTicks(s,n+k) = AfterTicks(AfterTicks(s,n),k)
    <1>1. P(0) BY SMT DEF P, Drives, AfterTicks
    <1>2. \A k \in 1..m : (\A j \in 0..(k-1) : P(j)) => P(k)
        BY SMT DEF P, Drives, AfterTicks
    <1>. QED BY <1>1, <1>2, FiniteIndexedPrefixProperty DEF P

\* Related states may contain private driver fields. Each segment counts the
\* actual ticks to its next phase boundary, including internal dispatch.
DriverFollowsReferenceSteps(root,reads,syntax,weight) ==
    /\ AtAllocation(root,reads,Start(root,reads),InitialCompilerAllocation(root,weight))
    /\ \A s,a : AtAllocation(root,reads,s,a) =>
         IF a.position < a.count
         THEN \E t : Segment(s,t) /\ AtAllocation(root,reads,t,ReviewedSwiftAllocationIteration(syntax,weight,a))
         ELSE LET src == SwiftSourceArray(AllocatedSourceView(a),a.count)
              IN \E t : Segment(s,t) /\ AtTraversal(root,reads,t,src,ReviewedSwiftTraversalInitialization(src))
    /\ \A s,src,v : AtTraversal(root,reads,s,src,v) =>
         IF v.pending.count > 0
         THEN \E t : Segment(s,t) /\ AtTraversal(root,reads,t,src,ReviewedSwiftCompilerIteration(src,v))
         ELSE LET r == ReviewedSwiftCertificateReturn(src,v)
              IN r.control = "return" => \E t : Segment(s,t) /\ AtReturn(root,reads,t,r.certificate)
    /\ \A s,r : AtReturn(root,reads,s,r) => Halted(s) /\ Output(s) = r

DriverProduces(root,reads,r) ==
    LET s == Start(root,reads)
    IN \E n \in Nat : Drives(s,n) /\ Halted(AfterTicks(s,n)) /\ Output(AfterTicks(s,n)) = r

THEOREM FirstHaltDeterminesTheReturnedCertificate ==
    ASSUME NEW root, NEW reads, NEW x, NEW y,
           DriverProduces(root,reads,x), DriverProduces(root,reads,y)
    PROVE x=y
    PROOF
    <1>. DEFINE s == Start(root,reads)
    <1>1. PICK i \in Nat : Drives(s,i) /\ Halted(AfterTicks(s,i)) /\ Output(AfterTicks(s,i))=x
        BY DEF s,DriverProduces
    <1>2. PICK j \in Nat : Drives(s,j) /\ Halted(AfterTicks(s,j)) /\ Output(AfterTicks(s,j))=y
        BY DEF s,DriverProduces
    <1>3. i<j => ~Halted(AfterTicks(s,i)) BY <1>2, SMT DEF Drives
    <1>4. j<i => ~Halted(AfterTicks(s,j)) BY <1>1, SMT DEF Drives
    <1>. QED BY <1>1,<1>2,<1>3,<1>4, SMT

RenamedReadPlan(k,renaming) == << <<"read",IF k \in DOMAIN renaming THEN renaming[k] ELSE k>> >>
THEOREM RenamingCanEraseTheSourceReadIdentity ==
    ASSUME NEW a, NEW b, NEW k, a#b
    PROVE LET r == [x \in {a,b} |-> k]
          IN ~(\E recover : recover[RenamedReadPlan(a,r)]=a /\ recover[RenamedReadPlan(b,r)]=b)
    BY SMT DEF RenamedReadPlan

THEOREM SeedDriverReturnsTheInitializerCertificate ==
    ASSUME NEW root, NEW terms, NEW syntax, NEW weight, NEW bound,
           SupportedAllocationInput(root,terms,syntax,weight,bound), weight[root] <= SwiftIntMax,
           NEW reads, bound \subseteq reads, NEW fallback \in Keys,
           DriverFollowsReferenceSteps(root,reads,syntax,weight)
    PROVE /\ \E r : DriverProduces(root,reads,r) /\
                    ReviewedOrderedIntCertificateInvocation(root,reads,syntax,weight,r)
          /\ \A r : DriverProduces(root,reads,r) =>
               LiteralReadAddCertificate(SwiftSourceArrayAsView(r.source),
                   SwiftCertificateArraysAsEmission(r),SwiftArrayAsHistory(r.indices),fallback,bound)
    PROOF
    <1>2. PICK m,a,n,h,v :
        /\ CompilerAllocationCompletion(syntax,weight,InitialCompilerAllocation(root,weight),m,a)
        /\ LET view == AllocatedSourceView(a[m])
           IN /\ CompilerTraversalCompletion(view,InitialCompilerTraversal(view),n,h)
              /\ v = [i \in 0..n |-> SwiftCompilerStorage(view,a[m].count,h[i])]
              /\ ReviewedCompilerTraversalExecution(view,a[m].count,n,v)
        BY ActualSupportedInputReturnsAReviewedCertificate
    <1>. DEFINE s == Start(root,reads)
                src == SwiftSourceArray(AllocatedSourceView(a[m]),a[m].count)
                r == ReviewedSwiftCertificateReturn(src,v[n]).certificate
                A(i) == \E k \in Nat : Drives(s,k) /\ AtAllocation(root,reads,AfterTicks(s,k),a[i])
                V(i) == \E k \in Nat : Drives(s,k) /\ AtTraversal(root,reads,AfterTicks(s,k),src,v[i])
    <1>3. A(0) BY <1>2, SMT DEF A,s,Drives,AfterTicks,CompilerAllocationCompletion,DriverFollowsReferenceSteps
    <1>4. \A i \in 1..m : (\A j \in 0..(i-1) : A(j)) => A(i)
        BY <1>2, ConsecutiveDriverSegmentsCompose, SMT DEF A,Segment,CompilerAllocationCompletion,DriverFollowsReferenceSteps
    <1>5. A(m) BY <1>2,<1>3,<1>4,FiniteIndexedPrefixProperty DEF CompilerAllocationCompletion
    <1>6. V(0) BY <1>2,<1>5,ConsecutiveDriverSegmentsCompose, SMT
        DEF A,V,src,Segment,CompilerAllocationCompletion,ReviewedCompilerTraversalExecution,DriverFollowsReferenceSteps
    <1>7. \A i \in 1..n : (\A j \in 0..(i-1) : V(j)) => V(i)
        BY <1>2,ConsecutiveDriverSegmentsCompose, SMT DEF V,src,Segment,ReviewedCompilerTraversalExecution,DriverFollowsReferenceSteps
    <1>8. V(n) BY <1>2,<1>6,<1>7,FiniteIndexedPrefixProperty DEF ReviewedCompilerTraversalExecution
    <1>9. v[n].pending.count = 0
        BY <1>2 DEF CompilerTraversalCompletion,SwiftCompilerStorage,SwiftPendingArray
    <1>source. ReviewedOrderedIntCertificateInvocation(root,reads,syntax,weight,r)
        BY <1>2, SMT DEF r,src,ReviewedOrderedIntCertificateInvocation,SupportedAllocationInput
    <1>10. DriverProduces(root,reads,r)
        BY <1>2,<1>8,<1>9,ConsecutiveDriverSegmentsCompose, SMT
           DEF V,r,src,s,DriverProduces,DriverFollowsReferenceSteps,Segment,ReviewedCompilerTraversalExecution
    <1>11. \A other : DriverProduces(root,reads,other) => other = r
        BY <1>10,FirstHaltDeterminesTheReturnedCertificate
    <1>. QED BY <1>source,<1>10,<1>11,ActualReviewedCompilerResultSuppliesInitializerCertificate

THEOREM ForwardingTheFirstDriverReturnSuppliesTheExpressionCertificate ==
    ASSUME NEW root, NEW terms, NEW syntax, NEW weight, NEW bound,
           SupportedAllocationInput(root,terms,syntax,weight,bound), weight[root]<=SwiftIntMax,
           NEW reads, bound \subseteq reads, NEW fallback \in Keys,
           DriverFollowsReferenceSteps(root,reads,syntax,weight),
           NEW callerStart, callerStart=Start(root,reads), NEW destination,
           \A n \in Nat : Drives(callerStart,n) /\ Halted(AfterTicks(callerStart,n)) =>
                             destination=Output(AfterTicks(callerStart,n))
    PROVE /\ DriverProduces(root,reads,destination)
          /\ ReviewedOrderedIntCertificateInvocation(root,reads,syntax,weight,destination)
          /\ LiteralReadAddCertificate(SwiftSourceArrayAsView(destination.source),
                  SwiftCertificateArraysAsEmission(destination),SwiftArrayAsHistory(destination.indices),fallback,bound)
    PROOF
    <1>1. PICK r : DriverProduces(root,reads,r) /\ ReviewedOrderedIntCertificateInvocation(root,reads,syntax,weight,r)
        BY SeedDriverReturnsTheInitializerCertificate
    <1>2. PICK n \in Nat : Drives(callerStart,n) /\ Halted(AfterTicks(callerStart,n)) /\
                           r=Output(AfterTicks(callerStart,n))
        BY <1>1, SMT DEF DriverProduces
    <1>3. r=destination BY <1>2
    <1>. QED BY <1>1,<1>3,SeedDriverReturnsTheInitializerCertificate
=============================================================================
