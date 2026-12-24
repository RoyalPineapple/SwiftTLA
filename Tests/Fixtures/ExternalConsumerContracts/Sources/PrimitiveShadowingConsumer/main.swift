// The SwiftTLAGate plugin refuses a type named like a standard one in a gated target, so this check of the
// macro expansion runs in a target without the plugin.
try checkPrimitiveShadowing()
