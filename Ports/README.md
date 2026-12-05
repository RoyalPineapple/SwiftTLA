# Upstream ports

Each model under `Sources/UpstreamPorts` keeps the published action labels. Its Swift declaration owns the algorithm and its validation selections. KVsnap’s formal imports live beside it in `KeyValueStore/Modules`. The pinned upstream TLA and CFG inputs live in `Verification/FiniteGraph/fixtures`.

This directory is a Swift package. It depends on SwiftTLA’s library, macros, and checker products. In this repository the dependency resolves to the parent directory. To use the ports in a separate checkout, set `SWIFTTLA_PACKAGE_PATH` to a checkout of the matching SwiftTLA revision.

From the ports directory, `swift run tlc-validate upstream list` lists the registered comparison cases. `swift run tlc-validate oracle export --case kvsnap --output /tmp/kvsnap-export` writes the generated TLA and selected CFG. Native, generated-TLC, and published-TLC comparisons use the same executable. Use the repository’s guarded validation route for local builds and TLC runs.
