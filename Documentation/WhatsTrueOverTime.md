# The Infinite Deli

There’s a line out the door. Does everyone who pays get a sandwich?

No test can answer that: a test stops, and the question is about forever. This chapter builds a deli one step at a time and asks the checker at each step. Every model is in [Deli.swift](../Tests/GateRecordFixtures/Deli.swift) and [EndlessDeli.swift](../Tests/GateRecordFixtures/EndlessDeli.swift), and every report below is checked against what [DeliTests.swift](../Tests/TestingTests/DeliTests.swift) prints.

## 1. Just Five Tickets

You pay and get a number. You wait. When your number comes up, you get your sandwich and leave.

```swift
@TLAModel
struct Deli {
    @Outputs
    enum Counter: Hashable, Sendable {
        case sandwich(ticket: Int)
    }

    private(set) var nextTicket = 0
    private(set) var nowServing = 0

    var waiting: Int { nextTicket - nowServing }

    @Action mutating func pay() throws {
        try #when(nextTicket < 5, "Sold out for today")
        nextTicket += 1
    }

    @Action mutating func serve() throws {
        try #when(waiting > 0, "Nobody is waiting")
        outputs.sandwich(ticket: nowServing)
        nowServing += 1
    }
}
```

We don’t take names. You wait for your number, and the line is everyone between the two numbers. Money goes in through `pay()`, and a sandwich comes out.

### Play with it

This is a real state machine, and you can run it right now:

```swift
var deli = try Deli(configuredWith: .init())

try deli.send(.serve)   // refused: nobody is waiting
try deli.send(.pay)     // []
try deli.send(.serve)   // [.sandwich(ticket: 0)]
```

The counter won’t serve an empty line, and every sandwich comes out with the ticket it was for. Those are properties of the machine itself: the same machine your app would run.

Now let’s ask the checker some questions about our deli, one at a time.

### What must always hold

An invariant is something that must hold in every state the deli can reach. The checker visits every state and tests each one.

**Customers are served in order.** The “now serving” sign only goes up. `previous` is the deli as it was before the last move:

```swift
@Invariant var servesInOrder: Bool { nowServing >= previous.nowServing }
```

```text
Deli held: every checked claim holds.
...
  Claims: servesInOrder held
...
  Distinct states: 31
```

### What can happen

An invariant can hold in a deli that never serves anyone. A reachable check asks for one run where something good comes true.

**Everyone can get a sandwich:**

```swift
@Reachable var everyoneCanGetASandwich: Bool { nowServing == 5 }
```

```text
Claims: everyoneCanGetASandwich reached, servesInOrder held
...
Witness: everyoneCanGetASandwich is reached
  0. start: nextTicket: 0, nowServing: 0
  1. pay: nextTicket: 0 → 1
  2. pay: nextTicket: 1 → 2
  3. pay: nextTicket: 2 → 3
  4. pay: nextTicket: 3 → 4
  5. pay: nextTicket: 4 → 5
  6. serve: nowServing: 0 → 1
  7. serve: nowServing: 1 → 2
  8. serve: nowServing: 2 → 3
  9. serve: nowServing: 3 → 4
  10. serve: nowServing: 4 → 5
```

### What must happen

“Can” isn’t much of a promise to someone who has paid. Temporal checks are about the whole run: they must come true along the way, whichever way the run goes.

**The line empties.** However busy it gets, sooner or later nobody is waiting:

```swift
@AlwaysEventually var lineEmpties: Bool { waiting == 0 }
```

**The staff go home.** From some point on, nobody is ever waiting again:

```swift
@EventuallyAlways var staffGoHome: Bool { waiting == 0 }
```

The first can be false as often as it likes, as long as it keeps coming back. The second has to come true and stay true.

```text
Deli violated lineEmpties.
...
Trace
  0. start: nextTicket: 0, nowServing: 0
  1. pay: nextTicket: 0 → 1  ← the cycle starts here
  2. the state stays: no field changed
  From state 1 on, nothing happens: the state stays as it is forever.
  `serve` stays possible here and is never taken. If it is sure to happen, mark it `@Fair`.
```

One customer pays, and the deli just sits there. A customer is waiting and there’s a sandwich to give, but nothing makes anyone call `serve()`. An action is an input: it runs when the outside world sends it, and nobody has promised to.

### The deli runs its own counter

So the deli stops waiting to be told. The counter becomes the deli’s own process:

```diff
-@Action mutating func serve() throws {
+@Process private static func counter() async throws {
+    while try await serve() {}
+}
+
+@Step private mutating func serve() throws -> Bool {
     try #when(waiting > 0, "Nobody is waiting")
     outputs.sandwich(ticket: nowServing)
     nowServing += 1
+    return nowServing < 5
 }
```

