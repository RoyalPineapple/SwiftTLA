# The SwiftTLA Philosophy

**Write your state machine in Swift. Check it. Ship it.**

We want developers to encounter SwiftTLA and have the same reaction that good SwiftUI code inspires.

*I cannot believe this is ordinary Swift.*

Then discover that it really is.

## Our principles

### 1. The machine you check is the machine you run

One authored model. One resolved program. Specialized Swift execution and independently checkable formal output.

### 2. Fully support less of Swift

A small, precisely understood vocabulary is more valuable than an approximate interpretation of arbitrary Swift. Reject what we cannot faithfully represent.

### 3. Make invalid states impossible to represent

Use Swift’s type system, ownership and compiler diagnostics wherever they eliminate mistakes. Before adding a validation check, ask whether a better representation would make it unnecessary.

### 4. Resolve meaning once

Every semantic decision has one owner. Never discard information that a later compiler pass will need to rediscover.

### 5. Generate the model. Ship the machinery in the library.

Generate specialized transitions, predicates and field access. Share common execution, checking and reporting infrastructure.

### 6. Delete before abstracting

The best implementation is often the one we no longer need. Every replacement should retire the machinery it supersedes.

### 7. Trust through independent evidence

Challenge the compiler with independent formal execution, hand-derived expectations, adversarial examples and deliberate mutations. Two implementations can agree and still be wrong.

### 8. Be precise about what we know

Distinguish exhaustive, bounded, projected and probabilistic results. Preserve the difference between what happened and what the developer expected.

### 9. Make correctness part of ordinary development

Find defects during development, explain them at the authored Swift location, provide executable counterexamples and make verification fast enough to use routinely.

### 10. Measure cleverness against simplicity

A sophisticated technique earns its place by improving correctness, performance or maintainability. Be willing to discard beautiful ideas that fail that test.

---

**Our ambition is to make formal methods feel like a natural property of writing good Swift.**

The mathematics should be rigorous. The compiler should be deliberate. The generated machine should be fast.

The developer should just write Swift.
