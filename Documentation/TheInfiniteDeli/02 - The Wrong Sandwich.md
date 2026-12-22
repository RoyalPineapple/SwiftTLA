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
Both buzzers before the first call: 19 of 100
Called out of order: 0 of 100
Wrong sandwich at pickup: 0 of 100
```

We broke the kitchen and got a hundred perfectly good lunches. In nineteen of them we were both holding buzzers before either one went off. [Another hundred lunches](Reports/02/trials-repeat.txt) gave us twelve like that. Still no failures.

Here’s the rule we wanted to test. As long as the cook is making a sandwich, the ticket on the grill has to be the oldest ticket in the queue.

```swift
@Invariant var firstInFirstOut: Bool {
    grill == .empty || grill == .cooking(ticket: tickets[0])
}
```

Run [the checker](Sources/02/Counterexamples.swift) on the model behind those actors, with the same two choices for lunch.

```swift
try await #check(PileTill.self, configuration: .init(buzzerCount: 5, menu: [.blt, .grilledCheese]))
```

```text
PileTill violated kitchen.firstInFirstOut.
...
Reached
  Distinct states: 73
  Transitions: 94
  Depth: 6
...
  5. kitchen.prepare (Chapter02/PileTill.swift:31:5): kitchen.grill: empty → cooking(ticket: Ticket(number: 2, item: blt))
```

Five steps. We each placed an order. The kitchen accepted both tickets. The cook put mine on the grill.

Look at what [SwiftTLA ordered for us](Reports/02/number.txt). Two BLTs. If we only checked the filling, we’d never catch me cutting in line.

## Replay it on the actor

I couldn’t get the bug to happen in a hundred runs. Now I can make it happen on the next one.

We saved the report as `bad`. It has the five steps that put ticket 2 on the grill. Give it a fresh pair of actors and it will take those steps in order. Here’s the rest of [the test](Sources/02/Counterexamples.swift).

```swift
let replay = try await bad.replay(on: PileTill.Machine.Actor.self,
                                  configuration: .init(buzzerCount: 5, menu: [.blt, .grilledCheese]))
let value = try bad.replay(on: PileTill.Machine.self,
                           configuration: .init(buzzerCount: 5, menu: [.blt, .grilledCheese]))
#expect(replay.snapshot == value.snapshot)
```

The actor replay and the value machine end in the same state, right down to the messages in flight. They run the same Swift steps the checker explored. The machine you check is the machine you run.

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

You can place an order and you can pick it up. In between, the deli has something to tell you. Two actions, three outputs.

```swift
@Outputs
enum Counter: Hashable, Sendable {
    case buzzer(number: Int)
    case ready(number: Int)
    case sandwich(item: MenuItem)
}
```

The cashier has five buzzers and five spaces on a shelf. Under each number the [till](Sources/02/Till.swift) keeps track of what we promised and what’s ready for pickup.

```swift
enum Slot: Hashable, Sendable {
    case empty
    case sandwich(item: MenuItem)
}

