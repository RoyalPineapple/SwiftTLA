# 0011a · Semantic core

**Implementing · Working draft** · [Parent proposal](0011-language-and-checking-integrity.md)

The working idea is to give each semantic decision one owner. Before adding a validation pass, ask whether the producer could make the invalid combination impossible to construct. Before dropping information, check whether a later pass would have to infer it again. Try the existing representation first.

## A write is different from a commit

Consider an action with an integer parameter named `delta`.

```swift
x = 1
x = 1
y = x
x = y + delta
```

With a delta of 1 the final values are 2 and 1. The read on line three must use the second write even though the first produced the same number. With `Int.max` the last addition overflows. The preceding writes are x, x, y. The failed branch publishes no successor.

Carry the distinction between a local binding and a write on the existing scheduled definition. The write identifies its target and the selected arm for failure reporting. A tuple temporary remains a local. Preserve authored provenance across cloned branches. A generated binder identifies a binding within its scope. It cannot authorize a destination or stand in for the authored occurrence.

Test both scheduling routes. Substitute the stale first binder and require rejection. Change the first target to z and overwrite z later. Equal final values can hide different histories. Rename generated binders alone and require the same canonical identity. Finally, corrupt just the terminal destination while retaining the correct history. The independent commit check should still catch it.

## Four models to keep the design honest

| Model | Question |
|---|---|
| HourClock | Can we represent twelve starts and the wrap without an artificial terminal action? |
| Dining Philosophers | At one seat, does a pending turn commit the offer before advancing on the next turn? |
| Bakery | At e3 with one process and maximum ticket 1, start with an empty unchecked set, choosing true, number 0 and next 1. Maximum seen 0 permits ticket 1. Maximum seen 1 must leave ticket 0 pending. Can the current position carry this distinction on entry? |
| Accessory Reset | Can a replay preserve the selected delivery order and complete snapshots? An intervening power-on changes the experiment. Refusing an atomic send must leave both participants and queues unchanged. |

## What should disappear?

These are review questions for the implementation. Each row needs its own evidence before it can be called complete.

| Area | Candidate for removal |
|---|---|
| R01–R02 · Program construction | Parallel action classifiers and ambiguous intermediate program states. |
| R03–R04 · Expressions | CASE parity decoding and duplicate child inventories. Keep structural inspection distinct from evaluation of reached children. |
| R05–R06 · Scheduling and entry | Displaced-target tables, terminal inference of earlier writes and backend reconstruction of initialization order. |
| R07–R08 · Source and native output | Name-based identity recovery and checks that merely repeat a guaranteed fact. Keep independent checks of emitted operands. |
| R09–R10 · Processes and pairs | Actor inference from label spellings and positional joins between participants and queues. |
| R11–R12 · Formal output and checking | Rediscovery of semantic decisions from rendered strings and success inferred from missing evidence. |
| R13–R14 · Reuse and migration | Weak cache keys, temporary dual readers and obsolete documentation. |

For a replacement, name its last redundant caller and remove it with the migration. Show the original behavior and a deliberate mutation that fails for the expected reason. Separate handwritten, generated and test changes. If a change adds machinery, explain the behavior that requires it.

An open design test is how many places need editing to add a new operation. A generic traversal that still requires parallel descriptions of every shape may cost more than it saves.
