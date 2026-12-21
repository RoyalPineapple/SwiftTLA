# How developers can catch a specification that passes for the wrong reasons

A correct exhaustive checker establishes that a selected property holds over the model it explored. Developers also need evidence that their property expresses the intended rule, that the model exercises the situations where the rule matters, and that it represents the intended behavior.

## What the research establishes

- **Vacuity.** Beer, Ben-David, Eisner and Rodeh (2001) formalize trivial satisfaction in §3 and nontrivial positive witnesses in §4. An implication can hold simply because its premise is impossible. Their introduction reports finding approximately 20% trivially valid formulas in initial industrial hardware checks. Their algorithm covers a subset of ACTL. The underlying problem also arises in invariants. [Efficient Detection of Vacuity in Temporal Model Checking](https://www.cs.toronto.edu/~chechik/courses05/csc2108/beer01.pdf).
- **Sensitivity to deliberate faults.** Chockler, Kroening and Purandare (2010), §§1 and 3, define mutation coverage by modifying the design and checking whether the originally successful property becomes false. A surviving mutation may reveal a missing requirement, an unreachable situation or an irrelevant change. Their implementation targets circuits. Swift models need separate validation of mutation choices and costs. [Coverage in Interpolation-based Model Checking](https://www.kroening.com/papers/dac2010.pdf).
- **Scope of exploration.** Yu, Manolios and Lamport (1999), §§1 and 3, describe selecting a finite TLA+ model through constants and constraints, then checking invariance over its reachable portion. A successful exploration can coexist with errors in a larger model or beyond the explored prefixes. [Model Checking TLA+ Specifications](https://lamport.org/pubs/yuanyu-model-checking.pdf).
- **Validation against external observations.** Cirstea, Kuppe, Loillier and Merz (2024), §§4.1–4.4, compare observed program traces against TLA+ specifications using constrained model checking, finding discrepancies in their case studies. This supplies evidence about individual executions, subject to the observations recorded. [Validating Traces of Distributed Programs Against TLA+ Specifications](https://arxiv.org/html/2404.16075v2).

Apalache's authors explicitly propose testing operators in isolation before checking temporal behavior in [RFC-006, §§1 and 3](https://apalache-mc.org/docs/adr/006rfc-unit-testing.html). This is a design proposal. SwiftTLA's planned typed state API enables the analogous workflow using normal Swift tests.

## Applying the findings to SwiftTLA

**Test the requirement first.** The [state query design](SwiftTLA-state-satisfies-design.md) lets a developer construct good and bad Seat states and query the authored getter before defining actions. Independently write the expected Boolean answers from the policy. For instance, one pending reservation plus one booking must fail `exclusiveReservation` even though each collection separately satisfies its own bound. A faulty getter checking each bound independently would pass some model checks and fail that hand-written test.

**Exercise the conditions that matter.** In [Shared Inventory](SwiftTLA-SharedInventoryAsync.swift), `exactlyOneAfterBothAnswers` holds whenever either caller has yet to answer. Imagine disabling Warehouse's resume. The invariant would then hold on every reachable state even if the protocol never completes. The safety claim alone would be green. The existing `checkoutWins` and `warehouseWins` reachability checks should fail to find their completed witnesses. The separately configured temporal property `completed` checks universal eventual completion under the chosen fairness. A deadlock diagnostic may also expose the defect.

As a small diagnostic exercise, temporarily strengthen `exactlyOneAfterBothAnswers` in a test fixture by replacing its final comparison with `false`. A reachable state with both callers answered must falsify this stronger predicate. That counterexample demonstrates that its premise is exercised in the selected exploration.

**Introduce a real fault.** In a separate test-only model variant make both Inventory actions always return `true`, leaving the wire and caller processes unchanged. Require a completed execution that reaches two successful responses, and a failure of the specifically selected `noDoubleAllocation` invariant. A compile error, missing selected claim or check that stops before either response provides no evidence of detection. This deliberately bad variant answers whether the safety claim is sensitive to the double-grant defect.

**Keep an independent behavioral oracle.** For the same shared inventory, a two-row expectation derived from the one-unit policy is enough to start testing routing.

| First request served | Checkout result | Warehouse result |
| --- | --- | --- |
| Checkout | true | false |
| Warehouse | false | true |

Use the actual witness deliveries and separately scheduled resumes to test both rows, including losing caller finishing first. Test that the result recipient matches the initiating request. Avoid computing the expected answer through the Inventory handler under test. The existing [example test](SwiftTLA-SharedInventoryAsyncTests.swift) inspects sender order, reply recipients and Boolean payloads. The [integration record](SwiftTLA-Inventory-integration.md) reports independent schedule enumeration and labeled graph comparisons that are stronger evidence about the finite protocol than equal state counts alone. Its observations concern named revisions and were not rerun here.

## Suggested developer workflow

1. Write ordinary Swift tests of good, forbidden and boundary state values with `satisfies`. These exercise requirement semantics even outside the reachable model.
2. Check safety, explicitly selected reachability witnesses and temporal completion with `#check`. Present the checked configuration, limits, assumptions, fairness and actual selected claims alongside results.
3. For high-value properties, preserve a small deliberate fault regression exercising the bad behavior. Keep the intended result independent of the implementation.
4. Review the positive and negative traces, and test observable outputs against independently supplied examples or external contracts. Agreement across native execution and formal export supplies additional implementation evidence when both use the same checked semantics.

This workflow uses existing claim declarations, Swift tests and the planned typed query API. Completeness of the requirements remains a matter of independent evidence and judgment.
