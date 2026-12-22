# Chapter 1 · The Infinite Deli

There’s a line out the door. Can we serve everyone?

## Five tickets

The ticket machine has five tickets, numbered 1 through 5. You order, pay and take a ticket. When the sign behind the counter changes to your number, you get your sandwich and leave. This is a takeaway deli.[^bakery]

Two numbers tell us who’s in line: the last ticket sold and the number on the sign. If the machine has sold ticket 4 and the sign says 1, tickets 2, 3 and 4 are waiting. The difference tells us how many.

```swift
@Outputs
enum Counter: Hashable, Sendable {
    case ticket(number: Int)
    case sandwich(ticket: Int)
}

@TLAModel(outputs: Counter.self)
struct Deli {
    private(set) var lastTicket = 0
    private(set) var nowServing = 0

    var waiting: Int { lastTicket - nowServing }

    @Action mutating func order() throws {
        try #when(lastTicket < 5)
        lastTicket += 1
        outputs.ticket(number: lastTicket)
    }

    @Action mutating func serve() throws {
        try #when(waiting > 0)
        nowServing += 1
        outputs.sandwich(ticket: nowServing)
    }
}
```

This is an ordinary Swift struct. `@TLAModel` makes it a state machine. The stored properties are its state. Each `@Action` is something the world outside can ask the deli to do, and `#when` says when it may. `outputs` is what the deli hands back: a ticket when you order, and a sandwich for the number on the sign. The macro also writes `Deli.Machine`, which runs the deli in an app or a test.

Open the doors and try to serve someone before anybody has ordered.

```swift
var deli = try Deli.Machine.makeMachine()

do {
    try deli.send(.serve)
} catch {
    print(error)
}
```

```text
noMatchingSuccessor: the machine cannot take this action now. A #when does not hold, an argument is outside its values, or a queue that the action writes to is full.
```

The machine refuses. You order first, and I’m right behind you.

```swift
try deli.send(.order)   // [.ticket(number: 1)]
try deli.send(.order)   // [.ticket(number: 2)]
try deli.send(.serve)   // [.sandwich(ticket: 1)]
```

The sign changed to 1 and you got your sandwich. I’m holding ticket 2.

The counter could also have served you before I ordered. This drawing shows both ways, up to the point where I get my sandwich. Each box shows `(lastTicket, nowServing)` and the last thing the deli handed over.

```mermaid
flowchart TD
    A["(0, 0) · nothing yet"] -->|order| B["(1, 0) · ticket 1"]
    B -->|order| C["(2, 0) · ticket 2"]
    B -->|serve| D["(1, 1) · sandwich 1"]
    C -->|serve| E["(2, 1) · sandwich 1"]
    D -->|order| F["(2, 1) · ticket 2"]
    E -->|serve| G["(2, 2) · sandwich 2"]
    F -->|serve| G
```

## No cutting in line

How do you know the counter won’t skip you? Start with a simple rule. The “Now Serving” sign must never go backwards.

```swift
@Invariant var signNeverGoesBack: Bool {
    nowServing >= previous.nowServing
}
```

An *invariant* is a rule that must always hold. This one reads `previous`, so it compares the two ends of every step. Now we ask SwiftTLA to check it.

```swift
let report = try await #check(Deli.self)
print(report)
```

When we called `send`, we chose what happened next. `#check` chooses everything. It starts from the opening state and tries every action the deli will accept, then does the same from each state it reaches, until there is nothing new. Every claim is tested on every step of every run. It is the same deli we just ran.

Now break the counter on purpose and see whether the check notices.

```diff
-    nowServing += 1
+    nowServing += 2
     outputs.sandwich(ticket: nowServing)
```

You order. I order. The sign jumps from 0 to 2, and I get my sandwich. You are still standing there with ticket 1, and according to the deli the line is empty.

```text
SkippingDeli held: every checked claim holds.

Checked
  Claims: signNeverGoesBack held
...
```

**The check passes.** On the step that skipped you, it asked whether `2 >= 0`. It is.

So we leave the bug in and fix the check. Ordering sells one ticket and doesn’t touch the sign. Serving moves the sign by one and doesn’t sell a ticket. No step does both, and nothing goes backwards.

```swift
@Invariant var oneTicketAtATime: Bool {
    let sold = lastTicket - previous.lastTicket
    let called = nowServing - previous.nowServing
    return sold >= 0 && called >= 0 && sold + called <= 1
}
```

```text
SkippingDeli violated oneTicketAtATime.
...
Trace
  0. start: lastTicket: 0, nowServing: 0
  1. order: lastTicket: 0 → 1
  2. serve: nowServing: 0 → 2
```

The checker found a shorter way to skip someone than the one we had in mind. You order, and the sign jumps straight to 2, a ticket nobody has bought. The rule also catches an `order()` that moves the sign along with the ticket machine. We [tried that](Reports/01/order-moves-sign.txt). A check that only allowed the sign to move by zero or one let it through. This one stopped it on the first order.

Put `+= 1` back.

```text
Deli held: every checked claim holds.

Checked
  Claims: oneTicketAtATime held
...
Reached
  Distinct states: 31
  Transitions: 46
  Depth: 11
```

