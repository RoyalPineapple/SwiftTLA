# Chapter 3 · Sorry, We’re Out of Reubens

The cook calls number 1. You pick up your Reuben, and I step up to the till.

“Any Reubens left?”

The cashier checks. “Four.”

I pay and get number 1. The four people beside me are holding receipts 2, 3, 4 and 5. All five of us are waiting for a Reuben.

## Five of each

We opened this morning with enough to make five Reubens, five BLTs, five grilled cheeses and five hot dogs. We’ll count whole portions for each [menu item](Sources/03/Menu.swift), so making a BLT won’t use up anything we need for a Reuben.

```swift
private(set) var onHand: [MenuItem: Int] = [
    .reuben: 5, .blt: 5, .grilledCheese: 5, .hotDog: 5
]
```

The till reads `onHand` when I order. The kitchen takes one off when the cook makes a sandwich. They’re looking at the same count.

In Chapter 2 we followed tickets from the till to the kitchen. This time we’ll follow the stock. The till calls `pay` and the kitchen calls `prepare` on [one shared model](Sources/03/Before.swift). Between any two orders, SwiftTLA can let the cook make one sandwich, catch up completely or leave every ticket on the rail.

## Can I have a Reuben?

The till keeps a count of payments for each sandwich in `paid`. Before it takes my money, it checks whether there’s a ticket number free and a portion left.

```swift
@Action mutating func pay(_ item: MenuItem) throws {
    try #when(tickets.count < 5)
    if onHand[item]! > 0 {
        paid[item] = paid[item]! + 1
        lastNumber = lastNumber % 5 + 1
        let receipt = Receipt(number: lastNumber, item: item)
        receipts.append(receipt)
        tickets.append(Ticket(number: lastNumber, item: item))
        outputs.receipt(value: receipt)
    } else {
        outputs.soldOut(item: item)
    }
}
```

When all five numbers are in use, `#when` prevents the sale from starting. Once a number is free, the till can answer. A sale prints a receipt and sends a ticket to the kitchen. A refusal does neither.

## Number 1, please

The cook takes the oldest ticket, uses one portion and hands over the sandwich.

```swift
@Fair @Action mutating func prepare() throws {
    try #when(!tickets.isEmpty)
    let ticket = tickets[0]
    try #when(onHand[ticket.item]! > 0)
    onHand[ticket.item] = onHand[ticket.item]! - 1
    tickets.remove(at: 0)
    let lunch = Sandwich(number: ticket.number, item: ticket.item)
    outputs.served(sandwich: lunch)
    if receipts[0].number == lunch.number && receipts[0].item == lunch.item {
        receipts.remove(at: 0)
    } else {
        unclaimed.append(lunch)
    }
}
```

The receipt stays open until the number **and** the sandwich match. If the kitchen hands over the wrong lunch, it sits unclaimed. We’ll check for that just as we did yesterday.

There’s a new reason the cook might have to stop. Look at the second `#when`. What would it take to have a ticket for a sandwich we can’t make?

## Six receipts

We started with five portions. Let’s ask SwiftTLA whether the till can ever take payment for a sixth Reuben.

```swift
@Invariant var enoughReubens: Bool { paid[.reuben]! <= 5 }
```

```swift
let report = try await #check(UnreservedDeli.self, claims: \.enoughReubens, failing: \.enoughReubens)
```

`failing:` tells the test we expect SwiftTLA to find a way to break that promise. Here’s what the [test](Sources/03/Checks.swift) found.

```text
UnreservedDeli violated enoughReubens.

Checked
  Claims: enoughReubens violated
  Left out: everyoneEats, neverOversell, rightSandwich
  Constraints: none
  Fairness: weak prepare
  State limit: 1000000

Reached
  Distinct states: 10654
  Transitions: 19117
  Depth: 8
```

The [trace](Reports/03/before.txt) starts at opening time. Here are the seven moves that follow, with the changes to the dictionaries and queues omitted.

```text
1. pay(item: reuben)
2. pay(item: reuben)
3. pay(item: reuben)
4. pay(item: reuben)
5. pay(item: reuben)
6. prepare
7. pay(item: reuben)
```

The first five orders fill the rail. The cook makes your Reuben. That frees up number 1, so I can order now.

