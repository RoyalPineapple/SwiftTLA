# Chapter 3 · Sorry, We’re Out of Reubens

Your buzzer goes off. You trade it for a Reuben and I step up to the till.

“Any Reubens left?”

The cashier checks. “Four.”

I order one. The cashier hands me the buzzer you just brought back. I’ve got number 1. The four people beside me have 2, 3, 4 and 5. All five of us are waiting for a Reuben.

## Five of each

The bakery van brings us fresh rolls throughout the day. We’ve arranged for the driver to bring the fillings too. Each delivery tops us up to five portions apiece of corned beef, bacon, cheese and hot dogs. We’ve got plenty of bread. A BLT won’t use up anything we need for a Reuben.

The [kitchen](Sources/03/Till.swift) is exactly as we left it. The cook takes the oldest ticket, makes the sandwich and calls the number. We’ll add a stock book to [yesterday’s till](Sources/02/Till.swift).

```swift
let portions: Int
private(set) var made: TotalMap<MenuItem, Int> = TotalMap(repeating: 0)

func onHand(_ item: MenuItem) -> Int { portions - made[item] }
```

`portions` is five today. Each time the cashier hears from the kitchen, we count one more sandwich made since the last delivery.

```swift
@Outputs(of: \Self.$kitchen)
private mutating func receive(_ call: Call) {
    switch call {
    case .ready(let number, let item):
        made[item] += 1
        ready[number] = .sandwich(item: item)
        outputs.ready(number: number)
    }
}
```

That’s how the cashier got four. The kitchen has called one Reuben. It makes no difference to the corned beef whether you pick it up now or an hour from now.

Here’s the [first attempt](Sources/03/UnreservedTill.swift) at taking an order.

```swift
@Action mutating func order(@In(\Self.menu) _ item: MenuItem) throws {
    try #when(!rack.isEmpty)
    if onHand(item) > 0 {
        let number = rack[0]
        promises[number] = .sandwich(item: item)
        try $kitchen.send(.accept(number: number, item: item))
        outputs.buzzer(number: number)
    } else {
        outputs.soldOut(item: item)
    }
}
```

## The sixth Reuben

Look at the cashier’s two columns again. Here they are just before you come to collect your lunch.

| Buzzer | Promised | Ready |
|---|---|---|
| 1 | Reuben | Reuben |
| 2 | Reuben | Empty |
| 3 | Reuben | Empty |
| 4 | Reuben | Empty |
| 5 | Reuben | Empty |

The first portion is in your sandwich. The other four are spoken for. We already have everything we need to count reservations.

```swift
func reserved(_ item: MenuItem) -> Int {
    (1...buzzerCount).filter { number in
        promises[number] == .sandwich(item: item) && ready[number] == .empty
    }.count
}
```

An order counts from the moment the cashier makes the promise until the kitchen’s call reaches the till. Even if the cook has already made your sandwich and the message is still on its way, that portion is reserved.

We should always have enough corned beef to cover those reservations.

```swift
@Invariant var enoughReubens: Bool { reserved(.reuben) <= onHand(.reuben) }
```

Give [the checker](Sources/03/Checks.swift) all five buzzers, the full menu and five portions of each filling.

```swift
let report = try await #check(UnreservedTill.self, configuration: .init(buzzerCount: 5, menu: Set(MenuItem.allCases), portions: 5),
                              claims: \.enoughReubens, failing: \.enoughReubens)
```

```text
UnreservedTill violated enoughReubens.
...
Reached
  Distinct states: 69956
  Transitions: 134891
  Depth: 12
```

The [trace](Reports/03/before.txt) starts with five orders for Reubens. The kitchen takes one message out of its inbox. The cook makes your Reuben and calls 1. At step 10 you pick it up. At step 11 I place my order.

| At the till | On hand | Reserved | Available |
|---|---:|---:|---:|
| Five orders in | 5 | 5 | 0 |
| Your buzzer goes off | 4 | 4 | 0 |
| You pick up your Reuben | 4 | 4 | 0 |
| The cashier takes my money | 4 | 5 | −1 |

At the moment the rule breaks, **the kitchen’s ticket queue is empty**. The four orders ahead of mine are still in the inbox. The cashier owes those people lunch just the same.

## You brought back a buzzer

Remember the 150 rolls? To find out how many sandwiches we could still sell, we subtracted the number of people waiting. Now we have to subtract the people waiting *for the cook to make a Reuben*. If the other four people ordered BLTs, all four remaining Reubens would be for sale.

