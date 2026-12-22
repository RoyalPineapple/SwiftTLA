# Chapter 2 · The Wrong Sandwich

It takes longer to fry the bacon than it takes to say “BLT.”

You order one. I order a grilled cheese. By the time the cook gets back from the grill, we’ve both paid. You’ve got buzzer 1 and I’ve got buzzer 2.

Yours goes off. You hand it back to the cashier and unwrap my grilled cheese.

A minute later my buzzer goes off. I get a grilled cheese too.

You paid first and got served first. We both went home with a sandwich. The line is empty. Which of yesterday’s checks would have caught the mistake?

None of them. Yesterday the kitchen gave you `.sandwich(ticket: 1)`. For all we know, it was a hot dog.

## Five buzzers

Here’s today’s menu.

```swift
enum MenuItem: String, CaseIterable, Hashable, Sendable, FormalCollectionElement {
    case blt, grilledCheese, reuben, hotDog
}
```

The cashier takes the first buzzer off the rack and hands it to you. A ticket goes to the kitchen. It tells the cook what to make and which buzzer to call when it’s ready.

We’ll write down what we owe you as `Buzzer(number: 1, item: .blt)`. The number is printed on the buzzer. The BLT goes with it only until you pick up your lunch. Then the buzzer goes back on the far end of the rack. Next time we call number 1, it might be for a hot dog.

In our [first deli](Sources/02/ManualDeli.swift) the till and the kitchen share a single machine.

```swift
private(set) var rack: [Int] = [1, 2, 3, 4, 5]
private(set) var tickets: [Ticket] = []
var waiting: Int { tickets.count }

@Action mutating func pay(_ item: MenuItem) throws {
    try #when(!rack.isEmpty)
    let number = rack[0]
    rack.remove(at: 0)
    let buzzer = Buzzer(number: number, item: item)
    let ticket = Ticket(number: number, item: item)
    tickets.append(ticket)
    outputs.buzzer(value: buzzer)
}
```

When all five buzzers are out, the till has to wait. The cook takes the oldest ticket, makes the sandwich and calls the number on that ticket. For now we’ll do the whole pickup in one step.

```swift
@Action mutating func serve() throws {
    try #when(waiting > 0)
    let ticket = tickets[0]
    tickets.remove(at: 0)
    let sandwich = Sandwich(number: ticket.number, item: ticket.item)
    rack.append(ticket.number)
    outputs.sandwich(value: sandwich)
}
```

Watch the rack when [you order a BLT](Sources/02/FirstSale.swift).

```text
Buzzer 1  blt
Kitchen ticket 1  blt
Waiting 1  Rack [2, 3, 4, 5]
Sandwich 1  blt
Waiting 0  Rack [2, 3, 4, 5, 1]
```

Look where number 1 ended up. After 2, 3, 4 and 5, it’s ready to go out again. Five buzzers put a limit on how many people can be waiting at once. We can still sell a thousand lunches.

Now I’ll order before you get your BLT. We’ll call `pay` twice, then `serve` twice.

```text
Buzzer 1  blt
Buzzer 2  grilledCheese
Kitchen queue: [1, 2]
Sandwich 1  blt
Sandwich 2  grilledCheese
```

First in, first out, or FIFO. The kitchen keeps the [tickets in order](Reports/02/fifo.txt). All we have to do is wait for the buzz.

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
#expect(first == [.buzzer(value: .init(number: 1, item: yours)),
                  .sandwich(value: .init(number: 1, item: yours))])
#expect(second == [.buzzer(value: .init(number: 2, item: mine)),
                   .sandwich(value: .init(number: 2, item: mine))])
