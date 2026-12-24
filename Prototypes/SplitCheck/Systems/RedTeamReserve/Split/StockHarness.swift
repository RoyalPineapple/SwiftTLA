// The DESIGN.md harness for Stock cannot be built. Its `deliver()` calls the owned stock's action,
// `try stock.reserve()`, but `reserve()` returns a value, and the gate refuses every form of that call on an owned
// member:
//   `_ = stock.reserve()`                    -> "A step changes only the model's own stored properties, written
//                                                `name = value`."
//   `let answer = stock.reserve()`           -> "`.reserve(...)` on record(Stock) is not in the subset."
// A value action can only be awaited from a process, through a `@Linked` role, so the harness would have to hold the
// stock `@Linked` (and then cannot read its fields for the guards or set refused messages aside). Not written.
