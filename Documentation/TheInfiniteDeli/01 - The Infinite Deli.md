# Chapter 1 · The Infinite Deli

There’s a line out the door. Can we serve everyone?

## A roll of 100 tickets

The ticket machine holds a roll of 100 tickets, numbered 1 through 100. You order, pay and take a ticket. When the sign behind the counter changes to your number, you get your sandwich and leave.[^bakery]

To see who’s in line, look at the last ticket sold and the number on the sign. If the machine has sold ticket 4 and the sign says 1, tickets 2, 3 and 4 are waiting. The difference tells us how many.

In a Swift test we get to decide who goes next. We can have the deli serve you before I order, or let me get my ticket first. We’ll [write the deli](Sources/01/Chapter.swift) once, try one morning ourselves, then ask SwiftTLA to explore both possibilities every time it has that choice.

```swift
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct Deli {
    @Outputs
    enum Counter: Hashable, Sendable {
        case ticket(number: Int)
        case sandwich(ticket: Int)
    }

    private(set) var lastTicket = 0
    private(set) var nowServing = 0

    var waiting: Int { lastTicket - nowServing }

    @Action mutating func order() throws {
        try #when(lastTicket < 100)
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

We keep those two numbers in the deli’s *state*. Each `@Action` is something we can ask the deli to do. The `@TLAModel` macro gives us a machine we can run in a Swift test.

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
noMatchingSuccessor: waiting > 0 does not hold
```

That’s the `#when(waiting > 0)` in `serve()` refusing us. The sign still says 0. You order first, and I’m right behind you.

```swift
try deli.send(.order)   // [.ticket(number: 1)]
try deli.send(.order)   // [.ticket(number: 2)]
try deli.send(.serve)   // [.sandwich(ticket: 1)]
```

The sign changed to 1 and you got your sandwich. I’m holding ticket 2.

The counter could also have served you before I ordered. This drawing shows both ways for the first two tickets on the roll, up to the point where I get my sandwich. The other 98 tickets would not fit on the page. Each box shows `(lastTicket, nowServing)` and the last thing the deli handed over.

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

I’m behind you. The *Now Serving* sign should never go backwards.

```swift
@Invariant var signNeverGoesBack: Bool {
    nowServing >= previous.nowServing
}
```

An *invariant* is a rule that must always hold. This one reads `previous`, so it compares the two ends of every step. In [our Swift test](Sources/01/Reports.swift) we import `SwiftTLATesting` and ask the checker to look at just this rule.

```swift
let report = try await #check(Deli.self, claims: \.signNeverGoesBack)
print(report)
```

With `send` we picked a path through the drawing. With `#check`, SwiftTLA starts at the same front door, tries every action the deli will accept and keeps going from each new state. It checks this rule on every move, even a move that takes us somewhere we’ve been before.

```text
Deli held: every checked claim holds.

Checked
  Claims: signNeverGoesBack held
...
```

Let’s see what it takes to break [that check](Reports/01/first.txt). In a [copy of the deli](Sources/01/Chapter.swift) called `SkippingDeli`, change one line in `serve()`.

```diff
-    nowServing += 1
+    nowServing += 2
     outputs.sandwich(ticket: nowServing)
```

You order, I order, the sign jumps straight to 2 and I get my sandwich. You’re still standing there with ticket 1. According to the deli the line is empty.

```text
SkippingDeli held: every checked claim holds.

Checked
  Claims: signNeverGoesBack held
...
```

**The check passes.** On the step that skipped you, it asked whether `2 >= 0`. It is.

We could insist that the sign stay put or advance by exactly one.

```swift
@Invariant var neverSkipsATicket: Bool {
    nowServing == previous.nowServing || nowServing == previous.nowServing + 1
}
```

Try a different mistake. In [`PayMovesSignDeli`](Sources/01/Chapter.swift), the sign advances by one **when you order**. You have ticket 1 and the sign says 1. Nobody’s made a sandwich.

```text
PayMovesSignDeli held: every checked claim holds.

Checked
  Claims: neverSkipsATicket held
...
```

Of course [it passes](Reports/01/order-moves-sign-old-check.txt). The sign moved by one. We forgot to say when.