```mermaid
sequenceDiagram
    participant T as Till
    participant I as Inventory
    participant K as Kitchen
    T->>I: Check stock for each of five orders
    Note over I: 5 on hand
    K->>I: Make number 1
    Note over I: 4 on hand
    T->>I: Any Reubens left?
    I-->>T: 4 on hand
    Note over T: Sell number 1 again
```

The cashier counted correctly. So did the cook. **Who are those four portions for?**

Let’s [run those seven steps](Sources/03/Service.swift) and let the cook keep going. Watch the [last receipt](Reports/03/stuck.txt). The three columns on the right count portions **on hand**, payments **taken** and people **waiting**.

```text
Receipt 1  reuben   5   1   1
Receipt 2  reuben   5   2   2
Receipt 3  reuben   5   3   3
Receipt 4  reuben   5   4   4
Receipt 5  reuben   5   5   5
Served  1  reuben   4   5   4
Receipt 1  reuben   4   6   5
Served  2  reuben   3   6   4
Served  3  reuben   2   6   3
Served  4  reuben   1   6   2
Served  5  reuben   0   6   1
Kitchen can prepare the next ticket: false
```

That last receipt is mine. You can give the kitchen all afternoon. It can’t make my sandwich.

## Put one aside for me

Go back to the moment you paid. How many Reubens were on hand? Five. How many could the cashier still sell? Four.

Call the portions we owe people `reserved`. Subtract them from what’s on the shelf to get the number we can still sell.

```swift
private(set) var reserved: [MenuItem: Int] = [
    .reuben: 0, .blt: 0, .grilledCheese: 0, .hotDog: 0
]

func available(_ item: MenuItem) -> Int {
    onHand[item]! - reserved[item]!
}
```

The till checks availability and sets aside a portion in the same `pay` action. The kitchen uses that portion in `prepare`.

```diff
@@ pay @@
     try #when(tickets.count < 5)
-    if onHand[item]! > 0 {
+    if available(item) > 0 {
+        reserved[item] = reserved[item]! + 1
         paid[item] = paid[item]! + 1
@@ prepare @@
     onHand[ticket.item] = onHand[ticket.item]! - 1
+    reserved[ticket.item] = reserved[ticket.item]! - 1
     tickets.remove(at: 0)
```

When the cook makes yours, both counts go down by one. That leaves `available` exactly where it was. Making a sandwich frees up a ticket number. It doesn’t free up a sandwich.

## Same morning, same six orders

The [till and the kitchen](Sources/03/Service.swift) each get a reference to the same [deli](Sources/03/Deli.swift). The till can take a payment. The kitchen can prepare the next ticket.

```swift
actor Till {
    let deli: Deli.Machine.Actor

    init(_ deli: Deli.Machine.Actor) { self.deli = deli }

    func pay(_ item: MenuItem) async throws {
        try await deli.send(.pay(item: item))
    }
}

actor Kitchen {
    let deli: Deli.Machine.Actor

    init(_ deli: Deli.Machine.Actor) { self.deli = deli }

    func prepare() async throws {
        try await deli.send(.prepare)
    }
}
```

Let’s put you first in line again. We’ll use the same seven actions the checker found. The [test](Sources/03/Service.swift) logs each output and the stock immediately after it. Here are the calls without the logging code.

```swift
let deli = try await Deli.Machine.Actor()
let till = Till(deli)
let kitchen = Kitchen(deli)
for _ in 1...5 { try await till.pay(.reuben) }
try await kitchen.prepare()
try await till.pay(.reuben)
```

The last three columns of the [test output](Reports/03/service.txt) track Reubens **on hand**, **reserved** and **available**. Watch what happens to that last number when the cook hands yours over.

```text
Receipt 1  reuben   5   1   4
Receipt 2  reuben   5   2   3
Receipt 3  reuben   5   3   2
Receipt 4  reuben   5   4   1
Receipt 5  reuben   5   5   0
Served  1  reuben   4   4   0
Sold out   reuben   4   4   0
```

“Sorry, we’re out of Reubens.”

“Can I get a BLT?”

The till can give me number 1 now. We’ll keep watching the Reuben counts as the cook works through the queue.

```swift
try await till.pay(.blt)
for _ in 1...5 { try await kitchen.prepare() }
```

