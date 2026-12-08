# SwiftTLA proof roadmap in pictures

**The machine you checked is the machine you run.** A developer writes one `#spec`. The compiler proof must connect its independent source meaning to the typed Swift machine, the exported TLA+ and the selected CFG checks.

This is a reading guide to the [milestone checklist](swift-only-bootstrap-universal-proof-plan.md). Status as of 25 November 2026. M1 and M2 are checked for their stated domain under the reviewed Swift interpretation. M0 and M3–M10 remain open. The latest scoped conditional parent receipt is for `8b0c2c12`. At `be5c981a` a focused Swift test passed and produced new proof inputs. A fresh mathematical result must identify its own checked packet. Parent receipt (`swifttla-proof-evidence/m34-authored-conditional-8b0c2c12.json`) · Generation test (`swifttla-proof-evidence/m34-be5c981a-focused.log`)

## The route to the final theorem

Arrows show which results feed later work. A receiving team can start on a supported slice before every incoming milestone closes. M0 runs throughout. M5 must use an independently checked seed. Its new production pass must keep supplying the certificate contract already consumed by the expression and initialization parents.

```mermaid
flowchart TD
    A["M1 ✓ Actual expansion step"] --> B["M2 ✓ Expression certificates"]
    B --> C["M3 · Authored rules → IR → TLA+"]
    B --> D["M4 · Same rules → executable Swift"]
    C --> P["Shared parent checks both outputs"]
    D --> P
    P --> E["M5 · Use the verified seed to build a real compiler pass"]
    B --> F["M6 · Any literal/read/add initializer list"]
    P -. reuse checked output routes .-> F
    F --> G["M7 · All accepted values, expressions and initializers"]
    P --> H["M8 · Actions, failures and algorithm control"]
    G --> H
    G --> I["M9 · Selected checks and replayable witnesses"]
    H --> I
    Z["M0 · What must be preserved and which source forms are accepted"] --> J["M10 · Every accepted #spec preserves meaning"]
    E --> J
    I --> J
    classDef checked fill:#dbf1e3,stroke:#32734c,color:#102919;
    classDef current fill:#e4efff,stroke:#41658b,color:#15283c;
    classDef finish fill:#f0e8fa,stroke:#74588e,color:#30213b;
    class A,B checked;
    class C,D,P current;
    class J finish;
```

## The next gate

```mermaid
flowchart LR
    R["Actual parsed assignments and their bound reads"] --> T["M3 owner · derive ordered rows and check emitted TLA+"]
    R --> S["M4 owner · recover captures and writes from generated Swift"]
    T --> H["Integrate · ActualConditionalHistoryMatchesTheAuthoredArms"]
    S --> H
    H --> C["Configured parent · NormalConditionalConfigurationUsesTheAuthoredArms"]
```

The concrete conditional already has a scoped parent pass. The next gate is **the same parent for any supported ordered assignment list in either arm**. Derive `SupportedAssignmentList(rows)` from the actual parser and bindings. Match each read to the particular write it observes, even across repeated writes of the same value. Carry those rows into the Swift and TLA+ results for success, overflow and stuttering. Change the number and order of assignments and reuse the proof unchanged. As a negative control, redirect a read to an earlier writer of the same value and require rejection.

## What can run together

| Workstream | Independent work | Where it joins |
|---|---|---|
| M3 and M4 now | One owner handles source bindings and TLA+ output. Another handles generated Swift captures and updates. Agree on ordered rows and writer identities first. | One owner integrates the freshly generated packet and runs the configured parent after both sides pass. |
| M5 and M6 | M5 prepares the actual compiler pass and its typed adapters. M6 uses M2 to build initialization histories for arbitrary declaration counts. They share the certificate contract. | M5 transfers correctness through M3/M4 before switching production. M6 checks `CompleteInitializationMatchesActualOutputs` for its full family. Recheck certificate consumers after switching the producer. |
| M7 and M8 | Split M7 by expression and initialization constructors. Start M8 action and control rules wherever the child expressions are already covered. | Each constructor supplies the next parent's states, labels, hidden control and complete ordered failure history. |
| M9 and M0 throughout | M9 can derive CFG selection and replay rules on already covered machine fragments. M0 tracks accepted grammar, types, placement and observations as each rule lands. | M9 consumes derived initial states, transitions and failures. M10 uses M0 to show every accepted path reaches the proved rules. |

Parallelize disjoint implementation and focused checks where the existing guard supports them. Keep a single owner for each shared parent. Use a complete fresh run after the repaired leaves and containing theorems pass. A local saving counts toward the compiler proof when a parent drops an assumption and consumes the checked result.

## The independent port queue

Port comparisons can proceed throughout the mathematical work. A counterexample can expose a defect; a successful comparison establishes conformance for that configuration. The upstream checklist (product workstream) owns this queue and its current status.

```mermaid
flowchart LR
    A["SimpleAllocator · 400-state reference"] --> B["SchedulingAllocator"]
    C["Byzantine Paxos Consensus · 4-state reference"] --> D["VoteProof"]
    A --> E["Local three-way comparison per configuration"]
    C --> E
    E --> F["Publish validated port · hosted parity follows"]
```
