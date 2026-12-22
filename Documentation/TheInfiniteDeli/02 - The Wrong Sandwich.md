# Chapter 2 · The Wrong Sandwich

It takes longer to fry the bacon than it takes to say “BLT.”

You order one. I order a grilled cheese. You get buzzer 1 and I get buzzer 2. Just as yours goes off, you step outside to take a phone call. Mine goes off a minute later. By the time you come back, I’ve eaten half my sandwich.

Did I cut in line?

The cook made your BLT first. You can take as long as you like to come and get it.

## A hundred perfect lunches

Let’s see if we can catch the cook making mine first. We’ll give the till and the kitchen a Swift actor apiece. The cashier sends each order to the kitchen, where it joins the back of the queue. Here’s the [mistake](Sources/02/PileTill.swift).

```diff
-        grill = .cooking(ticket: tickets[0])
+        grill = .cooking(ticket: tickets[tickets.count - 1])
```

The cook always takes the newest ticket. We [ordered our two sandwiches a hundred times](Sources/02/TryThePile.swift), listened for the buzzers and picked up my grilled cheese before your BLT. Here’s [the tally](Reports/02/trials.txt).

```text
Both buzzers before the first call: 18 of 100
Called out of order: 0 of 100
Wrong sandwich at pickup: 0 of 100
```

We broke the kitchen and got a hundred perfectly good lunches. In 18 of them we were both holding buzzers before either one went off. [Another hundred lunches](Reports/02/trials-repeat.txt) gave us 21 like that. Still no failures.

Here’s the rule we wanted to test. As long as the cook is making a sandwich, the ticket on the grill has to be the oldest ticket in the queue.

```swift
@Invariant var firstInFirstOut: Bool {
    grill == .empty || grill == .cooking(ticket: tickets[0])
}
```

Run [the checker](Sources/02/VerifyCounterexamples.swift) on the model behind those actors, with the same two choices for lunch.

```swift
try await #check(PileTill.self, configuration: .init(menu: [.blt, .grilledCheese]))
```

```text
PileTill violated kitchen.firstInFirstOut.
...
Reached
  Distinct states: 73
  Transitions: 94
  Depth: 6
```

Here are the last two steps of [the trace](Reports/02/number.txt). Watch the ticket numbers.

```text
  4. deliver to kitchen.accept ... kitchen.tickets: [Ticket(number: one, item: blt)] → [Ticket(number: one, item: blt), Ticket(number: two, item: blt)]
...
  5. kitchen.prepare (Chapter02/PileTill.swift:31:5): kitchen.grill: empty → cooking(ticket: Ticket(number: two, item: blt))
```

We both ordered BLTs. The cook took my ticket while yours was still at the front of the queue. If we only checked the filling, we’d never catch me cutting in line.

## The missing minute

When the cashier hands you a buzzer, your order has made it as far as the kitchen’s **inbox**. The cook still has to take the message out and add a ticket to the queue.

Suppose we both have buzzers. Your ticket is in the queue. My order is still in the inbox. The cook is still taking the newest ticket.

**You get served first**

1. The cook starts on the only ticket in the queue, yours.
2. The kitchen takes my order out of the inbox.

**I cut in line**

1. The kitchen takes my order out of the inbox.
2. The cook starts on the newer ticket, mine.

With one ticket in the queue, both ends look the same. Seeing two buzzers in our hands tells us nothing about how many tickets the cook had to choose from. Each possible ordering of those steps is an *interleaving*. The checker tried both.

## Five buzzers

Yesterday, calling your number and handing you your sandwich happened in one step. Then you stepped outside to take that phone call.

The cashier can give you any of [five buzzers](Sources/DeliMenu/Menu.swift). There’s no buzzer 6.

```swift
@TLAShared
public enum Buzzer: Int, CaseIterable, Hashable, Sendable, FormalCollectionElement {
    case one = 1, two, three, four, five
}
```

You can place an order and you can pick it up. In between, the deli has something to tell you. Two actions, three outputs.

```swift
@Outputs
enum Counter: Hashable, Sendable {
    case buzzer(number: Buzzer)
    case ready(number: Buzzer)
    case sandwich(item: MenuItem)
}
```

There’s a space on the shelf for each buzzer. Under each number the [till](Sources/02/Till.swift) keeps track of what we promised and what’s ready for pickup.

```swift
enum Order: Hashable, Sendable {
    case empty
    case sandwich(item: MenuItem)
}

private(set) var promises: TotalMap<Buzzer, Order> = TotalMap(repeating: .empty)
private(set) var ready: TotalMap<Buzzer, Order> = TotalMap(repeating: .empty)
```

