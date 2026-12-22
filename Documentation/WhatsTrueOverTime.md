# What’s true over time

A deli that never closes. There’s a line out the door. Does everyone eat?

No test can answer that: a test stops, and the question is about forever. A model checker can. This chapter builds the deli in three steps: the deli at closing time, the same deli with one bug, and the deli that never closes.

Every model here is in [InfiniteDeli.swift](../Tests/GateRecordFixtures/InfiniteDeli.swift) and every report comes from [InfiniteDeliTests.swift](../Tests/TestingTests/InfiniteDeliTests.swift).

## Closing time

Three customers take a number. The counter calls the numbers in order.

```swift
@TLAModel
struct Deli {
    enum Customer: CaseIterable, Hashable, Sendable { case ann, bo, cy }

    private(set) var tickets: [Customer: Int] = [:]
    private(set) var fed: Set<Customer> = []
    private(set) var nextTicket = 7
    private(set) var nowServing = 7

    @Fair(.each) @Action mutating func takeANumber(_ customer: Customer) throws {
        try #when(!tickets.keys.contains(customer) && !fed.contains(customer))
        tickets[customer] = nextTicket
        nextTicket += 1
    }

    @Fair(.each) @Action mutating func serve(_ customer: Customer) throws {
        try #when(tickets[customer] == nowServing)
        tickets.removeValue(forKey: customer)
        fed.insert(customer)
        nowServing += 1
    }
}
```

Now say what should be true.

The counter never goes back. `previous` is the deli one move ago:

```swift
@Invariant var servesCustomersInOrder: Bool { nowServing >= previous.nowServing }
```

Everyone eats. One promise for each customer:

```swift
@Eventually var everyoneEats: [Customer: Bool] {
    Dictionary(uniqueKeysWithValues: Customer.allCases.map { customer in (customer, fed.contains(customer)) })
}
```

The staff get a break:

```swift
@AlwaysEventually var staffGetABreak: Bool { nowServing == nextTicket }
```

```swift
let report = try await #check(Deli.self)
```

```text
Deli held: every checked claim holds.

Checked
  Claims: everyoneEats held, servesCustomersInOrder held, staffGetABreak held
  Fairness: weak serve(ann), weak serve(bo), weak serve(cy), weak takeANumber(ann), weak takeANumber(bo), weak takeANumber(cy)

Reached
  Distinct states: 38
```

## The skipped number

After 7, the counter calls 9.

```diff
 fed.insert(customer)
-nowServing += 1
+if nowServing == 7 {
+    nowServing = 9
+} else {
+    nowServing += 1
+}
```

The order check still holds: 9 comes after 7.

```text
Claims: servesCustomersInOrder held
```

Ann holds 8.

```text
SkippingDeli violated everyoneEats[ann].

Trace
  0. start: fed: [], nextTicket: 7, nowServing: 7, tickets: [:]
  1. takeANumber(customer: bo): nextTicket: 7 → 8, tickets: [:] → [bo: 7]
  2. takeANumber(customer: ann): nextTicket: 8 → 9, tickets: [bo: 7] → [ann: 8, bo: 7]
  3. takeANumber(customer: cy): nextTicket: 9 → 10, tickets: [ann: 8, bo: 7] → [ann: 8, bo: 7, cy: 9]
  4. serve(customer: bo): fed: [] → [bo], nowServing: 7 → 9, tickets: [ann: 8, bo: 7, cy: 9] → [ann: 8, cy: 9]
  5. serve(customer: cy): fed: [bo] → [bo, cy], nowServing: 9 → 10, tickets: [ann: 8, cy: 9] → [ann: 8]  ← the cycle starts here
  6. the state stays: no field changed
  From state 5 on, nothing happens: the state stays as it is forever.
```

## The deli that never closes

Whoever eats gets hungry again and gets back in line. The numbers would go on forever, so the model keeps what they stand for: a place in line.

The counter shouts “who’s next?” and serves whoever answers:

```swift
@TLAModel
struct ShoutingInfiniteDeli {
    enum Customer: CaseIterable, Hashable, Sendable { case ann, bo, cy }

    private(set) var line: [Customer] = []

    @Fair(.each) @Action mutating func getInLine(_ customer: Customer) throws {
        try #when(!line.contains(customer))
        line.append(customer)
    }

    @Fair @Action mutating func serve(_ customer: Customer) throws {
        try #when(line.contains(customer))
        line = line.filter { $0 != customer }
    }

    @AlwaysEventually var everyoneEats: [Customer: Bool] {
        Dictionary(uniqueKeysWithValues: Customer.allCases.map { customer in (customer, !line.contains(customer)) })
    }
}
```