```swift
func available(_ item: MenuItem) -> Int { onHand(item) - reserved(item) }
```

One line changes in `order`.

```diff
-        if onHand(item) > 0 {
+        if available(item) > 0 {
```

The cashier checks availability and makes the promise in one action. That makes the sale *atomic*. A second order can’t slip in between.

A download manager has the same problem with a disk quota. Two downloads can each fit in the free space you measured this morning. If the first one has already reserved that space, the second has to wait.

When the kitchen calls, `onHand` and `reserved` both go down by one. At pickup neither changes. You brought back a buzzer. You didn’t bring back a Reuben.

## The van pulls up

The driver looks at the stock book. We’ve made one Reuben. The driver leaves us one portion of corned beef.

```swift
@Fair @Action mutating func delivery() throws {
    try #when(menu.contains { item in made[item] > 0 })
    made = TotalMap(repeating: 0)
}
```

We start a fresh count of sandwiches made. All four promises are still there. Five portions on hand, four reserved. There’s exactly one Reuben for sale.

The customer still has two actions, `order` and `pickup`. The driver gets `delivery`. The `@Fair` is our assumption about the bakery. If a delivery stays possible, eventually the van comes. It can come while people are waiting.

Take the instant when I step up to the till and [try three endings](Sources/03/Service.swift). In each one the same four messages are waiting in the kitchen’s inbox. Here’s what the [three runs](Reports/03/service.txt) give us.

| I ask for | Van arrived | Answer | Buzzers called next |
|---|---|---|---|
| Reuben | No | Sold out | 2, 3, 4, 5 |
| BLT | No | Buzzer 1 | 2, 3, 4, 5, 1 |
| Reuben | Yes | Buzzer 1 | 2, 3, 4, 5, 1 |

In the last two runs I get the smallest number and the last sandwich off the grill. I can still be the first to pick mine up.

## The hot dog

The cashier counts what the cook says came off the grill. If I order a BLT and the cook gives me a hot dog, the stock book will be wrong too.

Let’s [make the cook do it](Sources/03/HotDogTill.swift).

```diff
-            outputs.ready(number: ticket.number, item: ticket.item)
+            outputs.ready(number: ticket.number, item: .hotDog)
```

Run [yesterday’s rule](Sources/03/Checks.swift) again.

```text
HotDogTill violated rightSandwich.
...
Reached
  Distinct states: 825
  Transitions: 1024
  Depth: 6
...
     delivered kitchen.ready(1, "hotDog") → self
```

In the [fifth step](Reports/03/hotDog.txt) the cashier gets a call for buzzer 1. The BLT is still in `promises`. The hot dog is in `ready`. We’ve charged the hot dog against stock and released the reservation for the BLT.

## Sorry, we’re out of everything

Put the BLT back. The rule we wrote for Reubens works for the rest of the menu too.

```swift
@Invariant var neverOversell: Bool {
    menu.allSatisfy { item in reserved(item) <= onHand(item) }
}
```

There are two kinds of *every* here. `allSatisfy` checks every sandwich on the menu in the state we’re looking at. `@Invariant` checks that expression in every state the deli can reach.

We’ve kept the promise to each person holding a buzzer. Here’s number 1 again alongside the promise about the van.

```swift
@AlwaysEventually var buzzer1Returns: Bool { promises[1] == .empty }

@AlwaysEventually var restocked: Bool {
    menu.allSatisfy { item in made[item] == 0 }
}
```

Now [change the till](Sources/03/RefusingTill.swift) so it only takes an order when we have *more* than five portions for sale.

```diff
-        if available(item) > 0 {
+        if available(item) > portions {
```

No overselling. No wrong sandwiches. All five buzzers on the rack. The stock book says we’re full. We can keep every one of those promises by turning away every customer.

The promise “everyone who orders eventually gets lunch” is true here because nobody ever orders successfully. That’s *vacuity*. The condition that would put the promise to the test never occurs.

In Chapter 1 we asked whether the deli *could* serve everyone. We need that question back. Is there even one way to use the whole delivery?

```swift
@Reachable var soldEverything: Bool {
    menu.allSatisfy { item in onHand(item) == 0 }
}
```

Here’s the [report for the till that refuses every order](Reports/03/refused.txt).

```text
RefusingTill held: every checked claim holds.

Checked
  Claims: NoQueueOverfill held, NoUnacceptedMessage held, buzzer1Returns held, buzzer2Returns held, buzzer3Returns held, buzzer4Returns held, buzzer5Returns held, kitchen.firstInFirstOut held, neverOversell held, restocked held, rightSandwich held, soldEverything not reached
...
Reached
  Distinct states: 1
  Transitions: 4
  Depth: 1
```

