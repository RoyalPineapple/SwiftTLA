# Chapter 2 · The Wrong Sandwich

It takes longer to fry the bacon than it takes to say “BLT.”

You order one. I order a grilled cheese. By the time the cook gets back from the grill, we’ve both paid. You’re holding receipt 1, I’m holding receipt 2 and we’re both watching the sign.

Up comes 1. You get my grilled cheese.

A minute later I get your BLT. You paid first and got served first. We both went home with a sandwich. The line is empty. Which of yesterday’s checks would have caught the mistake?

None of them. Yesterday the kitchen gave you `.sandwich(ticket: 1)`. For all we know, it was a hot dog.

## Keep your receipt

Let’s give you a choice.

```swift
enum MenuItem: String, CaseIterable, Hashable, Sendable, FormalCollectionElement {
    case blt, grilledCheese, reuben, hotDog
}
```

When you pay, the printer runs twice. You keep the receipt. The ticket goes to the kitchen. Both say **1 · BLT**. When the cook wraps your sandwich, we’d like the wrapper to say the same thing.

In our [first machine](Sources/02/ManualDeli.swift), printing the receipt and adding a ticket to the queue happen in the same step.

```swift
private(set) var lastTicket = 0
private(set) var nowServing = 0
private(set) var tickets: [Ticket] = []
var waiting: Int { tickets.count }

@Action mutating func pay(_ item: MenuItem) throws {
    try #when(lastTicket < 150)
    lastTicket += 1
    let receipt = Receipt(number: lastTicket, item: item)
    let ticket = Ticket(number: lastTicket, item: item)
    tickets.append(ticket)
    outputs.receipt(value: receipt)
}
```

We’ve kept yesterday’s limit of 150 orders. How many people are waiting? Count the tickets in the kitchen.

New tickets go at the back of the queue. The cook takes the oldest ticket from the front, makes the sandwich and hits the button on the *Now Serving* sign.

```swift
@Action mutating func serve() throws {
    try #when(waiting > 0)
    let ticket = tickets[0]
    tickets.remove(at: 0)
    let sandwich = Sandwich(number: ticket.number, item: ticket.item)
    nowServing += 1
    outputs.sandwich(value: sandwich)
}
```

Here’s [your order](Sources/02/FirstSale.swift), with a look at the kitchen after each call.

```swift
var deli = try ManualDeli.Machine.makeMachine()
let payment = try deli.send(.pay(item: .blt))
let kitchen = deli.state

let pickup = try deli.send(.serve)
let after = deli.state
```

```text
Receipt 1  blt
Kitchen ticket 1  blt
Waiting 1  Now serving 0
Sandwich 1  blt
Waiting 0  Now serving 1
```

You’ve got receipt 1 while the sign still says 0. Only serving moves the sign. At pickup, the receipt, the kitchen ticket, the sign and the wrapper all say 1.

Now I’ll pay before the cook gets to your BLT. [This time](Reports/02/fifo.txt) we call `pay` twice, then `serve` twice.

```text
Receipt 1  blt
Receipt 2  grilledCheese
Kitchen queue: [1, 2]
Sandwich 1  blt
Sandwich 2  grilledCheese
```

That’s first in, first out, or FIFO. The kitchen keeps the queue in order. All we have to do is watch the sign.

## Sixteen perfect lunches

Let’s bring back [yesterday’s employee](Sources/02/OneEmployee.swift). We turn `serve` into a private `@Step` so the employee can call it whenever there’s a ticket in the queue.

```swift
@Process private static func employee() async throws {
    while true { try await serve() }
}
```

With four things on the menu, there are sixteen lunches the two of us can order. Here’s the inside of [the test](Sources/02/LunchTests.swift) for each pair.

```swift
var deli = try OneEmployee.Machine.makeMachine()
let first = try deli.send(.pay(item: yours))
let second = try deli.send(.pay(item: mine))
#expect(first == [.receipt(value: .init(number: 1, item: yours)),
                  .sandwich(value: .init(number: 1, item: yours))])
#expect(second == [.receipt(value: .init(number: 2, item: mine)),
                   .sandwich(value: .init(number: 2, item: mine))])
```

