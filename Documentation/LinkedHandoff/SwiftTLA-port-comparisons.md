# SwiftTLA port checks

Generated 2026-12-20 21:41 UTC for 41 audited models and 64 published configurations.

**47 configurations passed both comparisons.** Swift and generated TLC matched in 59. Swift and published TLC returned equal state counts in 57. The published comparison found different state sets in 10.

The runs used the #532 branch before merge. The rebase onto main at `dfb2eee7` left Examples, Tests/ParityTests, Sources/UpstreamParity and Verification unchanged for every PR. The hosted PR checks run on the rebased heads.

The native comparison checks Swift against generated TLC. The published comparison checks generated TLC against the pinned upstream module. A dash means no result was available. Equal counts by themselves do not establish graph equivalence.

Swift times include evidence capture. TLC reports whole seconds for its published graph. A 00s entry cannot establish a speed comparison. Times come from separate hosted jobs. For expected invariant failures, the table uses the full exploration instead of the truncated error trace.

The combined checkout of all eight drafts on main at `dfb2eee7` passed 54 focused tests in 22 suites through `scripts/local-validation.sh`.

## Coverage and open issues

Both graph comparisons passed for every configuration of **26 of 41 ports**. Ten configurations had equal counts but different state values, six timed out and one published module did not parse. Thirteen measured Swift runs exceeded the corresponding published TLC time. The timing breakdown follows the model tables.