Read the end of the `Claims` line. **`soldEverything not reached`**. One state. Four ways to say no.

SwiftTLA reports reachability separately. A test that only looks for `.held` will pass. We’ll ask Swift Testing to fail if any goal went unreached.

## Keep the doors open

Put `> 0` back. We [sent the actors](Sources/03/Service.swift) six orders for each sandwich and held the van until they were done.

```text
blt collected: 5
grilledCheese collected: 5
reuben collected: 5
hotDog collected: 5
soldOut(item: DeliMenu.MenuItem.blt)
soldOut(item: DeliMenu.MenuItem.grilledCheese)
soldOut(item: DeliMenu.MenuItem.reuben)
soldOut(item: DeliMenu.MenuItem.hotDog)
After delivery
buzzer(number: 1)
ready(number: 1)
sandwich(item: DeliMenu.MenuItem.reuben)
```

That’s [twenty lunches and the start of the next delivery](Reports/03/menu.txt). We also [tested each filling](Sources/03/StockTests.swift) with every possible count of sandwiches made, sandwiches collected and orders still waiting for the cook.

```text
Stock combinations: 224
All five buzzers out: 24
Retested after delivery: 180
```

In those [224 cases](Reports/03/stock.txt) we chose when to order and when to collect. The checker has to consider every order of events. Even with nobody in the shop, the stock book alone can show six different balances for each of four fillings. That’s 1,296 ways to have an empty shop.

For [the combined check](Sources/03/CheckAllOrders.swift) we’ll use three buzzers and **one portion of each filling per delivery**. We keep both actors, all four sandwiches and as many deliveries as we need.

```swift
let report = try await #check(Till.self, configuration: .init(buzzerCount: 3, menu: Set(MenuItem.allCases), portions: 1))
#expect(report.outcome == .held)
#expect(!report.claims.values.contains(.notReached))
```

```text
Till held: every checked claim holds.

Checked
  Claims: NoQueueOverfill held, NoUnacceptedMessage held, buzzer1Returns held, buzzer2Returns held, buzzer3Returns held, buzzer4Returns held, buzzer5Returns held, kitchen.firstInFirstOut held, neverOversell held, restocked held, rightSandwich held, soldEverything reached
  Left out: none
  Constraints: none
  Fairness: weak deliver_kitchen_outputs, weak deliver_self__send_kitchen, weak self.delivery, weak self.pickup(1), weak self.pickup(2), weak self.pickup(3), weak self.pickup(4), weak self.pickup(5), weak kitchen.prepare or call
  State limit: 1000000
...
Reached
  Distinct states: 29008
  Transitions: 118683
  Depth: 41
```

`soldEverything reached` gives us one way to sell out. The [full report](Reports/03/combined.txt) says we never sell a portion twice and every ready sandwich matches the order. On every fair run the stock gets replenished and each buzzer comes back. The Swift test took 82 seconds on an M2 Max in a debug build. Those results cover the smaller shop. The model still declares five buzzer checks. Numbers 4 and 5 pass trivially because we never issue them in this run.

## The infinite deli

Back in the shop with all five buzzers, we’ve made five Reubens. All five are waiting on the shelf. The van pulls up and tops us up to five portions again.

Take a snapshot.

```swift
let busy = till.snapshot
```

Number 2 comes to collect. Someone else orders a Reuben, gets buzzer 2 and waits for it to go off. The van replaces the portion we used. [Do the same](Sources/03/BusyShift.swift) for 5, 3, 1 and 4.

```text
Pickup   Ready before   After pickup   After new order   After delivery
2        5              4              5                 5
5        5              4              5                 5
3        5              4              5                 5
1        5              4              5                 5
4        5              4              5                 5
```

```swift
#expect(till.snapshot == busy)
```

After [five pickups](Reports/03/busy.txt) the till, the kitchen, the stock book, the messages in flight and every space on the shelf are exactly as we found them. Five different people are holding the buzzers.

We can repeat those five rounds forever. The line never empties. Everyone in it gets a Reuben.

“Sorry, we’re out of Reubens” is a perfectly good answer to “Can I have a Reuben?”

It’s a lousy answer to “Where’s the Reuben I paid for?”

---

[Swift files](Sources/03/) · [Checker reports and test output](Reports/03/) · [Run the examples](01%20-%20The%20Infinite%20Deli.md#run-the-examples)