A process is fair: while someone is waiting, the counter will get to them. The model doesn’t prove that. It’s a promise about how the deli is run, and the runtime that runs the process keeps it. `serve` says whether anyone is left to serve, and the counter closes after the fifth sandwich.

Now `pay()` is the only way in, and a sandwich is the only way out:

```swift
var deli = try Deli(configuredWith: .init())

try deli.send(.pay)     // [.sandwich(ticket: 0)]
```

```text
CounterDeli held: every checked claim holds.
...
  Claims: everyoneCanGetASandwich reached, lineEmpties held, servesInOrder held, staffGoHome held
...
  Fairness: weak serve
```

## 2. The sandwiches are too good

Oh no, the customers love our sandwiches. They tell their friends, and people never stop coming.

```diff
-@Action mutating func pay() throws {
-    try #when(nextTicket < 5, "Sold out for today")
+@Fair @Action mutating func pay() throws {
     nextTicket += 1
 }
```

```diff
-    return nowServing < 5
+    return true
```

`@Fair` is the same kind of promise, made about the world outside: whenever someone can pay, someone eventually does. The model can’t make customers come. It takes your word for it. The counter never closes, and “everyone” no longer has a number, so the check that counts to five goes.

This goes on forever. The line may never empty, and the staff never go home. It goes on forever for the checker too: every new ticket is a state it has never seen.

```text
EndlessDeli did not finish: the search reached its limit of 1000000 states.
...
  Claims: lineEmpties undetermined, servesInOrder undetermined, staffGoHome undetermined
...
  Distinct states: 1000000
...
  Depth: 1415
```

A million states, and runs up to 1,415 moves long: far more customers than 150 sandwiches would ever feed. The checker still says it doesn’t know. It never says “held” about a search it didn’t finish.

## 3. We run out

We can only make 150 sandwiches a day.

```diff
+private(set) var sandwiches = 150

 @Step private mutating func serve() throws -> Bool {
-    try #when(waiting > 0, "Nobody is waiting")
+    try #when(waiting > 0 && sandwiches > 0, "Nobody is waiting, or no sandwich is made")
     outputs.sandwich(ticket: nowServing)
     nowServing += 1
+    sandwiches -= 1
     return true
 }
```

The tickets climb and the sandwiches run down. Everyone who pays should get a sandwich, so there must be one for everyone waiting:

```swift
@Invariant var everyoneWhoPaysGetsASandwich: Bool { waiting <= sandwiches }
```

```text
SoldOutDeli violated everyoneWhoPaysGetsASandwich.
...
Trace
  0. start: nextTicket: 0, nowServing: 0, sandwiches: 150
  1. pay: nextTicket: 0 → 1
  2. pay: nextTicket: 1 → 2
...
  150. pay: nextTicket: 149 → 150
  151. pay: nextTicket: 150 → 151
```

Every sandwich is spoken for, and the deli takes the 151st customer’s money anyway.

## 4. Closing time

When every sandwich left is spoken for, we stop taking payments, and the counter closes after the last sandwich:

```diff
 @Fair @Action mutating func pay() throws {
+    try #when(waiting < sandwiches, "Enough sandwiches are made")
     nextTicket += 1
 }
```

```diff
-    return true
+    return sandwiches > 0
```

Now the line drains, and the day has an end:

```diff
+@Reachable var everySandwichCanBeSold: Bool { sandwiches == 0 }

-@EventuallyAlways var staffGoHome: Bool { waiting == 0 }
+@EventuallyAlways var staffGoHome: Bool { waiting == 0 && sandwiches == 0 }
```

```text
ClosingDeli held: every checked claim holds.
...
  Claims: everySandwichCanBeSold reached, everyoneWhoPaysGetsASandwich held, lineEmpties held, servesInOrder held, staffGoHome held
```

Every sandwich gets sold, everyone who paid gets one, and the staff go home.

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

A temporal mark on `TotalMap<Id, Bool>` makes one promise for each id: each customer eats at some point, not all at once. The ids come from a type’s cases, a setting or a constant, so every state has the same ones. `@Eventually` may instead read them from state, such as the customers inside, and return `[Id: Bool]`: an id that shows up is later there with its Bool true, and one that never shows up owes nothing. The key of ids read from state is `Bool` or a `CaseIterable` enum. When a promise fails, the report names the id: `everyoneEats[ann]`.

## One more question

**How would this work without the ticket machine?** Leslie Lamport worked it out in 1974. [Visit the bakery →](https://github.com/RoyalPineapple/SwiftTLA/blob/main/Examples/Sources/UpstreamPorts/Bakery/Bakery.swift)
