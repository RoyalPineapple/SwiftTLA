# Chapter 4 · Who’s Holding Buzzer Two?

A man stands by the window, reading his phone. His buzzer is going off in his coat pocket. His Reuben is in a bag two feet from his elbow.

In Chapter 2 we wrote `@Fair(.each)` on `pickup`. That was a promise about him: whoever’s bag is waiting comes back for it, sooner or later. We never wrote him down. Today we do.

## A customer

A [customer](Sources/04/Customer.swift) walks in wanting one thing. They also have an attention span: how many turns it takes them to notice a buzz.

```swift
@Action mutating func walkIn(wanting item: MenuItem, @In(0...1) attention turns: Int) {
    visit = .inLine
    wants = [item]
    attention = turns
}

@Action mutating func buzz() {
    visit = .buzzed
    daydream = attention
}
```

Nobody sends them “go to the window.” They go by themselves. A customer is a model with processes of their own, just like the kitchen.

```swift
@Process private static func visitTheDeli() async throws {
    try await collect()
    try await leave()
}

/// Wait for the buzz, or for the bad news. Then go to the window.
@Step private mutating func collect() throws {
    try #when(visit == .done || (visit == .buzzed && daydream == 0))
    if visit == .buzzed && !inHand.isEmpty {
        visit = .atWindow
        outputs.pickup(number: inHand[0])
    }
}

/// Somewhere else in their head, a turn at a time.
@Process private static func mind() async throws {
    while true {
        try await lookUp()
    }
}

@Step private mutating func lookUp() throws {
    try #when(visit == .buzzed && daydream > 0)
    daydream -= 1
}
```

The man with the phone is a customer with a big `attention`. He does notice in the end. A process step that stays ready gets its turn, so `lookUp` runs until `daydream` is zero, and then `collect` runs. That is the promise from Chapter 2. It used to be something we assumed. Now it follows from how a customer works.

The customer has one rule of their own.

```swift
/// Nobody walks out with a sandwich they didn't ask for.
@Invariant var gotWhatTheyAskedFor: Bool {
    ate.isSubset(of: wants)
}
```

Chapter 2 checked the bag against the slip stapled to it. This checks the sandwich against the person eating it.

## The street

The deli doesn’t know who you are. It knows buzzer numbers. So the people go somewhere else: on the [street](Sources/04/Customer.swift), which holds the deli and whoever has walked in.

```swift
@Owned private(set) var deli: Deli
@Owned private(set) var customers: [MemberID<Customer>: Customer] = [:]
/// Who is waiting to order, first come first served.
private(set) var line: [Place] = []
/// Who is standing at the counter. One at a time.
private(set) var atCounter: [MemberID<Customer>] = []
/// Who is holding which buzzer.
private(set) var holders: [Holder] = []
```

`customers` is a dictionary of copies of one model. Each person who walks in gets a copy of `Customer`, with its own state and its own processes. The app makes each id with `MemberID<Customer>()` and passes it in. A model can’t make one.

```swift
/// Someone walks in, wanting something, with some attention span.
@Action mutating func walkIn(_ id: MemberID<Customer>, @In(\Self.menu) wants: MenuItem, @In(0...1) attention: Int) throws {
    try #when(customers[id] == nil)
    customers[id] = Customer()
    customers[id]?.walkIn(wanting: wants, attention: attention)
    line.append(Place(id: id, wants: wants))
}
```

The cashier calls the next person in line when a buzzer is free. If the rack is empty, `deli.order` says no, and the person stays in line.

```swift
/// The cashier calls the next person in line, when a buzzer is free.
@Fair @Action mutating func nextPlease() throws {
    try #when(atCounter.isEmpty && !line.isEmpty)
    let next = line[0]
    try deli.order(next.wants)
    line.remove(at: 0)
    atCounter = [next.id]
    customers[next.id]?.stepUp()
}
```

`@Fair` is still here, on the cashier now. Nobody has to walk in. The cashier has to keep calling “Next!” The same goes for the clerk at the window, below.

Then the deli talks and the street listens. The buzzer goes to whoever is at the counter. The buzz goes to whoever is holding that buzzer.

```swift
case .buzzer(let number):
    if !atCounter.isEmpty {
        customers[atCounter[0]]?.handed(number)
        holders.append(Holder(number: number, id: atCounter[0]))
    }
    atCounter = []
case .ready(let number):
    let holder = holders.filter { holder in holder.number == number }
    if !holder.isEmpty {
        customers[holder[0].id]?.buzz()
    }
```

When the buzz comes, the customer goes to the window and holds up the buzzer. The street writes the number down. A clerk at the window takes the buzzers in order.