```text
Receipt 1  blt
Sandwich 1  blt
Receipt 2  grilledCheese
Sandwich 2  grilledCheese
Menu pairs tested: 16
```

All [sixteen lunches](Reports/02/lunch.txt) came out right. Look at the second and third lines. You’ve already got your BLT by the time I get my receipt.

`send` runs the employee’s available steps before returning. The first call pays for your sandwich and makes it. In sixteen lunches we never once tested the case we just walked through by hand.

## A cashier and a cook

Outside our test, the cashier has time to take several orders while the cook makes one sandwich. Let’s give them each a machine.

What about customer 151? We’ll do what delis do and reuse the numbers. We’ll use a roll that goes from 1 to 5 so we can see it turn over before lunch. The ticket machine and the sign both start at 5. The next number is 1.

Let’s give [`Kitchen`](Sources/02/Deli.swift) the ticket queue and the sign. It gets an order number and a menu item. It sends back the number on the sign and the wrapped sandwich. The till and kitchen share [the same Swift types](Sources/02/Menu.swift) through `@TLAShared`.[^setup]

```swift
@Outputs
enum Pickup: Hashable, Sendable {
    case ready(number: Int, sandwich: Sandwich)
}

@TLAModel(outputs: Pickup.self)
struct Kitchen {
    private(set) var tickets: [Ticket] = []
    private(set) var nowServing = 5

    @Action mutating func accept(@In(1...5) number: Int, item: MenuItem) {
        tickets.append(Ticket(number: number, item: item))
    }

    @Process private static func cook() async throws {
        while true { try await serve() }
    }

    @Step private mutating func serve() throws {
        try #when(!tickets.isEmpty)
        let ticket = tickets[0]
        tickets.remove(at: 0)
        let sandwich = Sandwich(number: ticket.number, item: ticket.item)
        nowServing = nowServing % 5 + 1
        outputs.ready(number: nowServing, sandwich: sandwich)
    }
}
```

Where are you in this model? You’re holding receipt 1. As long as that receipt is open, we owe you a BLT. That’s everything we need to know about you.

The till, `Deli`, keeps a copy in `receipts`. One open receipt represents one waiting customer.

```swift
@Linked(capacity: 5) var kitchen = Kitchen()
private(set) var lastTicket = 5
private(set) var receipts: [Int: MenuItem] = [:]
struct Handoff: Sendable, Hashable, FormalCollectionElement {
    let number: Int
    let sandwich: Sandwich
}
private(set) var counter: [Handoff] = []
var waiting: Int { receipts.count }

@Action mutating func pay(_ item: MenuItem) throws {
    try #when(waiting < 5)
    lastTicket = lastTicket % 5 + 1
    let receipt = Receipt(number: lastTicket, item: item)
    receipts[receipt.number] = receipt.item
    try $kitchen.send(.accept(number: lastTicket, item: item))
    outputs.receipt(value: receipt)
}
```

Follow `$kitchen.send`. Once your order is in the kitchen’s inbox, the cashier can give you your receipt. The cook can pick up the message later. If we’ve both paid and the cook hasn’t printed either ticket yet, the queue by the grill is empty. The cashier’s book already tells us two people are waiting.

`@Linked` gives us two message queues, one in each direction, with space for five messages apiece. The guard in `pay` limits the whole deli to five open orders. If all five numbers are in use, the cashier has to wait for one to come free before taking any more money.

## Who calls the next number?

The kitchen does. When the cook calls 1, you step up with receipt 1. The cashier uses the number the kitchen called to cross your order off the list.