Taking an order moves the ticket machine. Serving a sandwich moves the sign. Add up how far the two numbers moved. In one step the total can be at most one.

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

The [checker](Reports/01/broken.txt) found a shorter way to skip you. You order, and the sign jumps straight to 2, a ticket nobody has bought.

In the [other deli](Reports/01/order-moves-sign.txt), the very first order moves both numbers.

```text
PayMovesSignDeli violated oneTicketAtATime.
...
  1. order: lastTicket: 0 → 1, nowServing: 0 → 1
```

Put `+= 1` back in `serve()` and [check the original deli](Reports/01/repaired.txt) with the stronger rule.

```text
Deli held: every checked claim holds.

Checked
  Claims: oneTicketAtATime held
...
Reached
  Distinct states: 10101
  Transitions: 19901
  Depth: 201
```

There are 5,151 possible pairs of numbers, yet the checker found 10,101 states. Look at `(2, 1)` in the drawing. In one box the deli just handed out sandwich 1. In the other it just sold ticket 2. SwiftTLA remembers the last output, so those count as two states. 4,950 pairs can be reached both ways. At `(2, 2)` even the outputs agree, and the checker explores the rest of the morning once.

## Can or will?

A single bad step broke our rule. A promise that something bad never happens is a *safety* property. Ours limits how far the counters move. The sign could stay on 1 forever and pass every check so far.

You’re eating your sandwich. I’m holding ticket 2. You point out that the deli *can* serve every ticket on the roll.

```swift
@Reachable var everyoneCanGetASandwich: Bool { nowServing == 100 }
```

For `@Reachable`, one way to get there will do. The [checker](Reports/01/fixed.txt) found a morning with 100 orders followed by 100 sandwiches.

```text
Witness: everyoneCanGetASandwich is reached
  0. start: lastTicket: 0, nowServing: 0
...
  100. order: lastTicket: 99 → 100
  101. serve: nowServing: 0 → 1
...
  200. serve: nowServing: 99 → 100
```

You’re right. But I don’t need to know that my sandwich is possible. I need to know that it’s coming.

This is where *temporal logic* comes in. A run of the deli is a sequence of states. Leslie Lamport calls that sequence a *behavior* in [The Temporal Logic of Actions](https://lamport.azurewebsites.net/pubs/lamport-actions.pdf), the TLA in SwiftTLA. We’ve written rules about a state and about the step from one state to the next. With words like *always* and *eventually* we can make a claim about a whole behavior.

*Will* everyone who pays get a sandwich? That’s a *liveness* question. We’re asking for something to happen eventually. Look at `serve()` again. The only way out of this line is with a sandwich. If the line empties again after I join it, I must have my sandwich.

```swift
@AlwaysEventually var lineEmpties: Bool { waiting == 0 }
```

Pick any moment in the day. The line must be empty then or become empty later. The word *always* lets me pick the moment just after I paid. The empty shop at opening time is no use to me.

```text
Deli violated lineEmpties.
...
Trace
  0. start: lastTicket: 0, nowServing: 0
  1. order: lastTicket: 0 → 1  ← the cycle starts here
  2. the state stays: no field changed
  From state 1 on, nothing happens: the state stays as it is forever.
```

An hour into a test, you still wouldn’t know whether that first customer will eat. The checker found a loop. After one order the deli can sit in state 1 forever.

If you’ve written a download manager, you know the difference. One test can show a download finishing. Your user wants to know whether the download they started will ever finish.

## Who’s making the sandwiches?

That first morning, who called `serve()`? We did. An `@Action` runs only when someone outside the deli sends it. Our test did the employee’s job, and we left the employee out of the model.

So we hire a clerk. A `@Process` makes them part of the deli.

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
+    return nowServing < 100
 }
```

The clerk waits until there’s an order, makes one sandwich and goes round again. After the 100th sandwich they go home. Nobody outside [`StaffedDeli`](Sources/01/Chapter.swift) can call `serve()` any more.

```swift
var deli = try StaffedDeli.Machine.makeMachine()

