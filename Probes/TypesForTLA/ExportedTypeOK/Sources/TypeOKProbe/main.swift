/// Prints the `TypeOK` the export would add for three state layouts. The HourClock one is the one in
/// tlc/HourClockTypeOK.tla.

print(renderedTypeOK([("hour", .bounded(1, 12))]))
print()

// KeyedClosure<Key>'s state (Tests/SwiftTLATests/GenericModelRunTimeFixtures.swift).
print(renderedTypeOK([("reached", .set(.parameter("Key"))), ("queue", .array(.parameter("Key"))),
                      ("admitted", .int)]))
print()

// A record, an enum and a dictionary of sequences.
print(renderedTypeOK([
    ("phase", .finite(["closed", "connecting", "open"])),
    ("inbox", .dictionary(.parameter("Key"), .array(.record([("from", .parameter("Key")), ("seq", .int)])))),
]))