```swift
@Outputs(of: \Self.$kitchen)
private mutating func receive(_ output: Pickup) {
    switch output {
    case .ready(let number, let sandwich):
        counter.append(Handoff(number: number, sandwich: sandwich))
    }
}

@Process private static func cashier() async throws {
    while true { try await handOver() }
}

@Step private mutating func handOver() throws {
    try #when(!counter.isEmpty)
    let call = counter[0]
    counter.remove(at: 0)
    receipts[call.number] = nil
    outputs.sandwich(value: call.sandwich)
}
```

Between `receive` and `handOver` the sandwich is on the counter and the receipt is still in the book. Remember that moment. It’s our chance to check the order.

## One customer at a time

Run `Deli` as a `Machine.Actor` and SwiftTLA gives its linked kitchen an actor of its own. We’ll record what comes out of the till.

```swift
let log = OSAllocatedUnfairLock(initialState: [Counter]())
let deli = try await Deli.Machine.Actor { output, _, _ in
    log.withLock { $0.append(output) }
}
```

On the actor, `send` returns `Void`. Our handler gets your receipt during the payment step. When the cashier hands you a sandwich, the handler runs again.

Let’s put [150 customers](Sources/02/OneAtATime.swift) through this deli, one at a time. After each payment we call `settle()` to wait for both actors to finish their work before the next person orders.

```swift
try await deli.send(.pay(item: item))
try await deli.settle()
```

```text
Receipt 1  blt
Sandwich 1  blt
Receipt 2  grilledCheese
Sandwich 2  grilledCheese
Orders checked one at a time: 150
```

All [150 customers](Reports/02/single.txt) got what they ordered. We’ve hired a cashier and a cook, and our test still makes the cashier stand there watching the bacon fry.

## Two receipts before the first sandwich

Move `settle()` below both payments. With `async let` the [two calls](Sources/02/LunchTests.swift) can run concurrently. Either of us can get to the till first.

```swift
async let yours: Void = deli.send(.pay(item: .blt))
async let mine: Void = deli.send(.pay(item: .grilledCheese))
_ = try await (yours, mine)
try await deli.settle()
```

Here’s [one run](Reports/02/actor.txt). In [56 of 100 lunches](Reports/02/runs.txt), both receipts came out before the first sandwich.

```text
Run 2
Receipt 1  blt
Receipt 2  grilledCheese
Sandwich 1  blt
Sandwich 2  grilledCheese
```

There’s my receipt, right above your sandwich. I can pay while you wait and you still get your BLT first.

## The wrong end of the queue

What happens if the cook accidentally grabs a ticket from the wrong end of the queue?

In [a copy of the kitchen](Sources/02/PileDeli.swift), we’ll change just two lines. Now the cook treats the tickets like a pile and takes the newest one first. We’ll call this version `PileDeli`.

```diff
-        let ticket = tickets[0]
-        tickets.remove(at: 0)
+        let ticket = tickets[tickets.count - 1]
+        tickets.remove(at: tickets.count - 1)
```

Run [the same two orders](Sources/02/TryThePile.swift) through the broken deli a hundred times. Here’s the first lunch and [the tally](Reports/02/trials.txt).

```text
Run 1
Receipt 1  blt
Receipt 2  grilledCheese
Sandwich 1  blt
Sandwich 2  grilledCheese
Both receipts before the first sandwich: 55 of 100
Lunches served out of order or with the wrong filling: 0 of 100
```

We just broke the kitchen and got a hundred perfectly good lunches. In 55 of them we even had both receipts before the first sandwich.

How many times did the cook have two tickets to choose from?

We can’t tell from the receipts. The cook could be halfway through making your BLT when my ticket lands. With only one ticket in the queue, both ends look the same.

## Two BLTs

Let’s give SwiftTLA the two models we just ran. Suppose the cook can either pick up your ticket or accept mine. The checker can follow both possibilities from exactly the same state.

First, check the wrapper against the number the kitchen called.

```swift
@Invariant var rightNumber: Bool {
    counter.isEmpty || counter[0].sandwich.number == counter[0].number
}
```

```swift
let bad = try await #check(PileDeli.self,
                           claims: \.rightNumber, failing: \.rightNumber)
```

