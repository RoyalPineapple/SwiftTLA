// A model is checked with a 64-bit `Int`. Where `Int` is narrower, such as on arm64_32 watches, the same Swift can
// compute other values (`1 << 40`) or trap on an overflow the check never met, so a "held" would not hold there.
#if !_pointerBitWidth(_64)
// swiftlint:disable:next line_length
#error("SwiftTLA checks models with a 64-bit Int. Int is narrower on this platform, so a model that held in its check could compute other values or trap here.")
#endif
