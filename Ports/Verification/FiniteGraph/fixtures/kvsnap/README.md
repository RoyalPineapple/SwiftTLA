# KVsnap reference fixture

`MCKVsnap.tla`, `KVsnap.tla`, `ClientCentric.tla`, and `Util.tla` are unchanged
copies from `tlaplus/Examples` revision `ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10`,
under `specifications/KeyValueStore`.

`Functions` and `Folds` are unchanged copies from `tlaplus/CommunityModules`
revision `9aae8ea1318b3ded4629abdccec2c4754b528d70`, under `modules`.
The corresponding licenses are included alongside the sources.

`MCKVsnap.cfg` in this directory is not the published file. It is a local copy
that removes the `SYMMETRY TxIdSymmetric` declaration and ends with a newline;
nothing else changes. It preserves two keys, three transactions, both
invariants, termination, and TLC's default deadlock check. Symmetry reduction is
unsuitable for checking the temporal property and would prevent comparison of
complete unreduced graphs. The `kvsnap` case uses this configuration.

The unchanged published configuration is in `../kvsnap-published/MCKVsnap.cfg`,
used by the `keyvaluestore-mckvsnap` case. That case also runs without symmetry
reduction: the reference run drops the `SYMMETRY` line, as it does for every
case.