```text
PileDeli violated rightNumber.
...
Reached
  Distinct states: 2034
  Transitions: 2616
  Depth: 7
```

`claims:` picks the rule. `failing:` tells Swift Testing we expect the checker to break it. To find out what we ordered, give the [report](Reports/02/number.txt) to the actor and replay the steps it found.

```swift
let replay = try await bad.replay(on: PileDeli.Machine.Actor.self)
let state = try replay._liveState
```

Here’s what [the replay](Sources/02/Check.swift) found on the counter.

```text
Receipt 1  blt
Now serving 1
Sandwich 2  blt
```

We both ordered BLTs. You could eat the whole sandwich and never know you got mine.

## What if I order a grilled cheese?

The sign says 1, so you’re the one who’ll step up. Let’s look up receipt 1 and compare it with the filling.

```swift
@Invariant var rightSandwich: Bool {
    counter.isEmpty || receipts[counter[0].number] == counter[0].sandwich.item
}
```

```swift
let bad = try await #check(PileDeli.self,
                           claims: \.rightSandwich, failing: \.rightSandwich)
```

```text
PileDeli violated rightSandwich.
...
Reached
  Distinct states: 2151
  Transitions: 2838
  Depth: 7
```

The [checker’s trace](Reports/02/pile.txt) starts with an empty deli. Six steps later, the cashier has a problem.

```mermaid
sequenceDiagram
    participant T as Till
    participant Q as Kitchen inbox
    participant K as Cook
    T->>Q: 1 · You pay for a BLT
    T->>Q: 2 · I pay for a grilled cheese
    Q->>K: 3 · Print ticket 1 · BLT
    Q->>K: 4 · Print ticket 2 · Grilled cheese
    Note over K: Ticket 2 is on top
    K->>K: 5 · Make sandwich 2 and call 1
    K-->>T: 6 · Deliver sandwich 2
```

The tickets arrived in order. At step 5 the cook took the one on top.

```text
Receipt 1  blt
Now serving 1
Sandwich 2  grilledCheese
```

Your BLT is still a ticket in the kitchen. Compare [our first live lunch](Reports/02/trials.txt) with [the replay](Reports/02/replay.txt).

| | Live lunch | Checker replay |
|---|---|---|
| Your receipt | 1 · BLT | 1 · BLT |
| My receipt | 2 · Grilled cheese | 2 · Grilled cheese |
| First sandwich | 1 · BLT | **2 · Grilled cheese** |

Two receipts before the first sandwich, just as we’d expect. The difference is which ticket the cook picked up. In the replay, step 4 put mine on top of yours before the cook got to the pile.

At the first till, we decided exactly when to call `serve`. With two actors, even two payments in a row don’t guarantee that both tickets reach the cook in time. The checker found a schedule where they do.

## Back to the front of the queue

Put the original [kitchen](Sources/02/Deli.swift) back.

```swift
let ticket = tickets[0]
tickets.remove(at: 0)
```

Now let both tickets arrive before the cook reaches for one. Mine goes to the back, yours comes off the front. The cook wraps sandwich 1 and calls 1. Nothing changes for the cashier or for either of us.

## Will I get my sandwich?

Suppose the cook never makes a sandwich. Look back at our two rules. Both start with `counter.isEmpty ||`. They’d pass all day.

Yesterday we could wait for the line to empty. Now somebody can take your place before I’ve even picked up my lunch. How do we tell whether you got served?

Follow your receipt. While you’re waiting, the cashier has a 1 in the book. Only `handOver` can cross it off. Even if somebody takes number 1 again on the very next step, there has to be a moment when 1 is free.

```swift
@AlwaysEventually var receipt1Clears: Bool { !receipts.keys.contains(1) }
@AlwaysEventually var receipt2Clears: Bool { !receipts.keys.contains(2) }
@AlwaysEventually var receipt3Clears: Bool { !receipts.keys.contains(3) }
@AlwaysEventually var receipt4Clears: Bool { !receipts.keys.contains(4) }
@AlwaysEventually var receipt5Clears: Bool { !receipts.keys.contains(5) }
```