```text
ShoutingInfiniteDeli violated everyoneEats[ann].

Trace
  0. start: line: []
  1. getInLine(customer: ann): line: [] → [ann]  ← the cycle starts here
  2. getInLine(customer: bo): line: [ann] → [ann, bo]
  3. serve(customer: bo): line: [ann, bo] → [ann]
  4. getInLine(customer: cy): line: [ann] → [ann, cy]
  5. serve(customer: cy): line: [ann, cy] → [ann]
  The last step returns to state 1; steps 2 to 5 repeat forever.
```

Ann waits forever. Bo and Cy take turns.

Serve the front of the line instead:

```diff
-@Fair @Action mutating func serve(_ customer: Customer) throws {
-    try #when(line.contains(customer))
-    line = line.filter { $0 != customer }
-}
+@Fair @Action mutating func serveNext() throws {
+    try #when(!line.isEmpty)
+    line = Array(line.dropFirst())
+}
```

```text
Claims: everyoneEats held
```

Everyone eats, forever. The staff never get a break:

```swift
@AlwaysEventually var staffGetABreak: Bool { line.isEmpty }
```

```text
InfiniteDeli violated staffGetABreak.

Trace
  0. start: line: []
  1. getInLine(customer: ann): line: [] → [ann]  ← the cycle starts here
  2. getInLine(customer: bo): line: [ann] → [ann, bo]
  3. serveNext: line: [ann, bo] → [bo]
  4. getInLine(customer: cy): line: [bo] → [bo, cy]
  5. serveNext: line: [bo, cy] → [cy]
  6. getInLine(customer: ann): line: [cy] → [cy, ann]
  7. serveNext: line: [cy, ann] → [ann]
  The last step returns to state 1; steps 2 to 7 repeat forever.
```

## The regulars who walk in

Not every regular comes in today. The promise reads its ids from who is inside:

```swift
@TLAModel
struct WalkInDeli {
    enum Customer: CaseIterable, Hashable, Sendable { case ann, bo, cy }

    private(set) var inside: Set<Customer> = []
    private(set) var fed: Set<Customer> = []

    @Action mutating func walkIn(_ customer: Customer) throws {
        try #when(!inside.contains(customer) && !fed.contains(customer))
        inside.insert(customer)
    }

    @Fair(.each) @Action mutating func serve(_ customer: Customer) throws {
        try #when(inside.contains(customer) && !fed.contains(customer))
        fed.insert(customer)
    }

    @Eventually var everyoneWhoWalksInEats: [Customer: Bool] {
        Dictionary(uniqueKeysWithValues: inside.map { customer in (customer, fed.contains(customer)) })
    }
}
```

```text
Claims: everyoneWhoWalksInEats held
```

Bo may stay home all day. He owes nothing.

Let a hungry customer give up:

```diff
+@Action mutating func walkOut(_ customer: Customer) throws {
+    try #when(inside.contains(customer) && !fed.contains(customer))
+    inside.remove(customer)
+}
```

```text
WalkOutDeli violated everyoneWhoWalksInEats[ann].

Trace
  0. start: fed: [], inside: []
  1. walkIn(customer: ann): inside: [] → [ann]  ← the cycle starts here
  2. walkOut(customer: ann): inside: [ann] → []
  3. walkIn(customer: ann): inside: [] → [ann]
  The last step returns to state 1; steps 2 to 3 repeat forever.
```

Ann walked in and was never fed inside.

## The words

| Mark | True when |
| --- | --- |
| `@Invariant` | in every state |
| `@Invariant` that reads `previous` | on every move that changes the state |
| `@Reachable` | in some state of some run |
| `@Eventually` | at some point of every run |
| `@AlwaysEventually` | again and again, in every run |
| `@EventuallyAlways` | from some point on, for good, in every run |
| `@LeadsTo(from: \Self.waiting)` | after each state where `waiting` is true, then or later |

Each mark sits on a computed `Bool`. A move check is not asked about the start, which has no move before it.

A temporal mark on `[Id: Bool]` makes one promise for each id: each customer eats at some point, not all at once. The ids come from a type’s cases, a setting or a constant, so every state has the same ones. `@Eventually` may also read them from state, as the walk-in deli does: an id that shows up is later there with its Bool true, and one that never shows up owes nothing. The key is `Bool` or a `CaseIterable` enum. When a promise fails, the report names the id: `everyoneEats[ann]`.
