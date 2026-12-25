# Circular room waits: plain links vs copies

- L_PingT.swift: a holder with a plain `@Linked var m = M_NNN()` whose `@Outputs(of:)` handler answers `done` with
  `try $m.send(.ring)`, plus `poke` and an always-enabled `tick`. Capacity 1.
- L_PingT.tla/.cfg: its export (`swifttla-export --output out g`, at shapes head 07d15941a).
- Plain link: the room guard is in `memberSaid`, not in `m_outbox_takes`, so NoUnacceptedMessage ignores a room
  wait. NoStuckMailbox is masked by `tick`. TLC (read from the export, not run) and the composer both pass the circle.
- Copy link (G_PingT, soundness/review-linked-copies/recheck-04a8037): the guard is inside `ms_outbox_takes(i)`, so
  TLC fails NoUnacceptedMessage on any state where the handler's send finds the copy's inbox full, even a momentary one.
- 66cd1e4 (branch claude/project-thread-zkwr8r-room-circle) makes the composer and the app follow the copy export:
  a momentarily full copy inbox at a handler delivery is a finding, and the app stops. Held until the ruling.