A `TotalMap` has an entry for every key. Our keys are the five cases of `Buzzer`. Before we open, both columns are empty. Here’s what the cashier sees while you’re on the phone.

| Buzzer | Promised | Ready |
|---|---|---|
| 1 | BLT | BLT |
| 2 | Grilled cheese | Empty |
| 3, 4, 5 | Empty | Empty |

We can read the rack straight off the Promised column. A buzzer is free when the promise beside it is empty. We’ll take the first free one. The cook never has to know how we picked it.

```swift
var rack: [Buzzer] {
    Buzzer.allCases.filter { promises[$0] == .empty }
}
```

## Order

The bakery van has been bringing us fresh rolls all morning. We can keep taking orders as long as there’s a buzzer on the rack.

```swift
@Linked(capacity: 5) var kitchen = Kitchen()

@Action mutating func order(@In(\Self.menu) _ item: MenuItem) throws {
    try #when(!rack.isEmpty)
    let number = rack[0]
    promises[number] = .sandwich(item: item)
    try $kitchen.send(.accept(number: number, item: item))
    outputs.buzzer(number: number)
}
```

`@In` tells the checker which [menu items](Sources/DeliMenu/Menu.swift) we can order. `@Linked` gives the kitchen its own turns to work and room for five messages in each direction. The cashier can give you your buzzer as soon as the order is in the inbox.

Here’s the kitchen’s end of that exchange. We don’t need an `@In` for the number. `Buzzer` already tells SwiftTLA which five values it can take. The kitchen keeps the only queue of tickets in the deli.

```swift
@Action mutating func accept(number: Buzzer, item: MenuItem) {
    tickets.append(Ticket(number: number, item: item))
}

@Process private static func cook() async throws {
    while true {
        try await prepare()
        try await call()
    }
}
```

We hired the cook yesterday. Today they have two jobs. Start the oldest ticket and, once the sandwich is ready, call the number on it.

```swift
@Step private mutating func prepare() throws {
    try #when(!tickets.isEmpty)
    grill = .cooking(ticket: tickets[0])
}

@Step private mutating func call() {
    switch grill {
    case .cooking(let ticket):
        tickets.remove(at: 0)
        outputs.ready(number: ticket.number, item: ticket.item)
        grill = .empty
    case .empty: break
    }
}
```

The ticket stays at the front until the cook finishes it. More orders can come in while the bacon fries. That’s why `firstInFirstOut` can compare the ticket on the grill with the one at the front of the queue.

SwiftTLA accepts a subset of Swift. Here we read `tickets[0]` and later call `remove(at: 0)`. We need the ticket to stay in the queue while we cook. Even if we wanted to take it in one step, the model compiler doesn’t yet accept `let ticket = tickets.removeFirst()`.

The two actors share [`MenuItem` and `Buzzer`](Sources/DeliMenu/Menu.swift). Sharing those types takes a [compiler plugin](Sources/MenuPlugin/Plugin.swift) and a [macro declaration](Sources/02/MenuModel.swift) in the target that uses it. The [example package](Package.swift) wires them together.

## Ready

The cook’s call tells the cashier which sandwich goes in which space. The cashier puts it there and sets off your buzzer.

```swift
@Outputs(of: \Self.$kitchen)
private mutating func receive(_ call: Call) {
    switch call {
    case .ready(let number, let item):
        ready[number] = .sandwich(item: item)
        outputs.ready(number: number)
    }
}
```

We’ve got the cook taking tickets in order. Now let’s give you my grilled cheese.

In [this kitchen](Sources/02/MixedTill.swift) the cook reads your number off the ticket on the grill and the filling off the newest ticket in the queue.

```swift
let filling = tickets[tickets.count - 1].item
tickets.remove(at: 0)
outputs.ready(number: ticket.number, item: filling)
```

The right buzzer goes off. The ticket on the grill was yours all along. Our first rule is happy.

Look back at the cashier’s two columns. Every occupied space on the shelf should match the promise beside it.

```swift
@Invariant var rightSandwich: Bool {
    Buzzer.allCases.allSatisfy { ready[$0] == .empty || ready[$0] == promises[$0] }
}
```

`claims:` picks the rule. `failing:` tells Swift Testing we expect the checker to break it.

```swift
let bad = try await #check(MixedTill.self, configuration: .init(menu: [.blt, .grilledCheese]),
                           claims: \.rightSandwich, failing: \.rightSandwich)
```

```text
MixedTill violated rightSandwich.
...
Reached
  Distinct states: 302
  Transitions: 530
  Depth: 8
```