- The port registry can map published tuple values into records. It cannot yet map a coordinate tuple used as a key, scalar and tagged enum alternatives, or role-specific payloads that share a tag. Those distinctions affect Spanning, Game of Life, the four voucher operations, the auxiliary lock history, the backup manager and the write-through cache. AP simple broadcast also uses different value types for votes and decisions. No comparison was relaxed. No new sentinel substitution was added.
- Pinned TLC rejected `Trace` in the published EWD840 JSON module at line 16.
- Generated TLC did not finish either checkpoint configuration, large Slush or the large key-value store. Their last progress counts were 4,044,853, 4,780,469, 42,579,840 and 72,632,128 respectively. Each still had work queued. The AP Bosco published comparison reached its 120-minute limit. The medium key-value Swift run reached its 125-minute limit.
- In the [separate Linux run](https://github.com/RoyalPineapple/SwiftTLA/actions/runs/50666046084) the upstream examples suite passed. Both release runners shut down during compilation with exit 143. The [macOS retry](https://github.com/RoyalPineapple/SwiftTLA/actions/runs/50674597778) selected Swift 6.1.2 and failed during library compilation, including an unresolved `SendableMetatype` in `TLALinked.swift`.
- The combined checkout includes the registry entries from #534, #538 and #540. #534 and #540 insert mappings in the same part of `PublishedPorts.swift`. When integrating them, retain both sets of mappings.

## Automatic PR checks

| Draft | Head | Successful | Pending | Failed or cancelled |
| --- | --- | ---: | ---: | --- |
| [#534](https://github.com/RoyalPineapple/SwiftTLA/pull/534/checks) | `a0a2a1f7` | 11 | 0 | None |
| [#535](https://github.com/RoyalPineapple/SwiftTLA/pull/535/checks) | `c88bb727` | 11 | 0 | None |
| [#536](https://github.com/RoyalPineapple/SwiftTLA/pull/536/checks) | `97da21f7` | 11 | 0 | None |
| [#537](https://github.com/RoyalPineapple/SwiftTLA/pull/537/checks) | `12a05843` | 11 | 0 | None |
| [#538](https://github.com/RoyalPineapple/SwiftTLA/pull/538/checks) | `d7ccbe43` | 11 | 0 | None |
| [#539](https://github.com/RoyalPineapple/SwiftTLA/pull/539/checks) | `2b02eca9` | 11 | 0 | None |
| [#540](https://github.com/RoyalPineapple/SwiftTLA/pull/540/checks) | `84694307` | 11 | 0 | None |
| [#541](https://github.com/RoyalPineapple/SwiftTLA/pull/541/checks) | `5daebf51` | 11 | 0 | None |

## [PR #534](https://github.com/RoyalPineapple/SwiftTLA/pull/534) · `a0a2a1f7`

[Validation run 50654001373](https://github.com/RoyalPineapple/SwiftTLA/actions/runs/50654001373) used `3903e2fe`.

| Model | Configuration | Swift states | Published TLC states | Swift edges | Native comparison | Published comparison | Swift time | TLC time |
| --- | --- | ---: | ---: | ---: | --- | --- | ---: | ---: |
| [Spanning](https://github.com/RoyalPineapple/SwiftTLA/blob/a0a2a1f7c90565bcbdb42af066b9f8c1eb6eb9de/Examples/Sources/UpstreamPorts/spanning/Spanning.swift) | `spanning` | 16 | 16 | 40 | exact | [different](https://github.com/RoyalPineapple/SwiftTLA/actions/runs/50654001373/job/156310837819) | 0.0612s | 00s |
| [PublishedSpanTree](https://github.com/RoyalPineapple/SwiftTLA/blob/a0a2a1f7c90565bcbdb42af066b9f8c1eb6eb9de/Examples/Sources/UpstreamPorts/SpanningTree/PublishedSpanTree.swift) | `span-tree` | 1,236 | 1,236 | 10,277 | exact | exact | 0.1657s | 00s |
| [AllGraphSpanTrees](https://github.com/RoyalPineapple/SwiftTLA/blob/a0a2a1f7c90565bcbdb42af066b9f8c1eb6eb9de/Examples/Sources/UpstreamPorts/SpanningTree/AllGraphSpanTrees.swift) | `span-tree-four` | 3,984 | 3,984 | 21,720 | exact | exact | 0.4075s | 00s |
| [AllGraphSpanTrees](https://github.com/RoyalPineapple/SwiftTLA/blob/a0a2a1f7c90565bcbdb42af066b9f8c1eb6eb9de/Examples/Sources/UpstreamPorts/SpanningTree/AllGraphSpanTrees.swift) | `span-tree-five` | 410,112 | 410,112 | 3,149,440 | exact | exact | 42.2709s | 10min 51s |
| [APSpanTree](https://github.com/RoyalPineapple/SwiftTLA/blob/a0a2a1f7c90565bcbdb42af066b9f8c1eb6eb9de/Examples/Sources/UpstreamPorts/SpanningTree/APSpanTree.swift) | `ap-span-tree` | 4 | 4 | 4 | exact | exact | 0.0562s | 00s |
| [APSpanning](https://github.com/RoyalPineapple/SwiftTLA/blob/a0a2a1f7c90565bcbdb42af066b9f8c1eb6eb9de/Examples/Sources/UpstreamPorts/spanning/APSpanning.swift) | `ap-spanning` | 26 | 26 | 76 | exact | exact | 0.0734s | 00s |

## [PR #535](https://github.com/RoyalPineapple/SwiftTLA/pull/535) · `c88bb727`

[Validation run 50654005189](https://github.com/RoyalPineapple/SwiftTLA/actions/runs/50654005189) used `34dcc83f`.

| Model | Configuration | Swift states | Published TLC states | Swift edges | Native comparison | Published comparison | Swift time | TLC time |
| --- | --- | ---: | ---: | ---: | --- | --- | ---: | ---: |
| [VoucherLifeCycle](https://github.com/RoyalPineapple/SwiftTLA/blob/c88bb727388bca53ef44917080d07ac8ea2e2407/Examples/Sources/UpstreamPorts/byihive/VoucherLifeCycle.swift) | `voucher-life-cycle` | 64 | 64 | 192 | exact | exact | 0.0771s | 00s |
| [VoucherIssue](https://github.com/RoyalPineapple/SwiftTLA/blob/c88bb727388bca53ef44917080d07ac8ea2e2407/Examples/Sources/UpstreamPorts/byihive/VoucherIssue.swift) | `voucher-issue` | 4,199 | 4,199 | 26,847 | exact | [different](https://github.com/RoyalPineapple/SwiftTLA/actions/runs/50654005189/job/156308849216) | 0.7617s | 01s |
| [VoucherCancel](https://github.com/RoyalPineapple/SwiftTLA/blob/c88bb727388bca53ef44917080d07ac8ea2e2407/Examples/Sources/UpstreamPorts/byihive/VoucherCancel.swift) | `voucher-cancel` | 4,199 | 4,199 | 26,847 | exact | [different](https://github.com/RoyalPineapple/SwiftTLA/actions/runs/50654005189/job/156308797581) | 0.6881s | 01s |
| [VoucherRedeem](https://github.com/RoyalPineapple/SwiftTLA/blob/c88bb727388bca53ef44917080d07ac8ea2e2407/Examples/Sources/UpstreamPorts/byihive/VoucherRedeem.swift) | `voucher-redeem` | 4,199 | 4,199 | 26,847 | exact | [different](https://github.com/RoyalPineapple/SwiftTLA/actions/runs/50654005189/job/156308787220) | 0.9745s | 01s |
| [VoucherTransfer](https://github.com/RoyalPineapple/SwiftTLA/blob/c88bb727388bca53ef44917080d07ac8ea2e2407/Examples/Sources/UpstreamPorts/byihive/VoucherTransfer.swift) | `voucher-transfer` | 4,197 | 4,197 | 26,847 | exact | [different](https://github.com/RoyalPineapple/SwiftTLA/actions/runs/50654005189/job/156308816674) | 0.6751s | 01s |

## [PR #536](https://github.com/RoyalPineapple/SwiftTLA/pull/536) · `97da21f7`

[Validation run 50655108161](https://github.com/RoyalPineapple/SwiftTLA/actions/runs/50655108161) used `4359492b`.

| Model | Configuration | Swift states | Published TLC states | Swift edges | Native comparison | Published comparison | Swift time | TLC time |
| --- | --- | ---: | ---: | ---: | --- | --- | ---: | ---: |
| [TokenRing](https://github.com/RoyalPineapple/SwiftTLA/blob/97da21f7422b70d3ff53a9b0bd78a2f0ce3d69b2/Examples/Sources/UpstreamPorts/ewd426/TokenRing.swift) | `token-ring` | 46,656 | 46,656 | 202,176 | exact | exact | 2.1716s | 01s |
| [EWD840](https://github.com/RoyalPineapple/SwiftTLA/blob/97da21f7422b70d3ff53a9b0bd78a2f0ce3d69b2/Examples/Sources/UpstreamPorts/ewd840/EWD840.swift) | `ewd840-0` | 302 | 302 | 1,532 | exact | exact | 0.0713s | 00s |
| [EWD840](https://github.com/RoyalPineapple/SwiftTLA/blob/97da21f7422b70d3ff53a9b0bd78a2f0ce3d69b2/Examples/Sources/UpstreamPorts/ewd840/EWD840.swift) | `ewd840-ap` | 302 | 302 | 1,532 | exact | exact | 0.0993s | 00s |
| [EWD840](https://github.com/RoyalPineapple/SwiftTLA/blob/97da21f7422b70d3ff53a9b0bd78a2f0ce3d69b2/Examples/Sources/UpstreamPorts/ewd840/EWD840.swift) | `ewd840-json-0` | 1,566 | — | 12,281 | exact | [parse error](https://github.com/RoyalPineapple/SwiftTLA/actions/runs/50655108161/job/156312037355) | 0.169s | — |
| [EWD998Termination](https://github.com/RoyalPineapple/SwiftTLA/blob/97da21f7422b70d3ff53a9b0bd78a2f0ce3d69b2/Examples/Sources/UpstreamPorts/ewd998/EWD998Termination.swift) | `ewd998-async` | 4,097 | 4,097 | 45,062 | exact | exact | 0.4757s | 01s |
| [SyncTerminationDetection](https://github.com/RoyalPineapple/SwiftTLA/blob/97da21f7422b70d3ff53a9b0bd78a2f0ce3d69b2/Examples/Sources/UpstreamPorts/ewd840/SyncTerminationDetection.swift) | `sync-termination-detection-0` | 129 | 129 | 3,593 | exact | exact | 0.071s | 00s |
| [SyncTerminationDetection](https://github.com/RoyalPineapple/SwiftTLA/blob/97da21f7422b70d3ff53a9b0bd78a2f0ce3d69b2/Examples/Sources/UpstreamPorts/ewd840/SyncTerminationDetection.swift) | `sync-termination-detection-ap` | 129 | 129 | 3,593 | exact | exact | 0.0915s | 01s |
| [TokenRing](https://github.com/RoyalPineapple/SwiftTLA/blob/97da21f7422b70d3ff53a9b0bd78a2f0ce3d69b2/Examples/Sources/UpstreamPorts/ewd426/TokenRing.swift) | `ap-token-ring` | 46,656 | 46,656 | 202,176 | exact | exact | 1.803s | 02s |
| [SafraTerminationDetection](https://github.com/RoyalPineapple/SwiftTLA/blob/97da21f7422b70d3ff53a9b0bd78a2f0ce3d69b2/Examples/Sources/UpstreamPorts/ewd998/SafraTerminationDetection.swift) | `ewd998-ewd998small` | 1,520,618 | 1,520,618 | 8,900,429 | exact | exact | 205.8812s | 01min 31s |

## [PR #537](https://github.com/RoyalPineapple/SwiftTLA/pull/537) · `12a05843`

[Validation run 50654013245](https://github.com/RoyalPineapple/SwiftTLA/actions/runs/50654013245) used `37c52869`.

| Model | Configuration | Swift states | Published TLC states | Swift edges | Native comparison | Published comparison | Swift time | TLC time |
| --- | --- | ---: | ---: | ---: | --- | --- | ---: | ---: |
| [MissionariesAndCannibals](https://github.com/RoyalPineapple/SwiftTLA/blob/12a05843aa0173133b3f1dee6acae4ce1cdd49ea/Examples/Sources/UpstreamPorts/MissionariesAndCannibals/MissionariesAndCannibals.swift) | `ap-missionaries-and-cannibals` | 64 | 64 | 252 | exact | exact | 0.0813s | 00s |
| [MissionariesAndCannibals](https://github.com/RoyalPineapple/SwiftTLA/blob/12a05843aa0173133b3f1dee6acae4ce1cdd49ea/Examples/Sources/UpstreamPorts/MissionariesAndCannibals/MissionariesAndCannibals.swift) | `missionaries-and-cannibals` | 64 | 64 | 252 | exact | exact | 0.0797s | 00s |
| [CigaretteSmokers](https://github.com/RoyalPineapple/SwiftTLA/blob/12a05843aa0173133b3f1dee6acae4ce1cdd49ea/Examples/Sources/UpstreamPorts/CigaretteSmokers/CigaretteSmokers.swift) | `cigarette-smokers` | 6 | 6 | 12 | exact | exact | 0.0579s | 00s |
| [CigaretteSmokers](https://github.com/RoyalPineapple/SwiftTLA/blob/12a05843aa0173133b3f1dee6acae4ce1cdd49ea/Examples/Sources/UpstreamPorts/CigaretteSmokers/CigaretteSmokers.swift) | `ap-cigarette-smokers` | 6 | 6 | 12 | exact | exact | 0.0675s | 00s |
| [GameOfLife](https://github.com/RoyalPineapple/SwiftTLA/blob/12a05843aa0173133b3f1dee6acae4ce1cdd49ea/Examples/Sources/UpstreamPorts/GameOfLife/GameOfLife.swift) | `game-of-life-0` | 65,536 | 65,536 | 65,536 | exact | [different](https://github.com/RoyalPineapple/SwiftTLA/actions/runs/50654013245/job/156309662438) | 12.1114s | 09s |
| [Prisoners](https://github.com/RoyalPineapple/SwiftTLA/blob/12a05843aa0173133b3f1dee6acae4ce1cdd49ea/Examples/Sources/UpstreamPorts/Prisoners/Prisoners.swift) | `prisoners-0` | 214 | 214 | 856 | exact | exact | 0.1045s | 00s |
| [PrisonerSingleSwitch](https://github.com/RoyalPineapple/SwiftTLA/blob/12a05843aa0173133b3f1dee6acae4ce1cdd49ea/Examples/Sources/UpstreamPorts/Prisoners_Single_Switch/PrisonerSingleSwitch.swift) | `prisoners-single-switch-0` | 16 | 16 | 48 | exact | exact | 0.1832s | 00s |
| [PrisonerSingleSwitch](https://github.com/RoyalPineapple/SwiftTLA/blob/12a05843aa0173133b3f1dee6acae4ce1cdd49ea/Examples/Sources/UpstreamPorts/Prisoners_Single_Switch/PrisonerSingleSwitch.swift) | `prisoners-single-switch-1` | 62 | 62 | 186 | exact | exact | 0.0768s | 00s |
| [PrisonerSingleSwitch](https://github.com/RoyalPineapple/SwiftTLA/blob/12a05843aa0173133b3f1dee6acae4ce1cdd49ea/Examples/Sources/UpstreamPorts/Prisoners_Single_Switch/PrisonerSingleSwitch.swift) | `prisoners-single-switch-2` | 2 | 2 | 2 | exact | exact | 0.0701s | 00s |
| [PrisonerSingleSwitch](https://github.com/RoyalPineapple/SwiftTLA/blob/12a05843aa0173133b3f1dee6acae4ce1cdd49ea/Examples/Sources/UpstreamPorts/Prisoners_Single_Switch/PrisonerSingleSwitch.swift) | `prisoners-single-switch-3` | 4 | 4 | 4 | exact | exact | 0.0813s | 00s |

## [PR #538](https://github.com/RoyalPineapple/SwiftTLA/pull/538) · `d7ccbe43`

[Validation run 50657085574](https://github.com/RoyalPineapple/SwiftTLA/actions/runs/50657085574) used `10f0f8ee`.

| Model | Configuration | Swift states | Published TLC states | Swift edges | Native comparison | Published comparison | Swift time | TLC time |
| --- | --- | ---: | ---: | ---: | --- | --- | ---: | ---: |
| [AtomicCommitProtocol](https://github.com/RoyalPineapple/SwiftTLA/blob/d7ccbe43de4337df58c4b6aa2a643d1fdcf032a2/Examples/Sources/UpstreamPorts/acp/AtomicCommitProtocol.swift) | `acp-sb` | 54,944 | 54,944 | 218,120 | exact | exact | 7.967s | 02s |
| [BackupTransactionManager](https://github.com/RoyalPineapple/SwiftTLA/blob/d7ccbe43de4337df58c4b6aa2a643d1fdcf032a2/Examples/Sources/UpstreamPorts/transaction_commit/BackupTransactionManager.swift) | `two-phase-btm` | 1,245 | 1,245 | 4,850 | exact | [different](https://github.com/RoyalPineapple/SwiftTLA/actions/runs/50657085574/job/156323820590) | 0.1782s | 01s |
| [TransactionCommit](https://github.com/RoyalPineapple/SwiftTLA/blob/d7ccbe43de4337df58c4b6aa2a643d1fdcf032a2/Examples/Sources/UpstreamPorts/transaction_commit/TransactionCommit.swift) | `tcommit` | 34 | 34 | 93 | exact | exact | 0.0725s | 00s |
| [TransactionCommit](https://github.com/RoyalPineapple/SwiftTLA/blob/d7ccbe43de4337df58c4b6aa2a643d1fdcf032a2/Examples/Sources/UpstreamPorts/transaction_commit/TransactionCommit.swift) | `ap-tcommit` | 34 | 34 | 93 | exact | exact | 0.056s | 00s |
| [AtomicCommitProtocol](https://github.com/RoyalPineapple/SwiftTLA/blob/d7ccbe43de4337df58c4b6aa2a643d1fdcf032a2/Examples/Sources/UpstreamPorts/acp/AtomicCommitProtocol.swift) | `ap-acp-sb` | 54,944 | 54,944 | 218,120 | exact | [different](https://github.com/RoyalPineapple/SwiftTLA/actions/runs/50657085574/job/156323844883) | 4.2271s | 05s |
| [GuerraouiAtomicCommit](https://github.com/RoyalPineapple/SwiftTLA/blob/d7ccbe43de4337df58c4b6aa2a643d1fdcf032a2/Examples/Sources/UpstreamPorts/nbacg_guer01/GuerraouiAtomicCommit.swift) | `nbacg-guer01-nbacg-guer01` | 24,922 | 24,922 | 105,187 | exact | exact | 4.7101s | 01s |
| [GuerraouiAtomicCommit](https://github.com/RoyalPineapple/SwiftTLA/blob/d7ccbe43de4337df58c4b6aa2a643d1fdcf032a2/Examples/Sources/UpstreamPorts/nbacg_guer01/GuerraouiAtomicCommit.swift) | `ap-nbacg-guer01` | 24,922 | 24,922 | 105,187 | exact | exact | 1.8354s | 02s |
| [RaynalAtomicCommit](https://github.com/RoyalPineapple/SwiftTLA/blob/d7ccbe43de4337df58c4b6aa2a643d1fdcf032a2/Examples/Sources/UpstreamPorts/nbacc_ray97/RaynalAtomicCommit.swift) | `nbacc-ray97-nbacc-ray97` | 3,016 | 3,016 | 48,280 | exact | exact | 0.7259s | 01s |

## [PR #539](https://github.com/RoyalPineapple/SwiftTLA/pull/539) · `2b02eca9`

[Validation run 50655115081](https://github.com/RoyalPineapple/SwiftTLA/actions/runs/50655115081) used `1381bbe0`.

| Model | Configuration | Swift states | Published TLC states | Swift edges | Native comparison | Published comparison | Swift time | TLC time |
| --- | --- | ---: | ---: | ---: | --- | --- | ---: | ---: |
| [Peterson](https://github.com/RoyalPineapple/SwiftTLA/blob/2b02eca902fc40ee277983d834357087c5678ddc/Examples/Sources/UpstreamPorts/locks_auxiliary_vars/Peterson.swift) | `peterson-safety` | 42 | 42 | 76 | exact | exact | 0.0788s | 00s |
| [Peterson](https://github.com/RoyalPineapple/SwiftTLA/blob/2b02eca902fc40ee277983d834357087c5678ddc/Examples/Sources/UpstreamPorts/locks_auxiliary_vars/Peterson.swift) | `peterson-published` | 42 | 42 | 76 | exact | exact | 0.0788s | 00s |
| [LockHS](https://github.com/RoyalPineapple/SwiftTLA/blob/2b02eca902fc40ee277983d834357087c5678ddc/Examples/Sources/UpstreamPorts/locks_auxiliary_vars/LockHS.swift) | `auxiliary-lockhs` | 28 | 28 | 40 | exact | [different](https://github.com/RoyalPineapple/SwiftTLA/actions/runs/50655115081/job/156314843597) | 0.0867s | 00s |
| [Boulanger](https://github.com/RoyalPineapple/SwiftTLA/blob/2b02eca902fc40ee277983d834357087c5678ddc/Examples/Sources/UpstreamPorts/Bakery/Boulanger.swift) | `boulanger` | 7,866,982 | 7,866,982 | 52,701,220 | exact | exact | 1425.3353s | 07min 17s |
| [SingleLaneBridge](https://github.com/RoyalPineapple/SwiftTLA/blob/2b02eca902fc40ee277983d834357087c5678ddc/Examples/Sources/UpstreamPorts/SingleLaneBridge/SingleLaneBridge.swift) | `single-lane-bridge-0` | 3,605 | 3,605 | 13,128 | exact | exact | 0.2475s | 01s |
| [Barriers](https://github.com/RoyalPineapple/SwiftTLA/blob/2b02eca902fc40ee277983d834357087c5678ddc/Examples/Sources/UpstreamPorts/barriers/Barriers.swift) | `barriers` | 29,279 | 29,279 | 104,514 | exact | exact | 3.4794s | 02s |

## [PR #540](https://github.com/RoyalPineapple/SwiftTLA/pull/540) · `84694307`

[Validation run 50658980247](https://github.com/RoyalPineapple/SwiftTLA/actions/runs/50658980247) used `def06e52`.
The [two checkpoint cases](https://github.com/RoyalPineapple/SwiftTLA/actions/runs/50663179672) use `e58a37f9`. The other eight configurations and their checks are unchanged.

| Model | Configuration | Swift states | Published TLC states | Swift edges | Native comparison | Published comparison | Swift time | TLC time |
| --- | --- | ---: | ---: | ---: | --- | --- | ---: | ---: |
| [Slush](https://github.com/RoyalPineapple/SwiftTLA/blob/846943072525fb317cce3e67d99865c722bfdad0/Examples/Sources/UpstreamPorts/SlushProtocol/Slush.swift) | `slush-large` | — | — | — | [generated TLC timeout](https://github.com/RoyalPineapple/SwiftTLA/actions/runs/50658980247/job/156326923513) | blocked | — | — |
| [Slush](https://github.com/RoyalPineapple/SwiftTLA/blob/846943072525fb317cce3e67d99865c722bfdad0/Examples/Sources/UpstreamPorts/SlushProtocol/Slush.swift) | `slush-small` | 274,678 | 274,678 | 1,238,926 | exact | exact | 82.4868s | 23s |
| [Slush](https://github.com/RoyalPineapple/SwiftTLA/blob/846943072525fb317cce3e67d99865c722bfdad0/Examples/Sources/UpstreamPorts/SlushProtocol/Slush.swift) | `slush-medium` | 9,886,336 | 9,886,336 | 48,820,194 | exact | exact | 2092.2711s | 09min 45s |
| [Bosco](https://github.com/RoyalPineapple/SwiftTLA/blob/846943072525fb317cce3e67d99865c722bfdad0/Examples/Sources/UpstreamPorts/bosco/Bosco.swift) | `bosco-bosco` | 1,072,452 | 1,072,452 | 29,223,192 | exact | exact | 566.9848s | 08min 20s |
| [Bosco](https://github.com/RoyalPineapple/SwiftTLA/blob/846943072525fb317cce3e67d99865c722bfdad0/Examples/Sources/UpstreamPorts/bosco/Bosco.swift) | `bosco-apbosco` | 1,072,452 | — | 29,223,192 | exact | [120-minute timeout](https://github.com/RoyalPineapple/SwiftTLA/actions/runs/50658980247/job/156327169771) | 386.685s | — |
| [OneStepByzantineConsensus](https://github.com/RoyalPineapple/SwiftTLA/blob/846943072525fb317cce3e67d99865c722bfdad0/Examples/Sources/UpstreamPorts/cf1s-folklore/OneStepByzantineConsensus.swift) | `cf1s-folklore-cf1s-folklore` | 2,057,174 | 2,057,174 | 14,666,114 | exact | exact | 275.5885s | 01min 18s |
| [CheckpointCoordination](https://github.com/RoyalPineapple/SwiftTLA/blob/846943072525fb317cce3e67d99865c722bfdad0/Examples/Sources/UpstreamPorts/CheckpointCoordination/CheckpointCoordination.swift) | `checkpoint-coordination` | — | — | — | [generated TLC timeout](https://github.com/RoyalPineapple/SwiftTLA/actions/runs/50663179672/job/156338726539) | blocked | — | — |
| [CheckpointCoordination](https://github.com/RoyalPineapple/SwiftTLA/blob/846943072525fb317cce3e67d99865c722bfdad0/Examples/Sources/UpstreamPorts/CheckpointCoordination/CheckpointCoordination.swift) | `checkpoint-coordination-failure` | — | — | — | [generated TLC timeout](https://github.com/RoyalPineapple/SwiftTLA/actions/runs/50663179672/job/156338726541) | blocked | — | — |
| [FolkloreBroadcast](https://github.com/RoyalPineapple/SwiftTLA/blob/846943072525fb317cce3e67d99865c722bfdad0/Examples/Sources/UpstreamPorts/bcastFolklore/FolkloreBroadcast.swift) | `ap-bcastfolklore` | 501,552 | 501,552 | 9,460,016 | exact | exact | 189.0078s | 03min 50s |
| [FolkloreBroadcast](https://github.com/RoyalPineapple/SwiftTLA/blob/846943072525fb317cce3e67d99865c722bfdad0/Examples/Sources/UpstreamPorts/bcastFolklore/FolkloreBroadcast.swift) | `bcastfolklore` | 501,552 | 501,552 | 9,460,016 | exact | exact | 162.1503s | 01min 14s |

## [PR #541](https://github.com/RoyalPineapple/SwiftTLA/pull/541) · `5daebf51`

[Validation run 50657089668](https://github.com/RoyalPineapple/SwiftTLA/actions/runs/50657089668) used `c11052a9`.

| Model | Configuration | Swift states | Published TLC states | Swift edges | Native comparison | Published comparison | Swift time | TLC time |
| --- | --- | ---: | ---: | ---: | --- | --- | ---: | ---: |
| [APGermanControl](https://github.com/RoyalPineapple/SwiftTLA/blob/5daebf51ece5e1c1e5607a0b196d0198f47e86c5/Examples/Sources/UpstreamPorts/GermanProtocol/APGermanControl.swift) | `ap-german-control` | 1,461 | 1,461 | 3,864 | exact | exact | 0.1599s | 00s |
| [GermanCMPWithMutex](https://github.com/RoyalPineapple/SwiftTLA/blob/5daebf51ece5e1c1e5607a0b196d0198f47e86c5/Examples/Sources/UpstreamPorts/GermanProtocol/GermanCMPWithMutex.swift) | `ap-german-mutex` | 2,163 | 2,163 | 6,381 | exact | exact | 0.3515s | 00s |
| [APGermanControl](https://github.com/RoyalPineapple/SwiftTLA/blob/5daebf51ece5e1c1e5607a0b196d0198f47e86c5/Examples/Sources/UpstreamPorts/GermanProtocol/APGermanControl.swift) | `german-control` | 1,461 | 1,461 | 3,864 | exact | exact | 0.186s | 00s |
| [GermanCMPWithMutex](https://github.com/RoyalPineapple/SwiftTLA/blob/5daebf51ece5e1c1e5607a0b196d0198f47e86c5/Examples/Sources/UpstreamPorts/GermanProtocol/GermanCMPWithMutex.swift) | `german-mutex` | 2,163 | 2,163 | 6,381 | exact | exact | 0.2323s | 01s |
| [TCP](https://github.com/RoyalPineapple/SwiftTLA/blob/5daebf51ece5e1c1e5607a0b196d0198f47e86c5/Examples/Sources/UpstreamPorts/tcp/TCP.swift) | `tcp-mctcp` | 1,182 | 1,182 | 3,204 | exact | exact | 0.3262s | 00s |
| [APParallelReachability](https://github.com/RoyalPineapple/SwiftTLA/blob/5daebf51ece5e1c1e5607a0b196d0198f47e86c5/Examples/Sources/UpstreamPorts/MisraReachability/APParallelReachability.swift) | `ap-par-reach` | 2,094 | 2,094 | 4,773 | exact | exact | 1.4823s | 00s |
| [TransactionalKeyValueStore](https://github.com/RoyalPineapple/SwiftTLA/blob/5daebf51ece5e1c1e5607a0b196d0198f47e86c5/Examples/Sources/UpstreamPorts/KeyValueStore/TransactionalKeyValueStore.swift) | `keyvaluestore-mckvssafetymedium` | — | 34,433,280 | — | [125-minute Swift timeout](https://github.com/RoyalPineapple/SwiftTLA/actions/runs/50657089668/job/156347221395) | exact | — | 46min 54s |
| [TransactionalKeyValueStore](https://github.com/RoyalPineapple/SwiftTLA/blob/5daebf51ece5e1c1e5607a0b196d0198f47e86c5/Examples/Sources/UpstreamPorts/KeyValueStore/TransactionalKeyValueStore.swift) | `keyvaluestore-mckvssafetylarge` | — | — | — | [generated TLC timeout](https://github.com/RoyalPineapple/SwiftTLA/actions/runs/50657089668/job/156317814314) | blocked | — | — |
| [TransactionalKeyValueStore](https://github.com/RoyalPineapple/SwiftTLA/blob/5daebf51ece5e1c1e5607a0b196d0198f47e86c5/Examples/Sources/UpstreamPorts/KeyValueStore/TransactionalKeyValueStore.swift) | `keyvaluestore-mckvssafetysmall` | 3,409,605 | 3,409,605 | 54,713,799 | exact | exact | 1068.4648s | 04min 37s |
| [WriteThroughCache](https://github.com/RoyalPineapple/SwiftTLA/blob/5daebf51ece5e1c1e5607a0b196d0198f47e86c5/Examples/Sources/UpstreamPorts/SpecifyingSystems/CachingMemory/WriteThroughCache.swift) | `mc-write-through-cache` | 5,196 | 5,196 | 28,168 | exact | [different](https://github.com/RoyalPineapple/SwiftTLA/actions/runs/50657089668/job/156325966034) | 0.7397s | 01s |

## Runs where the recorded Swift time exceeded published TLC time

These timings include the cost of recording the graph. The event column includes canonical encoding. The encoding estimate is sampled. TLC reports whole seconds, and the jobs can run on different hardware.

| Case | Swift (s) | TLC (s) | Successors (s) | Invariants (s) | Events (s) | Estimated encoding (s) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| ewd998-ewd998small | 205.8812 | 91 | 25.329 | 41.977 | 108.731 | 90.64 |
| token-ring | 2.1716 | 1 | 0.2 | 0.046 | 1.983 | 0.76 |
| game-of-life-0 | 12.1114 | 9 | 0.959 | 0.212 | 10.212 | 10.227 |
| acp-sb | 7.967 | 2 | 1.468 | 0.025 | 6.251 | 5.189 |
| nbacg-guer01-nbacg-guer01 | 4.7101 | 1 | 0.187 | 0.05 | 1.729 | 1.464 |
| barriers | 3.4794 | 2 | 1.05 | 0.135 | 1.952 | 1.352 |
| boulanger | 1425.3353 | 437 | 216.527 | 260.165 | 767.945 | 697.781 |
| bcastfolklore | 162.1503 | 74 | 52.252 | 0.471 | 95.169 | 79.613 |
| bosco-bosco | 566.9848 | 500 | 230.501 | 3.169 | 280.947 | 252.636 |
| cf1s-folklore-cf1s-folklore | 275.5885 | 78 | 59.801 | 4.498 | 164.226 | 124.992 |
| slush-medium | 2092.2711 | 585 | 418.792 | 14.548 | 1516.233 | 1421.129 |
| slush-small | 82.4868 | 23 | 12.972 | 0.601 | 63.484 | 59.77 |
| keyvaluestore-mckvssafetysmall | 1068.4648 | 277 | 225.581 | 14.984 | 701.076 | 652.493 |