try deli.send(.order)   // [.ticket(number: 1), .sandwich(ticket: 1)]
try deli.send(.order)   // [.ticket(number: 2), .sandwich(ticket: 2)]
```

All we did was order. Each `send` lets the clerk work until there’s nothing left to do. The checker also tries the mornings when the next customer gets an order in first.

```text
Our test      Also checked
order         order
serve         order
order         serve
serve         serve
```

## Can we go home?

At noon the clerk looks up and sees an empty line. I’m outside eating my sandwich. We can both see `waiting == 0`.

```swift
@AlwaysEventually var lineEmpties: Bool { waiting == 0 }
@EventuallyAlways var staffGoHome: Bool { waiting == 0 }
```

From my side of the counter, `@AlwaysEventually` is enough. Pick any moment I’m waiting and I’ll see the line empty again. Somebody can walk in a second later for all I care.

The clerk takes their coat off the hook. If you walk in at 12:01, it goes straight back up. Turn those same two words around. `@EventuallyAlways` asks whether there’ll come a time when the line empties and *stays* empty.

```text
StaffedDeli held: every checked claim holds.

Checked
  Claims: everyoneCanGetASandwich reached, lineEmpties held, oneTicketAtATime held, staffGoHome held
  Left out: none
  Constraints: none
  Fairness: weak serve
...
```

Look at `Fairness: weak serve`. For a step in the deli’s own process, SwiftTLA assumes *weak fairness*. If the clerk stays able to serve, sooner or later they do. They can take a very long coffee break. They can’t take an infinite one.

Both promises hold. With 100 tickets, the line can form at most 100 times. Once it empties after the last sale, it stays empty. That’s true even if we only sell three.

## The sandwiches are too good

Oh no. The customers love our sandwiches. They tell their friends, and people never stop coming.

It starts quietly enough. I leave, the clerk reaches for their coat and the bell over the door rings. You come in, order, eat and leave. The clerk reaches for their coat again.

Put the ticket machine away for a minute. On this [quiet shift](Sources/01/Chapter.swift) there’s either one person waiting or nobody. The clerk still serves whenever there’s work. Here’s the new rule for arrivals.

```swift
@Fair @Action mutating func order() throws {
    try #when(waiting == 0)
    waiting += 1
}
```

The guard gives us a gap between customers. The `@Fair` on `order()` says that if the shop stays empty, somebody eventually walks in. We can hire a clerk. We have to *assume* the customers will come.

```text
QuietDeli violated staffGoHome.

Checked
  Claims: lineEmpties held, staffGoHome violated
...
Trace
  0. start: waiting: 0  ← the cycle starts here
  1. order: waiting: 0 → 1
  2. serve: waiting: 1 → 0
  The last step returns to state 0; steps 1 to 2 repeat forever.