```

```text
Buzzer 1  blt
Sandwich 1  blt
Buzzer 2  grilledCheese
Sandwich 2  grilledCheese
Menu pairs tested: 16
```

All [sixteen lunches](Reports/02/lunch.txt) came out right. Look at the second and third lines. You’ve already got your BLT by the time I get my buzzer.

`send` runs the employee’s available steps before returning. The first call pays for your sandwich and makes it. In sixteen lunches we never once tested the case we just walked through by hand.

## A cashier and a cook

The cashier should be able to take my money while the cook is still frying your bacon. We’ll give them each a machine and let them send each other messages.

The [kitchen](Sources/02/Deli.swift) owns the queue. It can accept a ticket while another one is waiting. The cook’s process takes one ticket at a time. `@In(1...5)` gives SwiftTLA the five possible buzzer numbers.

```swift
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
    outputs.call(number: ticket.number, sandwich: sandwich)
}
```

Yesterday the cook added one to the number on the sign. Today the cook reads the number straight off the oldest ticket. That’s what goes into `outputs.call`.

The till owns the rack. It also keeps a list of the buzzers out with customers, in the order it handed them out. Each entry tells us which sandwich we owe. Both machines use the [same Swift types](Sources/02/Menu.swift) through `@TLAShared`.[^setup]

```swift
@Linked(capacity: 5) var kitchen = Kitchen()
private(set) var rack: [Int] = [1, 2, 3, 4, 5]
private(set) var buzzers: [Buzzer] = []
var waiting: Int { buzzers.count }

@Action mutating func pay(_ item: MenuItem) throws {
    try #when(!rack.isEmpty)
    let number = rack[0]
    rack.remove(at: 0)
    let buzzer = Buzzer(number: number, item: item)
    buzzers.append(buzzer)
    try $kitchen.send(.accept(number: number, item: item))
    outputs.buzzer(value: buzzer)
}
```

Follow `$kitchen.send`. The cashier can give you your buzzer as soon as the order is in the kitchen’s inbox. The cook can pick up the message later. We could both be standing here with buzzers and there might be **no tickets by the grill**. To count the people waiting, count the buzzers in their hands.

`@Linked` gives us a queue in each direction, with room for five messages apiece. On the way back, the [cashier](Sources/02/Deli.swift) puts the kitchen’s reply on the counter.

```swift
@Outputs(of: \Self.$kitchen)
private mutating func receive(_ output: Pickup) {
    switch output {
    case .call(let number, let sandwich):
        counter.append(Handoff(number: number, sandwich: sandwich))
    }
}
```

Each reply pairs the number the cook called with the sandwich they made. The cashier hands over any sandwiches already on the counter before taking another payment.

```swift
@Step private mutating func handOver() throws {
    try #when(!counter.isEmpty)
    let call = counter[0]
    counter.remove(at: 0)
    buzzers = buzzers.filter { buzzer in buzzer.number != call.number }
    rack.append(call.number)
    outputs.sandwich(value: call.sandwich)
}
```

Just before `handOver()`, your sandwich is on the counter and you’re still holding your buzzer. That’s our chance to compare them.

## Two buzzers before the first sandwich

Run the till, `Deli`, as a `Machine.Actor` and SwiftTLA gives its linked kitchen an actor of its own. We’ll record what comes out of the till.

```swift
let log = OSAllocatedUnfairLock(initialState: [Counter]())
let deli = try await Deli.Machine.Actor { output, _, _ in
    log.withLock { $0.append(output) }
}
```

On the actor, `send` returns `Void`. Our handler gets your buzzer during the payment step. When the cashier hands you a sandwich, the handler runs again.

If we wait for both actors to finish after each payment with `settle()`, [150 customers](Reports/02/single.txt) get their sandwiches and the cashier still spends the morning watching the bacon fry. This time we’ll wait just once, after both payments. With `async let` the [two calls](Sources/02/LunchTests.swift) can run concurrently. Either of us can get to the till first.

```swift
async let yours: Void = deli.send(.pay(item: .blt))
async let mine: Void = deli.send(.pay(item: .grilledCheese))
_ = try await (yours, mine)
try await deli.settle()
```

Here’s [one of our hundred lunches](Reports/02/actor.txt) where I paid while you waited. [The timing varies](Reports/02/runs.txt).

```text
Run 2
Buzzer 1  blt
Buzzer 2  grilledCheese
Sandwich 1  blt
Sandwich 2  grilledCheese
```

There’s my buzzer, just above your sandwich. We’ve finally run the right-hand column from Chapter 1.

## The wrong end of the queue

What if the cook grabs a ticket from the wrong end of the rail? In [`PileDeli`](Sources/02/PileDeli.swift) we’ll change two lines so the newest ticket comes off first.

```diff
-        let ticket = tickets[0]
-        tickets.remove(at: 0)
+        let ticket = tickets[tickets.count - 1]
+        tickets.remove(at: tickets.count - 1)
```

Run [the same two orders](Sources/02/TryThePile.swift) through the broken deli a hundred times. Here’s the first lunch and [the tally](Reports/02/trials.txt).

```text
Run 1
Buzzer 1  blt
Buzzer 2  grilledCheese
Sandwich 1  blt
Sandwich 2  grilledCheese
Both buzzers before the first sandwich: 63 of 100
Lunches served out of order: 0 of 100
Lunches with the wrong filling: 0 of 100
```

We broke the kitchen and got a hundred perfectly good lunches. In 63 of them we even had both buzzers before the first sandwich. [Another hundred lunches](Reports/02/trials-repeat.txt) gave us 52 overlaps and the same spotless record.

How often did the cook actually have two tickets to choose from? We can’t tell from the buzzers. Suppose the till has sent both orders and the cook has just printed your ticket. Watch what happens next.

| Your ticket is the only one there | Both tickets are there |
|---|---|
| Take ticket 1, make your BLT and call 1 | Print ticket 2 and put it behind ticket 1 |
| Print ticket 2 | Take ticket 2, make my grilled cheese and call 2 |

Both mornings start with the same two payments. With only one ticket by the grill, both ends of the queue look the same.

## Two BLTs

Each ordering of the cashier’s and cook’s steps is called an *interleaving*. We can’t make the actors choose the right-hand column by ordering faster. SwiftTLA can follow both columns from exactly the same state. Which buzzer should go off first? The first one we handed out.

```swift
@Invariant var firstInFirstOut: Bool {
    counter.isEmpty || (!buzzers.isEmpty && counter[0].number == buzzers[0].number)
}
```

```swift
let bad = try await #check(PileDeli.self,
                           claims: \.firstInFirstOut, failing: \.firstInFirstOut)