This time it takes [seven steps](Reports/02/mixed.txt), including the trip back from the kitchen.

```mermaid
sequenceDiagram
    participant T as Till
    participant K as Kitchen inbox
    participant G as Kitchen
    T->>K: 1 · Order 1, BLT
    T->>K: 2 · Order 2, grilled cheese
    K->>G: 3 · Queue ticket 1
    K->>G: 4 · Queue ticket 2
    G->>G: 5 · Start ticket 1
    G->>G: 6 · Call 1 with the filling from ticket 2
    G-->>T: 7 · Grilled cheese for 1
```

The trace ends with the sandwich on the shelf.

```text
  7. handle self.receive ... self.ready: [...DeliMenu.Buzzer.one: Chapter02.MixedTill.Order.empty...] → [...DeliMenu.Buzzer.one: Chapter02.MixedTill.Order.sandwich(item: DeliMenu.MenuItem.grilledCheese)...]
```

There’s our opening lunch with one change. Buzzer 1 goes off, and the sandwich in space 1 is a grilled cheese. You ordered a BLT.

The fix is one line. Read both parts of the order from the same ticket.

```swift
outputs.ready(number: ticket.number, item: ticket.item)
```

## Pickup

You’re still on the phone. I pick up my sandwich by handing over number 2. The cashier looks in space 2. There’s no reason to touch space 1.

```swift
@Fair(.each) @Action mutating func pickup(_ number: Buzzer) throws {
    try #when(ready[number] != .empty)
    switch ready[number] {
    case .sandwich(let item):
        ready[number] = .empty
        promises[number] = .empty
        outputs.sandwich(item: item)
    case .empty: break
    }
}
```

Now try to collect your BLT too early, [just after you order](Sources/02/Service.swift). `step` takes exactly one turn. We’ve got the buzzer and the kitchen hasn’t touched the ticket.

```swift
try till.step(.order(item: .blt))
let before = till.snapshot
```

```swift
try till.send(.pickup(number: .one))
```

```text
noMatchingSuccessor: the machine cannot take this action now. A #when does not hold, an argument is outside its values, or a queue that the action writes to is full.
```

That’s [what Swift threw](Reports/02/refusal.txt). The test catches the error and compares the entire machine with the snapshot we took before you tried it.

```swift
#expect(till.snapshot == before)
```

The promise is still good. Once the sandwich is ready, the same call succeeds. Try it a third time and the space is empty again.

Now [run the two actors](Sources/02/Service.swift) through our opening lunch.

```swift
try await till.send(.order(item: .blt))
try await till.send(.order(item: .grilledCheese))
try await till.settle()
try await till.send(.pickup(number: .two))
let counter = try await till.model
#expect(counter.ready[.one] == .sandwich(item: .blt))
#expect(counter.rack == [.two, .three, .four, .five])
try await till.send(.pickup(number: .one))
```

`settle()` waits for the actors to finish the work they can do on their own. We still have to walk up to the counter. Each actor `send` returns `Void`. [The output handler](Reports/02/reverse.txt) heard this.

```text
buzzer(number: DeliMenu.Buzzer.one)
buzzer(number: DeliMenu.Buzzer.two)
ready(number: DeliMenu.Buzzer.one)
ready(number: DeliMenu.Buzzer.two)
sandwich(item: DeliMenu.MenuItem.grilledCheese)
sandwich(item: DeliMenu.MenuItem.blt)
```

The cook called you first. I ate first. Your BLT was still in space 1 when you came back.

In a download manager the cook works through a serial job queue. The buzzers are reusable request IDs. Finishing the work and letting the caller collect the result are two different moments. Give the ID to somebody else in between and they might get your file.

## What we owe you

Yesterday we waited for the whole line to empty. Now we can follow your buzzer. In [this version](Sources/02/PatientTill.swift) we’ve taken the `@Fair(.each)` off `pickup`. You can stay on that phone as long as you like.

```swift
var holdingOne: Bool { promises[.one] != .empty }

@LeadsTo(from: \Self.holdingOne) var lunchReady: Bool { ready[.one] != .empty }
@AlwaysEventually var buzzerOneReturns: Bool { promises[.one] == .empty }
```

Read `@LeadsTo` as “whenever this is true, that must be true now or later.” Start the clock the moment the cashier hands you number 1. Will your BLT ever be ready?

The second claim takes us back to `@AlwaysEventually`. Pick any moment. Either number 1 is on the rack already or somebody has to bring it back. Pick the moment just after you order and that somebody is you. Only `pickup` clears the promise beside your number.

Let’s [check them separately](Sources/02/VerifyCounterexamples.swift). Everybody orders BLTs.