Pick any point in the day. From there, each number must be free now or become free later. The five numbers can take turns being free. They never have to be free together.

Let’s also make the checker show that our two orders can overlap.

```swift
@Reachable var bothWaiting: Bool {
    receipts[1] == .blt && receipts[2] == .grilledCheese
}
```

Now we’ll ask SwiftTLA to check the whole deli. Both actors keep working and the till can keep taking payments.[^check]

```swift
let report = try await #check(Deli.self)
```

```text
Deli held: every checked claim holds.

Checked
  Claims: NoQueueOverfill held, NoUnacceptedMessage held, bothWaiting reached, receipt1Clears held, receipt2Clears held, receipt3Clears held, receipt4Clears held, receipt5Clears held, rightNumber held, rightSandwich held
  Left out: none
  Constraints: none
  Fairness: weak deliver_kitchen_outputs, weak deliver_self__send_kitchen, weak self.handOver, weak kitchen.serve
  State limit: 1000000
...
Reached
  Distinct states: 338805
  Transitions: 925140
  Depth: 41
```

The [report](Reports/02/deli.txt) ends with our two receipts open together. The checker found that morning again. This time the number on the wrapper matches the kitchen’s call, the filling matches the receipt for that number and every open receipt eventually clears.

There’s a condition on that last promise. Look at `Fairness`. Your order has to reach the kitchen, the cook has to serve it, the reply has to reach the counter and the cashier has to hand it over. For each of those four jobs, the checker assumes that if it stays possible, someone eventually does it. Nobody else has to come in and order lunch to get yours moving.

## Where did 338,805 states come from?

We’ve got two employees and five people waiting. How much trouble can they get into?

Give each of those five people a choice of four sandwiches. That’s 4 × 4 × 4 × 4 × 4, or **1,024 possible lunches**. Pick just one. Say we all ordered BLTs.

Where’s my BLT? The message might still be on its way to the kitchen. My ticket might be waiting by the grill. The cook might have made my sandwich and sent word back. Or it might be on the counter.

Even with all five of us ordering exactly the same thing, there are 56 ways to divide those five orders among those four places. The sign has five possible numbers. That gives us 1,024 × 56 × 5 = **286,720 states** just for the times when all five of us are waiting.

Count the quieter moments too and you get 338,805 states. The checker followed 925,140 transitions between them.

We ran the broken kitchen a hundred times. It got lunch right a hundred times. To catch the mistake, we needed the cook to reach for a ticket one step later.

## Customer six

Suppose we’ve served five people and the kitchen is empty. The sign says 5. The last ticket was 5. There are no open receipts and no messages on the way.

We’re back at opening time. The checker already knows what can happen next.

Let’s see what the cashier actually hands out. The [live test](Sources/02/LunchTests.swift) matches each sandwich with its receipt, right down to the number and filling. We sent 150 orders through the two actors in groups of five. Here are the first few orders and the final tally from [that run](Reports/02/rush.txt).

```text
Receipt 1  blt
Receipt 2  grilledCheese
Sandwich 1  blt
Sandwich 2  grilledCheese
...
Receipt 5  blt
Sandwich 5  blt
Receipt 1  grilledCheese
Receipt 2  reuben
Sandwich 1  grilledCheese
Sandwich 2  reuben
...
Receipts: 150
Sandwiches: 150
Waiting: 0
```

You were the first person through the door. You got number 1 and a BLT. The sixth customer got number 1 and a grilled cheese.

This time that’s exactly what they ordered.

[^setup]: These examples use a [small compiler plugin](Sources/02/Plugin.swift) to make the shared declarations available to the model macro.

[^check]: The full report comes from the same native checker on a [dedicated thread](Sources/02/Stack.swift) with a 1 GiB stack for the macOS debug build.

---

[Swift files](Sources/02/) · [Checker reports and test output](Reports/02/)