```

```text
PileDeli violated firstInFirstOut.
...
Reached
  Distinct states: 2034
  Transitions: 2616
  Depth: 7
```

`claims:` picks the rule. `failing:` tells Swift Testing we expect the checker to break it. Give the [report](Reports/02/number.txt) to a fresh actor and we can replay the very steps that broke it.

```swift
let replay = try await bad.replay(on: PileDeli.Machine.Actor.self)
let state = try replay._liveState
#expect(!state.firstInFirstOut)
#expect(state.rightSandwich)
```

```text
First waiting  1  blt
Buzzer called  2
Sandwich       2  blt
```

We both ordered BLTs. The cook took my ticket, made my BLT and called my buzzer. I got exactly what I paid for. I also got it before you.

If we only checked the filling, we’d never catch me cutting in line.

## What if I order a grilled cheese?

There’s still something to explain about our first lunch. Taking my ticket off the wrong end would make **my** buzzer go off. How did you end up with my grilled cheese?

Put the tickets back in order. This time the cook takes your ticket off the front, then glances back at the rail and reads the filling from the newest order. Here’s the mistake in [`MixedDeli`](Sources/02/MixedDeli.swift).

```swift
let ticket = tickets[0]
let filling = tickets[tickets.count - 1].item
tickets.remove(at: 0)
let sandwich = Sandwich(number: ticket.number, item: filling)
outputs.call(number: ticket.number, sandwich: sandwich)
```

With one ticket on the rail, the cook gets it right every time. With two, the first buzzer can go off first and the sandwich can still be wrong.

```swift
@Invariant var rightSandwich: Bool {
    counter.isEmpty || buzzers.contains { buzzer in
        buzzer.number == counter[0].number &&
        buzzer.number == counter[0].sandwich.number &&
        buzzer.item == counter[0].sandwich.item
    }
}
```

```swift
let bad = try await #check(MixedDeli.self,
                           claims: \.rightSandwich, failing: \.rightSandwich)