```

There’s my empty line, at the end of step 2. There’s the clerk’s problem, back at step 1. The checker only needed [two states](Reports/01/quiet.txt) to show us a shift that lasts forever.

Back at our [100-ticket deli](Sources/01/Chapter.swift), give the machine an endless roll and let people order while the clerk is busy.

```diff
-@Action mutating func order() throws {
-    try #when(lastTicket < 100)
+@Fair @Action mutating func order() throws {
     lastTicket += 1
     outputs.ticket(number: lastTicket)
 }
```

```diff
-    return nowServing < 100
+    return true
```

This time we ask the checker the same two questions.

```text
EndlessDeli did not finish: the search reached its limit of 1000000 states.

Checked
  Claims: lineEmpties undetermined, oneTicketAtATime undetermined, staffGoHome undetermined
  Left out: none
  Constraints: none
  Fairness: weak order, weak serve
...
```

Two states were enough for a shift that lasts forever. Now a million won’t do. Take that same quiet afternoon and write down the two numbers each time the line empties.

```text
(0, 0)    (1, 1)    (2, 2)    (3, 3)    (4, 4)    …
```

It’s the same empty deli every time, but the checker sees a different state. The ticket machine remembers how many lunches we’ve sold, even when everybody’s gone home. `undetermined` means the checker hit its limit before it could give us an answer.

We’ll come back to those numbers tomorrow. First, there’s something wrong with our question.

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

Count the people ahead of you, plus you. New arrivals go behind you. Each sandwich takes one off your count. That’s how we can reason about your place in the line even though the [million-state search](Reports/01/endless.txt) didn’t finish.

There’s a catch. Weak fairness keeps the sandwiches coming only *as long as the clerk can make them*.

## Customer 151

We baked 150 rolls this morning.

```diff
+private(set) var sandwiches = 150

 @Step private mutating func serve() throws -> Bool {
-    try #when(waiting > 0)
+    try #when(waiting > 0 && sandwiches > 0)
     nowServing += 1
     outputs.sandwich(ticket: nowServing)
+    sandwiches -= 1
     return true
 }
```

If we hand over the last sandwich while you’re still waiting, no amount of fairness can get you lunch. We need enough rolls in the kitchen for everyone in line.

```swift
@Invariant var enoughSandwiches: Bool { waiting <= sandwiches }
```

I’d have gone looking for the moment the cook gave away the last sandwich. Here are the [last three steps](Reports/01/oversold.txt) the checker found.

```text
SoldOutDeli violated enoughSandwiches.
...
  149. order: lastTicket: 148 → 149
  150. order: lastTicket: 149 → 150
  151. order: lastTicket: 150 → 151
```

There isn’t a single `serve` in the entire trace. All 151 customers paid before the first sandwich came out. Weak fairness allows any *finite* delay.

That little comparison, `waiting <= sandwiches`, caught the mistake the moment we took the 151st customer’s money.

The deli hasn’t run out of sandwiches. It has run out of sandwiches it can sell.

## Closing time

To find out how many sandwiches we can still sell, take the number in the kitchen and subtract the ones we owe. That’s `sandwiches - waiting`.

When I pay, `waiting` goes up by one and there’s one less sandwich for sale. When the clerk serves me, both numbers go down by one. The difference stays the same. We can take another order as long as there are more sandwiches than people waiting.

```diff
 @Fair @Action mutating func order() throws {
+    try #when(waiting < sandwiches)
     lastTicket += 1
     outputs.ticket(number: lastTicket)
 }
```

The clerk can finish work when the last sandwich goes out. Here’s the change to `serve()`.

```diff
-    return true
+    return sandwiches > 0
```

Selling the last sandwich is possible. The clerk wants to know if it’s inevitable.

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

Each order reserves a roll, so the ticket machine can never get past 150. This time the [checker finished](Reports/01/closing.txt). The Swift test took about three seconds on an M2 Max in a debug build. The line always empties again, and the only way out is still through `serve()`.

We can feed the first 150 people through the door. Everyone who pays gets a sandwich.

Starting tomorrow the bakery will bring us fresh rolls all day. We can stay open. That brings back both of our problems. The ticket numbers keep getting bigger, and the line might never empty. How will we know whether *you* got served? And every hundred customers, somebody has to load a new roll into the ticket machine.

The clerk unplugs the sign. On the counter is a charging rack with three buzzers. A buzzer comes back when its sandwich goes out. Nobody has to refill anything.

[Chapter 2 · The Wrong Sandwich](02%20-%20The%20Wrong%20Sandwich.md)

[^bakery]: For a different take on taking turns, see Leslie Lamport’s [Bakery algorithm](../../Examples/Sources/UpstreamPorts/Bakery/Bakery.swift).

---

[Swift files](Sources/01/) · [Tests](Sources/01/Reports.swift) · [Closing shift test](Sources/01/CheckClosingTime.swift) · [Checker reports and test output](Reports/01/)

## Run the examples

All four chapters are test targets in [one Swift package](Package.swift). The package builds the [shared menu](Sources/DeliMenu/Menu.swift) and its [compiler plugin](Sources/MenuPlugin/Plugin.swift) for you.

I ran the examples on an M2 Max. The first combined check uses a debug build. The larger models use release builds. Timings are for the Swift tests, including the checker process, after the build finished. From the repository root, run one combined check per chapter with these commands.

```sh
cd Documentation/TheInfiniteDeli
../../scripts/local-validation.sh swiftpm-test checkClosingTime 4
../../scripts/local-validation.sh swiftpm-test checkAllBuzzers 4 --release
../../scripts/local-validation.sh swiftpm-test checkAllOrders 4 --release
../../scripts/local-validation.sh swiftpm-test checkTheStreet 4 --release
```

Replace the test name with `reversePickup` to try the two actors, `lastReuben` to see the stale board sell one Reuben too many, or `lunchHour` to send ten customers into the deli. Scheduling can change the order of events in the live runs.