```swift
case .pickup(let number):
    atWindow.append(number)
```

```swift
/// The clerk at the window takes the next buzzer and hands over the bag.
@Fair(.strong) @Action mutating func handOver() throws {
    try #when(!atWindow.isEmpty)
    try deli.pickup(atWindow[0])
    atWindow.remove(at: 0)
}
```

Why the line at the window? Why not hand the bag over the moment the customer walks up? Because the deli can say no, and by then the customer has already walked up. A step that changes something and then says no would leave the change behind, so SwiftTLA won’t compile one. Every no comes first, before anything moves. The clerk checks, then hands over.

Notice `@Fair(.strong)`. Plain `@Fair` is a promise about someone who is ready and stays ready: sooner or later they act. The clerk is never ready for long. Whenever a customer has something to do, such as leave, the customer goes first, and the clerk waits. With plain `@Fair` the checker found a lunch where someone stands at the window forever while a second customer walks in, hears “86,” and walks out, over and over. Each time, the clerk was ready, then not ready, then ready again. Strong fairness is the promise we actually mean: a clerk who keeps getting the chance serves the next buzzer.

The deli is Chapter 3’s, with two changes. `pickup` has lost its `@Fair(.each)`, because the window clerk drives it now. And the sandwich comes out with its number, `.sandwich(number:item:)`, the number on the slip stapled to the bag. That is how the street knows whose lunch it is.

## However many walk in

A deli at lunch has no limit on how many people walk in. The checker needs one. We give it a limit on how many are inside at once.

```swift
let report = try await #check(Street.self, configuration: .init(menu: [.reuben]), copies: [\.customers: 2])
```

Every `MemberID<Customer>` that `walkIn` takes ranges over two ids. When a customer leaves, their id is free, and the next person to walk in can take it. So two ids cover every lunch with at most two people inside at once, however many come through the door over the day. [The report](Reports/04/street.txt) says so in its first line.

```text
Street held, bounded: 2 customers at once. Every checked claim holds within the bound.

Checked
  Claims: customers.gotWhatTheyAskedFor held, customers.leftHungry reached, deli.NoQueueOverfill held, deli.NoUnacceptedMessage held, deli.everyBuzzerComesBack held, deli.kitchen.NoQueueOverfill held, deli.kitchen.NoUnacceptedMessage held, deli.kitchen.everySlipIsCalled held, deli.kitchen.firstInFirstOut held, deli.kitchen.neverOversold held, deli.noBuzzerTwice held, deli.rightSandwich held
...
  Bounded: 2 customers at once
...
Reached
  Distinct states: 17162
  Transitions: 43014
  Depth: 43
```

`everyBuzzerComesBack` held. In Chapter 3 it held because we promised that people come back. Here it holds because of what people do.

The check is bounded, and the report doesn’t pretend otherwise. It says nothing about three people inside at once.

## Leaving hungry

We also asked whether anyone can walk out with nothing.

```swift
@Reachable var leftHungry: Bool {
    visit == .done && ate.isEmpty
}
```

They can. [Here is how](Reports/04/street.txt), in nineteen steps. Two people walk in and each order a Reuben. That takes both portions, and the kitchen phones the van. The first person eats and leaves. Then someone new walks in, under the same id, before the van arrives.

```text
  16. self.walkIn(id: Customer1, wants: reuben, attention: 0) (Chapter04/Customer.swift:148:5): customers[Customer1].ate: [], customers[Customer1].attention: 0, customers[Customer1].daydream: 0, customers[Customer1].inHand: [], customers[Customer1].visit: inLine, customers[Customer1].wants: [reuben], self.line: [] → [Place(id: Customer1, wants: reuben)]
```

Three steps later the kitchen says “86,” and the new customer is `done` with nothing in `ate`.

This is not a bug. The kitchen ran out, and saying so was Chapter 3’s fix. But it is worth knowing it can happen, and to whom.

Now [run a lunch hour in the app](Sources/04/Service.swift). Ten people walk in at once, each wanting a Reuben, each with a random attention span. The app plays cashier and clerk, calling `nextPlease` and `handOver` until every one of the ten has eaten or heard “86.” Here is [what happened](Reports/04/lunch.txt).

```text
Ten customers: 10 ate a Reuben, 0 heard "86"
```

The app picked the attention spans at random. The checker tried both. In this lunch the van always got there in time. The checker found the lunch where it didn’t.

---

[Swift files](Sources/04/) · [Checker reports and test output](Reports/04/) · [Run the examples](01%20-%20The%20Infinite%20Deli.md#run-the-examples)