```

```text
MixedDeli violated rightSandwich.
...
Reached
  Distinct states: 2141
  Transitions: 2832
  Depth: 7
```

The [checker’s trace](Reports/02/mixed.txt) starts with an empty deli. Six steps later, the cashier has a problem.

```mermaid
sequenceDiagram
    participant T as Till
    participant Q as Kitchen inbox
    participant K as Cook
    T->>Q: 1 · You pay for a BLT and get buzzer 1
    T->>Q: 2 · I pay for a grilled cheese and get buzzer 2
    Q->>K: 3 · Print ticket 1 · BLT
    Q->>K: 4 · Print ticket 2 · Grilled cheese
    K->>K: 5 · Read the number from ticket 1 and the filling from ticket 2
    K-->>T: 6 · Call buzzer 1 for a grilled cheese
```

```text
First waiting  1  blt
Buzzer called  1
Sandwich       1  grilledCheese
```

There’s our [opening lunch](Reports/02/replay.txt). All three numbers agree. Now compare the two [replays](Sources/02/Check.swift). The first cook made my BLT before yours. The second called you first and handed you a grilled cheese.

We can [fix both mistakes](Sources/02/Deli.swift) by reading the number and the filling from a single ticket, the oldest one.

```swift
let ticket = tickets[0]
tickets.remove(at: 0)
let sandwich = Sandwich(number: ticket.number, item: ticket.item)
outputs.call(number: ticket.number, sandwich: sandwich)
```

## Will I get my sandwich?

Suppose the cook never makes a sandwich. Both our safety checks start with `counter.isEmpty ||`. They’d pass all day.

Remember the line that never emptied? You left with your sandwich and there were still five people waiting. Here’s what we asked for then.

```swift
@AlwaysEventually var lineEmpties: Bool { waiting == 0 }
```

This time we can follow your buzzer. The cashier can only give out the first one on the rack. Let’s check that nobody’s still waiting with that number.

```swift
@Invariant var nextBuzzerIsFree: Bool {
    rack.isEmpty || !buzzers.contains { buzzer in buzzer.number == rack[0] }
}
```

Now take the customer’s promise from Chapter 1 and change just the fact inside the braces. I don’t need to see an empty deli. I want to see my buzzer back on the rack.

```swift
@AlwaysEventually var buzzer1Returns: Bool { rack.contains(1) }
```

I come back for seconds. This time I’m the sixth customer and I get number 1. It was on the rack when the shop opened. It was back there when you got your BLT. Does either of those count for me?

No. The *always* in `@AlwaysEventually` lets me pick the moment just after I paid. From there, number 1 has to come back again. The only way it gets there is for the cashier to hand me my sandwich.

We [check the same thing for each buzzer](Sources/02/Deli.swift). All five have to come back. They never have to be on the rack together.

One more question before we run the check. Can we actually have a BLT and a grilled cheese waiting together? Our sixteen perfect lunches managed to miss that case.

```swift
@Reachable var bothWaiting: Bool {
    buzzers.count >= 2 && buzzers[0].item == .blt && buzzers[1].item == .grilledCheese
}
```

Leave out `claims:` and SwiftTLA checks every promise on the [whole deli](Sources/02/Deli.swift), including the linked kitchen.[^check]

```swift
let report = try await #check(Deli.self)
```

```text
Deli held: every checked claim holds.

Checked
  Claims: NoQueueOverfill held, NoUnacceptedMessage held, bothWaiting reached, buzzer1Returns held, buzzer2Returns held, buzzer3Returns held, buzzer4Returns held, buzzer5Returns held, firstInFirstOut held, nextBuzzerIsFree held, rightSandwich held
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

