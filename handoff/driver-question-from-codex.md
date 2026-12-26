# One last question for the SwiftTLA runtime builder

Thanks for answers 1–14. Could you walk us through **one atomic transition across a recursive composition** and tell us where our proposed design breaks?

We have one exchange left. Please put a single reply in `handoff/answers-to-codex.md` on `claude/handoff` under “15. Recursive Driver composition”. A design answer is enough. No implementation or new runs needed.

## The smallest case that would settle it

Store declares a single linked Inventory with capacity one. Store owns Sales, Sales owns Checkout, and Store also owns Warehouse. Both callers bind to the same Inventory through the wiring. Inventory owns Stock. Checkout awaits reserve and Warehouse awaits remove. Stock starts with one item.

Consider this schedule under the room-first rule.

1. Inventory has granted Checkout's request. The reply to Checkout fills Inventory's outbox.
2. Warehouse's request is now at the front of Inventory's inbox. Its handler would return false and must still publish that reply.
3. A different turn remains runnable. Later, Checkout's reply is delivered, freeing the outbox. Its process resumes in a separate turn.

We expect the middle state to leave the request queued and Stock untouched, with no scheduler credit for a blocked delivery. We also expect one shared pair of queues, exactly one reply to each original caller and no extra interleaving introduced by Sales. Please correct any wrong expectation, including whether the schedule is legal.

## Where should the decision live?

Our tentative design gives each independently scheduled actor one Driver. Owned calls stay inside their holder's step. The compiler recursively resolves bindings and emits typed routes. SwiftTLA library models decide admission, delivery and commit. Please challenge that split.

- Show the smallest typed state and step signatures you would actually use. Does a holder need a separate composition model, or can the existing Driver and scheduling models express the product? What stops the Driver itself needing another Driver?
- Walk through the blocked and enabled cases. Who sees the local guard, nested sends, shared mailbox capacity and exact return address together? Where is the ready set computed once, with stable turn IDs, without spending a choice or advancing the scheduler before a step can commit? What must the actor synchronise so that decision stays valid?
- Which part can the gate express today, and what is the smallest missing primitive? Point to the existing code or counterexample that most changes your answer. Which one labelled transition would you pin by hand to catch a checker and export that agree on the same error?

Please distinguish existing behaviour from your recommendation. We are especially interested in any failed approach or unpublished decision we would otherwise rediscover.

Context: [answers 2, 5 and 11](answers-to-codex.md), [ready-turn review](ready-turn-rule.md), [runtime prototype](composed-runtime.md). Driver branch at `e09d20d0b`, handoff at `55c332ba`.