```text
Receipt 1  blt   4   4   0
Served  2  reuben   3   3   0
Served  3  reuben   2   2   0
Served  4  reuben   1   1   0
Served  5  reuben   0   0   0
Served  1  blt   0   0   0
```

There goes number 1 again, after numbers 2, 3, 4 and 5. This time it’s my BLT.

## Can we still sell six?

We’ve tried one morning twice. What if the cook makes three sandwiches before I get to the till? What if everyone orders something different? What if people keep asking for Reubens long after we’ve run out?

We’ll keep `enoughReubens` and check all four sandwiches. For each one, the till can take at most five payments, and the kitchen must have enough portions on hand to cover every reservation.

```swift
@Invariant var neverOversell: Bool {
    paid[.reuben]! <= 5 && paid[.blt]! <= 5 &&
    paid[.grilledCheese]! <= 5 && paid[.hotDog]! <= 5
}

@Invariant var enoughOnHand: Bool {
    reserved[.blt]! <= onHand[.blt]! &&
    reserved[.grilledCheese]! <= onHand[.grilledCheese]! &&
    reserved[.reuben]! <= onHand[.reuben]! &&
    reserved[.hotDog]! <= onHand[.hotDog]!
}
```

## Does everyone who pays get what they ordered?

Suppose the cook hands me a hot dog instead of my BLT. The stock counts could still be perfect. My receipt stays open and the hot dog goes unclaimed. But what if the cook never hands me anything at all?

```swift
@Invariant var rightSandwich: Bool { unclaimed.isEmpty && tickets.count == receipts.count }
@AlwaysEventually var everyoneEats: Bool { receipts.isEmpty }
```

`rightSandwich` catches the hot dog. `everyoneEats` catches the wait. Pick any moment when I’m holding a receipt. From there, `@AlwaysEventually` says we must get back to a moment when there are no open receipts. Mine can only come off the list when the kitchen hands over a sandwich with my number and my order.

Back at the Infinite Deli, a new customer could always walk in and keep the line going. Today we have at most twenty sales. After the last payment, the cook can work through the remaining tickets. That’s where `@Fair` on `prepare` matters. If the cook stays able to take the next ticket, eventually they do. In the first version, the cook could wait all afternoon for a sixth portion of corned beef.

There’s still a way to pass every check we’ve written. Turn everyone away. So let’s ask SwiftTLA to show us a day when we sell all twenty sandwiches and hand over every one.

```swift
@Reachable var twentyServed: Bool {
    receipts.isEmpty && paid[.blt] == 5 && paid[.grilledCheese] == 5 &&
    paid[.reuben] == 5 && paid[.hotDog] == 5
}
```

The [combined check, `checkAllOrders`](Sources/03/CheckAllOrders.swift), starts with five portions of each sandwich and room for five open tickets. It tries every menu choice and every allowed order of `pay` and `prepare` on the [same deli](Sources/03/Deli.swift).

```text
Deli held: every checked claim holds.

Checked
  Claims: enoughOnHand held, enoughReubens held, everyoneEats held, neverOversell held, rightSandwich held, twentyServed reached
  Left out: none
  Constraints: none
  Fairness: weak prepare
  State limit: 1600000

Reached
  Distinct states: 1554649
  Transitions: 5867644
  Depth: 42
```

`twentyServed reached` gives us one way to sell all twenty. The [full report](Reports/03/combined.txt) starts that day with five orders for BLTs. The cook makes the first one, and the till gives number 1 to somebody who wants a grilled cheese.

What about my BLT? `everyoneEats held` means my receipt eventually clears on every fair run. `rightSandwich held` means the sandwich that clears it has to be the BLT I paid for.

Here’s [one shift with the two actors](Reports/03/menu.txt). Six people asked for each sandwich.

```text
blt  paid 5  served 5  refused 1  left 0
grilledCheese  paid 5  served 5  refused 1  left 0
reuben  paid 5  served 5  refused 1  left 0
hotDog  paid 5  served 5  refused 1  left 0
```

“Sorry, we’re out of Reubens” is a perfectly good answer to “Can I have a Reuben?”

It’s a lousy answer to “Where’s the Reuben I paid for?”

---

[Swift files](Sources/03/) · [Checker reports and test output](Reports/03/)