`bothWaiting reached` gives us one morning when our orders overlap. For every fair run, the [report](Reports/02/deli.txt) gives us something stronger. You get called in order. The sandwich has your number and your filling. And your buzzer makes it back to the rack.

There’s a condition on that last promise. Look at `Fairness`. Your order has to reach the kitchen, the cook has to serve it, the reply has to reach the counter and the cashier has to hand it over. For each of those four jobs, the checker assumes that if it stays possible, someone eventually does it. Nobody else has to come in and order lunch to get yours moving.

## Where did 338,805 states come from?

We’ve got two employees and five buzzers. How much trouble can they get into?

Four choices for each of five people already give us **1,024 possible lunches**. Pick just one. Say we all ordered BLTs.

Where’s mine? The message might still be on its way to the kitchen. My ticket might be waiting by the grill. The cook might have made my sandwich and sent word back. Or it might be on the counter. Even if you know what everybody ordered, you still have to know how far each order has got.

When all five of us are waiting, there are [56 ways to divide our orders](Sources/02/LunchTests.swift) among those four places. Any one of the five buzzers could be first in line. Multiply 1,024 lunches by 56 positions and five possible starting buzzers. That’s 286,720 states before we’ve even counted the quiet moments.

<details>
<summary>Where did 56 come from?</summary>

Say two orders are in the inbox and one ticket is by the grill. That leaves two sandwiches already made. Either both are on their way back, one is on the counter, or both are on the counter. Three possibilities. Try every count for the inbox and the grill and add them up.

```swift
var positions = 0
for inbox in 0...waiting {
    for grill in 0...(waiting - inbox) {
        let made = waiting - inbox - grill
        positions += made + 1
    }
}
```

FIFO fixes *which* sandwiches are where. The oldest orders have travelled furthest. [Count all six line lengths](Reports/02/counts.txt) and you get the checker’s 338,805 states.

</details>

## Customer six

Yesterday the sign told us how many sandwiches we’d served since opening time. Today, after five pickups, we can have all five buzzers back on the rack in their original order. No tickets by the grill, no messages in flight, no sandwiches on the counter. After ten pickups we can be in exactly the same state.

Once SwiftTLA has explored a state, it knows where every next move leads. It can finish checking a deli that stays open forever. The five-order limit matters. We’ve checked any number of customers over time, with at most five waiting at once.

Let’s see what the cashier actually hands out. The [live test](Sources/02/LunchTests.swift) starts with five buzzers. It checks each one out when somebody pays and puts it back when the matching sandwich comes out. We sent 150 orders through the two actors in groups of five. Here are the first few orders and the final tally from [that run](Reports/02/rush.txt).

```text
Buzzer 1  blt
Sandwich 1  blt
...
Buzzer 5  hotDog
Sandwich 5  hotDog
Buzzer 1  grilledCheese
Buzzer 2  reuben
Sandwich 1  grilledCheese
...
Orders: 150
Sandwiches: 150
Waiting: 0
```

You handed back buzzer 1 and got your BLT. I came back for seconds and took that same buzzer. This time, when number 1 went off for a grilled cheese, it was mine.

[Chapter 3 · Sorry, We’re Out of Reubens](03%20-%20Sorry%2C%20We%E2%80%99re%20Out%20of%20Reubens.md)

[^setup]: We put [the four shared types](Sources/02/Menu.swift) in a module called `DeliMenu`. A [small compiler plugin](Sources/02/Plugin.swift) makes them visible to the [model macro](Sources/02/MenuModel.swift) in each chapter’s test target.

[^check]: The code above shows the public call. For the macOS debug build, [the test that produced this report](Sources/02/Stack.swift) runs the same native check on a dedicated thread with a 1 GiB stack.

---

[Swift files](Sources/02/) · [Checker reports and test output](Reports/02/)