private(set) var promises: TotalMap<Int, Slot> = TotalMap(keys: 1...5, repeating: .empty)
private(set) var ready: TotalMap<Int, Slot> = TotalMap(keys: 1...5, repeating: .empty)
```

A `TotalMap` has an entry for every key. An empty space is a perfectly ordinary value. Here’s what the cashier sees while you’re on the phone.

| Buzzer | Promised | Ready |
|---|---|---|
| 1 | BLT | BLT |
| 2 | Grilled cheese | Empty |
| 3, 4, 5 | Empty | Empty |

We can read the rack straight off the Promised column. A buzzer is free when the promise beside it is empty. We’ll take the first free one. The cook never has to know how we picked it.

```swift
var rack: [Int] {
    (1...buzzerCount).filter { number in promises[number] == .empty }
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

Here’s the kitchen’s end of that exchange. This is the only place in the deli where we keep a line.

```swift
@Action mutating func accept(@In(1...5) number: Int, item: MenuItem) {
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

The two actors share [one menu](Sources/DeliMenu/Menu.swift). Sharing that enum takes a [compiler plugin](Sources/MenuPlugin/Plugin.swift) and a [macro declaration](Sources/02/MenuModel.swift) in the target that uses it. The [example package](Package.swift) wires them together.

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
    (1...5).allSatisfy { number in ready[number] == .empty || ready[number] == promises[number] }
}
```

This time we select that one rule with `claims:` and tell Swift Testing we expect it to break with `failing:`.

```swift
let bad = try await #check(MixedTill.self, configuration: .init(buzzerCount: 5, menu: [.blt, .grilledCheese]),
                           claims: \.rightSandwich, failing: \.rightSandwich)
```

```text
MixedTill violated rightSandwich.
...
Reached
  Distinct states: 302
  Transitions: 530
  Depth: 8
...
     delivered kitchen.ready(1, "grilledCheese") → self
```

[Seven steps](Reports/02/mixed.txt), including the trip back from the kitchen. The BLT was promised to number 1. There’s a grilled cheese in space 1. Nobody’s picked anything up yet.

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

The fix is one line. Read both parts of the order from the same ticket.

```swift
outputs.ready(number: ticket.number, item: ticket.item)
```

## Pickup

You’re still on the phone. I pick up my sandwich by handing over number 2. The cashier looks in space 2. There’s no reason to touch space 1.

```swift
@Fair(.each) @Action mutating func pickup(@In(1...5) _ number: Int) throws {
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
try till.send(.pickup(number: 1))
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
try await till.send(.pickup(number: 2))
let counter = try await till.model
#expect(counter.ready[1] == .sandwich(item: .blt))
#expect(counter.rack == [2, 3, 4, 5])
try await till.send(.pickup(number: 1))
```

`settle()` waits for the actors to finish the work they can do on their own. We still have to walk up to the counter. Each actor `send` returns `Void`. [The output handler](Reports/02/reverse.txt) heard this.

```text
buzzer(number: 1)
ready(number: 1)
buzzer(number: 2)
ready(number: 2)
sandwich(item: DeliMenu.MenuItem.grilledCheese)
sandwich(item: DeliMenu.MenuItem.blt)
```

The cook called you first. I ate first. Your BLT was still in space 1 when you came back.

In a download manager the cook works through a serial job queue. The buzzers are reusable request IDs. Finishing the work and letting the caller collect the result are two different moments. Give the ID to somebody else in between and they might get your file.

## What we owe you

Yesterday we waited for the whole line to empty. Now we can follow your buzzer. In [this version](Sources/02/PatientTill.swift) we’ve taken the `@Fair(.each)` off `pickup`. You can stay on that phone as long as you like.

```swift
var holdingOne: Bool { promises[1] != .empty }

@LeadsTo(from: \Self.holdingOne) var lunchReady: Bool { ready[1] != .empty }
@LeadsTo(from: \Self.holdingOne) var buzzer1Returns: Bool { promises[1] == .empty }
```

Read `@LeadsTo` as “whenever this is true, that must be true now or later.” Start the clock the moment the cashier hands you number 1. The first claim says your sandwich will be ready. The second says you’ll collect it. Only `pickup` can clear that promise.

When you hand back number 1 and the cashier gives it to me, both questions come up again, this time about my lunch. Let’s [check them separately](Sources/02/Counterexamples.swift). We’ll keep three buzzers and have everyone order BLTs. We already know how to catch a wrong filling. This time we want to know who has to do what for you to eat.

```text
PatientTill held: every checked claim holds.

Checked
  Claims: lunchReady held
```

```text
PatientTill violated buzzer1Returns.
...
     delivered kitchen.ready(1, "blt") → self
     in flight: none
  6. the state stays: no field changed
     in flight: none
  From state 5 on, nothing happens: the state stays as it is forever.
```

There’s [your BLT](Reports/02/prepared.txt), ready for pickup. [You never came back](Reports/02/waiting.txt).

Now put `@Fair(.each)` back on `pickup`. We’re assuming that once a customer’s sandwich is ready and stays ready, that customer eventually comes back for it. The word `each` earns its keep. Watching other people come and go tells us nothing about you.

For the check on all five buzzers we can write the second claim more briefly.

```swift
@AlwaysEventually var buzzer1Returns: Bool { promises[1] == .empty }
```

Pick any moment. Either number 1 is free already or someone is holding it. In the second case we’ve got exactly the promise we wrote with `@LeadsTo`. The [full model](Sources/02/Till.swift) spells it out for each number. SwiftTLA currently requires separate properties for a model with a linked kitchen.

## Five buzzers, four fillings

We’ll [check the whole deli](Sources/02/Check.swift) twice. First we’ll keep all five buzzers and let everyone choose between your BLT and my grilled cheese. Then we’ll put two buzzers on the charger and offer all four sandwiches. Each check explores every way to take orders, make sandwiches and collect them within those limits.

```swift
let report = try await #check(Till.self, configuration: .init(buzzerCount: 5, menu: [.blt, .grilledCheese]))
```

```text
Till held: every checked claim holds.

Checked
  Claims: NoQueueOverfill held, NoUnacceptedMessage held, allBusy reached, bothReady reached, buzzer1Returns held, buzzer2Returns held, buzzer3Returns held, buzzer4Returns held, buzzer5Returns held, kitchen.firstInFirstOut held, rightSandwich held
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

That Swift test took 14 minutes 36 seconds on an M2 Max in a debug build. With [all four fillings and three buzzers](Reports/02/deli.txt) we get this.

```text
Till held: every checked claim holds.
...
Reached
  Distinct states: 11789
  Transitions: 30544
  Depth: 26
```

The smaller test took 24 seconds on the same machine.

<details>
<summary>Why split the check?</summary>

With five buzzers out, four choices apiece give us 1,024 possible orders for the group. Pick one. We still have to decide whose sandwiches are on the shelf. For the others we need the order the tickets came in, how many messages are in each inbox and whether the cook has started on the oldest ticket.

[Count those combinations](Sources/02/Count.swift) without running the checker and we get these [upper bounds](Reports/02/counts.txt).

```text
3 buzzers, 4 fillings, 11789 combinations
5 buzzers, 2 fillings, 374283 combinations
5 buzzers, 4 fillings, 10212805 combinations
```

The first two match the checker’s counts exactly. The last line exceeds the checker’s default limit of a million states. We counted the combinations in Swift and left that exhaustive check out.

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