Why 31 states? There are 21 pairs of numbers with `0 ≤ nowServing ≤ lastTicket ≤ 5`. The other ten are in the drawing. At `(2, 1)` the two mornings agree on the numbers, but one has just handed over sandwich 1 and the other has just handed out ticket 2. SwiftTLA keeps the last output as part of the state, so that’s two states, and ten pairs can be reached both ways. At `(2, 2)` the outputs agree too, and the checker explores the rest of the morning once.

## Can or will?

You have your sandwich and the sign says 1. My ticket says 2. We’ve ruled out skipping anyone. We haven’t ruled out the sign staying on 1 forever, and then it never calls me.

First question. *Can* we serve everyone?

```swift
@Reachable var everyoneCanGetASandwich: Bool { nowServing == 5 }
```

For `@Reachable`, one way to get there will do, and the checker [found one](Reports/01/fixed.txt).

```text
(0, 0) ── 5 × order ──→ (5, 0) ── 5 × serve ──→ (5, 5)
```

The deli can serve all five. That doesn’t help me much. I don’t need to know that my sandwich is possible. I need to know that it’s coming.

Second question. *Will* we serve everyone who pays? Here the only way out of the line is with a sandwich, so if the line always empties again, nobody is left behind.

```swift
@AlwaysEventually var lineEmpties: Bool { waiting == 0 }
```

From any moment you pick, the line must be empty then or later. It was empty when we opened. That doesn’t help me now.

```text
Deli violated lineEmpties.
...
Trace
  0. start: lastTicket: 0, nowServing: 0
  1. order: lastTicket: 0 → 1  ← the cycle starts here
  2. the state stays: no field changed
  From state 1 on, nothing happens: the state stays as it is forever.
```

One customer orders, and nobody ever serves them. A test with a timer can’t show this. After an hour of waiting you still wouldn’t know whether they’ll eat. The checker shows a loop: from state 1 on, nothing happens, forever.

## Who’s making the sandwiches?

In our first morning, who called `serve()`? We did. An `@Action` runs only when someone outside the deli sends it. Our test did the employee’s job, and we left the employee out of the model.

So we hire an employee. They become part of the deli, as a `@Process`.

```diff
-@Action mutating func serve() throws {
+@Process private static func employee() async throws {
+    while try await serve() {}
+}
+
+@Step private mutating func serve() throws -> Bool {
     try #when(waiting > 0)
     nowServing += 1
     outputs.sandwich(ticket: nowServing)
+    return nowServing < 5
 }
```

The employee waits until they can serve, makes one sandwich and goes round again. After the fifth sandwich they go home. Nobody outside can call `serve()` any more.

```swift
var deli = try Deli.Machine.makeMachine()

try deli.send(.order)   // [.ticket(number: 1), .sandwich(ticket: 1)]
try deli.send(.order)   // [.ticket(number: 2), .sandwich(ticket: 2)]
```

All we did was order. Each `send` lets the employee work until there’s nothing left to do, so every order comes back with a ticket and then a sandwich.

The checker doesn’t wait for the employee. It also tries the mornings where the next customer orders first.

```text
Our test      Also checked
order         order
serve         order
order         serve
serve         serve
```

Your app may only ever produce the left column. A busy morning or a slow employee produces the right one. The model allows both, so SwiftTLA checks both. We will need the right-hand column again.

The staff are looking at the same line I am. When it empties at noon, I can go home. Can they?

```swift
@EventuallyAlways var staffGoHome: Bool { waiting == 0 }
```

I need the line to empty again. The staff need it to empty and stay empty.

```text
StaffedDeli held: every checked claim holds.

Checked
  Claims: everyoneCanGetASandwich reached, lineEmpties held, oneTicketAtATime held, staffGoHome held
  Left out: none
  Constraints: none
  Fairness: weak serve
...
```

Look at the last line of `Checked`. The employee is the deli’s own process, so SwiftTLA assumes *weak fairness* for their step. If the employee can keep serving, sooner or later they do. They may take a very long coffee break. They may not take an infinite one. Fairness is a promise about how the machine is driven, and the runtime keeps it for the deli’s own processes.

Both promises hold, and this deli can’t tell them apart. With five tickets, a line that keeps emptying must, sooner or later, empty for the last time. What would it take for the two to disagree?

## The sandwiches are too good

The customers love our sandwiches. They tell their friends, and people never stop coming.

```diff
-@Action mutating func order() throws {
-    try #when(lastTicket < 5)
+@Fair @Action mutating func order() throws {
     lastTicket += 1
     outputs.ticket(number: lastTicket)
 }
```

```diff
-    return nowServing < 5
+    return true
```

The ticket machine has no limit and the employee never goes home. `@Fair` on `order()` is a promise about the customers: while the till is open, somebody eventually walks in and orders. The customers aren’t ours to run, so this is an assumption about whoever drives the deli.

Now the two promises can disagree. If each customer leaves a minute before the next one arrives, the line keeps emptying and I get my sandwich, but the staff never go home. The question is whether everyone who orders still gets a sandwich when people never stop arriving.