```text
PatientTill held: every checked claim holds.

Checked
  Claims: lunchReady held
```

```text
PatientTill violated buzzerOneReturns.
...
     delivered kitchen.ready(1, "blt") → self
     in flight: none
  6. the state stays: no field changed
     in flight: none
  From state 5 on, nothing happens: the state stays as it is forever.
```

There’s [your BLT](Reports/02/prepared.txt), ready for pickup. [You never came back](Reports/02/waiting.txt).

Now put `@Fair(.each)` back on `pickup`. We’re assuming that once a customer’s sandwich is ready and stays ready, that customer eventually comes back for it. The word `each` earns its keep. Watching other people come and go tells us nothing about you.

When you hand back number 1 and the cashier gives it to me, the same promise applies to my lunch. We can write it once in [the till](Sources/02/Till.swift) and let SwiftTLA check it for each buzzer.

```swift
@Temporal func buzzerReturns(_ number: Buzzer) -> TemporalProperty {
    .alwaysEventually(promises[number] == .empty)
}
```

Each buzzer has to come back. They never have to be on the rack at the same time.

## Five buzzers, four fillings

We’ll [check the whole deli](Sources/02/VerifyBuzzers.swift) with all five buzzers. Everyone can choose between your BLT and my grilled cheese.

```swift
let report = try await #check(Till.self, configuration: .init(menu: [.blt, .grilledCheese]))
```

```text
Till held: every checked claim holds.

Checked
  Claims: NoQueueOverfill held, NoUnacceptedMessage held, allBusy reached, bothReady reached, kitchen.firstInFirstOut held, rightSandwich held, self.buzzerReturns held
  Left out: none
  Constraints: none
  Fairness: weak deliver_kitchen_outputs, weak deliver_self__send_kitchen, weak self.pickup(1), weak self.pickup(2), weak self.pickup(3), weak self.pickup(4), weak self.pickup(5), weak kitchen.prepare or call
  State limit: 1000000
...
Reached
  Distinct states: 374283
  Transitions: 1212072
  Depth: 46
```

In the [five-buzzer run](Reports/02/five.txt), `allBusy reached` gives us a moment when every buzzer is out. `bothReady reached` gives us one where our two sandwiches are waiting together. On every fair run each buzzer comes back, and every sandwich on the shelf matches its promise.

That Swift test took 3 minutes 57 seconds on an M2 Max in a release build.

Now put the Reuben and the hot dog back on the menu. Five people can order 1,024 different combinations of sandwiches. We [tried them all](Reports/02/deli.txt). Each time we took all five orders, made all five sandwiches and let everyone pick up in reverse order.

```text
Five orders, four fillings: 1024 combinations
```

That test covers every choice of lunch. Only the two-filling check covers every interleaving.

<details>
<summary>Why split the check?</summary>

Pick one of those 1,024 combinations. We still have to decide whose sandwiches are on the shelf. For the others we need the order the tickets came in, how many messages are in each inbox and whether the cook has started on the oldest ticket.

[Count those combinations](Sources/02/Count.swift) without running the checker and we get these [upper bounds](Reports/02/counts.txt).

```text
5 buzzers, 2 fillings, 374283 combinations
5 buzzers, 4 fillings, 10212805 combinations
```

The first line matches the checker’s count exactly. The second is over ten times the default limit of a million states. We haven’t checked that whole graph.

</details>

## Customer six

For the [lunch rush](Sources/02/LunchRush.swift) we put all five buzzers out and kept the full menu. We took 150 orders in groups of five. Each time, the cook called 1, 2, 3, 4, 5. The customers came up in the order 2, 5, 3, 1, 4. We checked every sandwich against the order for that buzzer.

```text
Outputs: 450
Rack: [1, 2, 3, 4, 5]
```

That’s [three outputs per customer](Reports/02/rush.txt). When the sixth customer walks in, the till can hand over buzzer 1 again. Yesterday we’d have needed a number the checker had never seen before. Today, once the kitchen is quiet and all five buzzers are back, the whole deli can be exactly where it started. SwiftTLA already knows what can happen next.

The bakery van has kept up with us all day. The corned beef is another matter.

[Chapter 3 · Sorry, We’re Out of Reubens](03%20-%20Sorry%2C%20We%E2%80%99re%20Out%20of%20Reubens.md)

---

[Swift files](Sources/02/) · [Checker reports and test output](Reports/02/) · [Shared menu](Sources/DeliMenu/Menu.swift) · [Run the examples](01%20-%20The%20Infinite%20Deli.md#run-the-examples)