```text
EndlessDeli did not finish: the search reached its limit of 1000000 states.

Checked
  Claims: lineEmpties undetermined, oneTicketAtATime undetermined, staffGoHome undetermined
  Left out: none
  Constraints: none
  Fairness: weak order, weak serve
...
```

With five tickets, the checker found an infinite wait after one order. This time it stopped at a million states without an answer.

Take a quiet afternoon where each customer leaves before the next arrives. Write down the two numbers every time the line empties.

```text
(0, 0)    (1, 1)    (2, 2)    (3, 3)    (4, 4)    …
```

Every time, exactly the same empty deli. Every time, a different state. The deli remembers how many tickets it has ever sold, and that number never comes back. The five-ticket deli had endless runs too, but they went round and round a few states. This one never repeats itself, and the checker gave up after a million.

We haven’t solved this problem. We come back to it in Chapter 2.

## A line that never ends

Take ticket 5 before anyone has been served. Four people are ahead of you. Just before each sandwich comes out, another customer joins the line. After each round of one order and one sandwich, count the people waiting, and count the sandwiches still to be made up to and including yours.

```text
Round    Waiting    Sandwiches until yours
0        5          5
1        5          4
2        5          3
3        5          2
4        5          1
5        5          0
```

You leave with five people waiting, as many as when you joined. Keep this up forever. The line never empties, and everyone eats. When I asked for an empty line, I asked for more than any one customer needs.

The argument for one customer is short. Count the people ahead of you, plus you. New arrivals go behind you. Each sandwich takes one off your count, and weak fairness keeps the sandwiches coming as long as the employee can serve. That’s an argument, not a check. The million-state search didn’t settle it.

The argument depends on one condition: *as long as the employee can serve.*

## Customer 151

We baked 150 rolls this morning.

```diff
+private(set) var sandwiches = 150

 @Step private mutating func serve() throws -> Bool {
-    try #when(waiting > 0)
+    try #when(waiting > 0 && sandwiches > 0)
     nowServing += 1
+    sandwiches -= 1
     outputs.sandwich(ticket: nowServing)
     return true
 }
```

When the last sandwich goes out and you’re still waiting, the employee can’t serve. Fairness doesn’t help, because there is nothing to serve. For every customer waiting, there must be a sandwich in the kitchen.

```swift
@Invariant var enoughSandwiches: Bool {
    waiting <= sandwiches
}
```

Should we have taken that last order? Here’s the [check](Reports/01/oversold.txt).

```text
SoldOutDeli violated enoughSandwiches.
...
  149. order: lastTicket: 148 → 149
  150. order: lastTicket: 149 → 150
  151. order: lastTicket: 150 → 151
```

That’s the right-hand column from before, 151 times. The cashier takes every order before the employee serves anyone. Weak fairness allows any *finite* delay, so this is a real morning. Every sandwich is still in the kitchen, and we broke our promise the moment we took the 151st customer’s money.

The deli hasn’t run out of sandwiches. It has run out of sandwiches it can sell.

## Closing time

A sandwich is for sale if it’s in the kitchen and nobody in line has paid for it.

```text
for sale = sandwiches - waiting
```

An order puts one more person in line, so one fewer sandwich is for sale. Serving takes a sandwich from the kitchen and a person from the line, and the two cancel out. So the till takes money only while there’s something for sale, and the employee goes home after the last sandwich.

```diff
 @Fair @Action mutating func order() throws {
+    try #when(waiting < sandwiches)
     lastTicket += 1
     outputs.ticket(number: lastTicket)
 }
```

```diff
-    return true
+    return sandwiches > 0
```

We’d also like to sell the last sandwich and send the staff home.

```swift
@Reachable var everySandwichCanBeSold: Bool { sandwiches == 0 }

@EventuallyAlways var staffGoHome: Bool {
    waiting == 0 && sandwiches == 0
}
```

This is where `@Fair` on `order()` matters. With one sandwich for sale and nobody in line, the staff go home only if one more customer comes in.

```text
ClosingDeli held: every checked claim holds.

Checked
  Claims: enoughSandwiches held, everySandwichCanBeSold reached, lineEmpties held, oneTicketAtATime held, staffGoHome held
  Left out: none
  Constraints: none
  Fairness: weak order, weak serve
  State limit: 1000000

Reached
  Distinct states: 22651
  Transitions: 44852
  Depth: 301
...
```

Every claim holds. Each order reserves one of the 150 sandwiches, so the ticket machine has a limit again, and the checker could finish.

```text
0 ≤ nowServing ≤ lastTicket ≤ 150
```

Can we serve everyone who comes through the door? No. We have 150 sandwiches. But everyone who pays gets one.

We know how to check a deli that closes. We still don’t know how to check one that stays open forever.

## Tomorrow morning

We add a menu.

[^bakery]: What if there were no ticket machine at all? Leslie Lamport worked that out in 1974 with his [Bakery algorithm](https://github.com/RoyalPineapple/SwiftTLA/blob/main/Examples/Sources/UpstreamPorts/Bakery/Bakery.swift).

---

[Swift files](Sources/01/) · [Checker reports and test output](Reports/01/)
