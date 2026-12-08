---- MODULE DirectAssignmentFrame ----
EXTENDS GuardedAssignmentFrame, CompiledAssignmentEntry, CallerInputPageBlock239, CallerInputPageBlock242, CallerInputPageBlock243, CallerInputPageBlock244, CallerInputPageBlock267, CallerInputPageBlock268

LOCAL DirectFrameBytes239 ==
    /\ \A j \in 1..16: CallerInputByte[243968 + j - 1] = <<84, 97, 114, 103, 101, 116, 115, 10, 10, 32, 32, 32, 32, 102, 111, 114>>[j] \* CallerInputPage15249
    /\ \A j \in 1..16: CallerInputByte[243984 + j - 1] = <<32, 115, 116, 101, 112, 32, 105, 110, 32, 115, 111, 117, 114, 99, 101, 65>>[j] \* CallerInputPage15250
    /\ \A j \in 1..16: CallerInputByte[244000 + j - 1] = <<116, 111, 109, 105, 99, 83, 116, 101, 112, 115, 32, 123, 10, 32, 32, 32>>[j] \* CallerInputPage15251
    /\ \A j \in 1..16: CallerInputByte[244016 + j - 1] = <<32, 32, 32, 108, 101, 116, 32, 114, 101, 99, 111, 114, 100, 32, 61, 32>>[j] \* CallerInputPage15252
    /\ \A j \in 1..16: CallerInputByte[244032 + j - 1] = <<114, 101, 99, 111, 114, 100, 65, 116, 111, 109, 105, 99, 65, 115, 115, 105>>[j] \* CallerInputPage15253
    /\ \A j \in 1..16: CallerInputByte[244048 + j - 1] = <<103, 110, 109, 101, 110, 116, 46, 109, 97, 112, 32, 123, 32, 114, 101, 99>>[j] \* CallerInputPage15254
    /\ \A j \in 1..16: CallerInputByte[244064 + j - 1] = <<111, 114, 100, 32, 105, 110, 10, 32, 32, 32, 32, 32, 32, 32, 32, 123>>[j] \* CallerInputPage15255
    /\ \A j \in 1..16: CallerInputByte[244080 + j - 1] = <<32, 40, 110, 97, 109, 101, 58, 32, 83, 116, 114, 105, 110, 103, 44, 32>>[j] \* CallerInputPage15256
    /\ \A j \in 1..16: CallerInputByte[244096 + j - 1] = <<97, 115, 115, 105, 103, 110, 109, 101, 110, 116, 58, 32, 83, 99, 104, 101>>[j] \* CallerInputPage15257
    /\ \A j \in 1..16: CallerInputByte[244112 + j - 1] = <<100, 117, 108, 101, 100, 65, 116, 111, 109, 105, 99, 65, 115, 115, 105, 103>>[j] \* CallerInputPage15258
    /\ \A j \in 1..16: CallerInputByte[244128 + j - 1] = <<110, 109, 101, 110, 116, 41, 32, 105, 110, 32, 114, 101, 99, 111, 114, 100>>[j] \* CallerInputPage15259
    /\ \A j \in 1..16: CallerInputByte[244144 + j - 1] = <<40, 115, 116, 101, 112, 46, 109, 111, 100, 101, 108, 46, 108, 97, 98, 101>>[j] \* CallerInputPage15260
    /\ \A j \in 1..16: CallerInputByte[244160 + j - 1] = <<108, 46, 110, 97, 109, 101, 44, 32, 110, 97, 109, 101, 44, 32, 97, 115>>[j] \* CallerInputPage15261
    /\ \A j \in 1..16: CallerInputByte[244176 + j - 1] = <<115, 105, 103, 110, 109, 101, 110, 116, 41, 32, 125, 10, 32, 32, 32, 32>>[j] \* CallerInputPage15262
    /\ \A j \in 1..16: CallerInputByte[244192 + j - 1] = <<32, 32, 125, 10, 32, 32, 32, 32, 32, 32, 108, 101, 116, 32, 108, 111>>[j] \* CallerInputPage15263
    /\ \A j \in 1..16: CallerInputByte[244208 + j - 1] = <<119, 101, 114, 101, 100, 32, 61, 32, 116, 114, 121, 32, 65, 108, 103, 111>>[j] \* CallerInputPage15264
    /\ \A j \in 1..16: CallerInputByte[244224 + j - 1] = <<114, 105, 116, 104, 109, 76, 111, 119, 101, 114, 101, 114, 46, 108, 111, 119>>[j] \* CallerInputPage15265
    /\ \A j \in 1..16: CallerInputByte[244240 + j - 1] = <<101, 114, 65, 116, 111, 109, 105, 99, 83, 116, 101, 112, 40, 115, 116, 101>>[j] \* CallerInputPage15266
    /\ \A j \in 1..16: CallerInputByte[244256 + j - 1] = <<112, 44, 32, 114, 101, 99, 111, 114, 100, 83, 99, 104, 101, 100, 117, 108>>[j] \* CallerInputPage15267
    /\ \A j \in 1..16: CallerInputByte[244272 + j - 1] = <<101, 100, 65, 115, 115, 105, 103, 110, 109, 101, 110, 116, 58, 32, 114, 101>>[j] \* CallerInputPage15268
    /\ \A j \in 1..16: CallerInputByte[244288 + j - 1] = <<99, 111, 114, 100, 41, 10, 32, 32, 32, 32, 32, 32, 116, 114, 121, 32>>[j] \* CallerInputPage15269
    /\ \A j \in 1..16: CallerInputByte[244304 + j - 1] = <<83, 116, 114, 97, 105, 103, 104, 116, 76, 105, 110, 101, 65, 115, 115, 105>>[j] \* CallerInputPage15270
    /\ \A j \in 1..16: CallerInputByte[244320 + j - 1] = <<103, 110, 109, 101, 110, 116, 67, 104, 101, 99, 107, 46, 118, 101, 114, 105>>[j] \* CallerInputPage15271
    /\ \A j \in 1..16: CallerInputByte[244336 + j - 1] = <<102, 121, 40, 115, 116, 101, 112, 44, 32, 108, 111, 119, 101, 114, 101, 100>>[j] \* CallerInputPage15272
    /\ \A j \in 1..16: CallerInputByte[244352 + j - 1] = <<58, 32, 108, 111, 119, 101, 114, 101, 100, 46, 97, 99, 116, 105, 111, 110>>[j] \* CallerInputPage15273
    /\ \A j \in 1..16: CallerInputByte[244368 + j - 1] = <<44, 10, 32, 32, 32, 32, 32, 32, 32, 32, 115, 116, 97, 116, 101, 82>>[j] \* CallerInputPage15274
    /\ \A j \in 1..16: CallerInputByte[244384 + j - 1] = <<111, 111, 116, 115, 58, 32, 83, 101, 116, 40, 118, 97, 114, 105, 97, 98>>[j] \* CallerInputPage15275
    /\ \A j \in 1..16: CallerInputByte[244400 + j - 1] = <<108, 101, 115, 46, 109, 97, 112, 40, 92, 46, 110, 97, 109, 101, 41, 41>>[j] \* CallerInputPage15276
    /\ \A j \in 1..16: CallerInputByte[244416 + j - 1] = <<41, 10, 32, 32, 32, 32, 32, 32, 97, 99, 116, 105, 111, 110, 115, 46>>[j] \* CallerInputPage15277
    /\ \A j \in 1..16: CallerInputByte[244432 + j - 1] = <<97, 112, 112, 101, 110, 100, 40, 46, 105, 110, 105, 116, 40, 110, 97, 109>>[j] \* CallerInputPage15278
    /\ \A j \in 1..16: CallerInputByte[244448 + j - 1] = <<101, 58, 32, 115, 116, 101, 112, 46, 109, 111, 100, 101, 108, 46, 108, 97>>[j] \* CallerInputPage15279
    /\ \A j \in 1..16: CallerInputByte[244464 + j - 1] = <<98, 101, 108, 46, 110, 97, 109, 101, 44, 32, 98, 111, 100, 121, 58, 32>>[j] \* CallerInputPage15280
    /\ \A j \in 1..16: CallerInputByte[244480 + j - 1] = <<108, 111, 119, 101, 114, 101, 100, 46, 97, 99, 116, 105, 111, 110, 44, 32>>[j] \* CallerInputPage15281
    /\ \A j \in 1..16: CallerInputByte[244496 + j - 1] = <<98, 105, 110, 100, 105, 110, 103, 115, 58, 32, 115, 116, 101, 112, 46, 98>>[j] \* CallerInputPage15282
    /\ \A j \in 1..16: CallerInputByte[244512 + j - 1] = <<105, 110, 100, 105, 110, 103, 115, 44, 10, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage15283
    /\ \A j \in 1..16: CallerInputByte[244528 + j - 1] = <<32, 105, 115, 84, 101, 114, 109, 105, 110, 97, 116, 105, 111, 110, 58, 32>>[j] \* CallerInputPage15284
    /\ \A j \in 1..16: CallerInputByte[244544 + j - 1] = <<102, 97, 108, 115, 101, 44, 32, 100, 105, 115, 112, 108, 97, 99, 101, 100>>[j] \* CallerInputPage15285
    /\ \A j \in 1..16: CallerInputByte[244560 + j - 1] = <<65, 115, 115, 105, 103, 110, 109, 101, 110, 116, 84, 97, 114, 103, 101, 116>>[j] \* CallerInputPage15286
    /\ \A j \in 1..16: CallerInputByte[244576 + j - 1] = <<115, 58, 32, 108, 111, 119, 101, 114, 101, 100, 46, 100, 105, 115, 112, 108>>[j] \* CallerInputPage15287
    /\ \A j \in 1..16: CallerInputByte[244592 + j - 1] = <<97, 99, 101, 100, 65, 115, 115, 105, 103, 110, 109, 101, 110, 116, 84, 97>>[j] \* CallerInputPage15288
    /\ \A j \in 1..16: CallerInputByte[244608 + j - 1] = <<114, 103, 101, 116, 115, 41, 41, 10, 32, 32, 32, 32, 32, 32, 105, 110>>[j] \* CallerInputPage15289

LOCAL THEOREM DirectFrameBytes239Matches == DirectFrameBytes239
    BY ONLY CallerInputPageBlock239AtFileOffsets, PTL DEF DirectFrameBytes239

LOCAL DirectFrameBytes242 ==
    /\ \A j \in 1..16: CallerInputByte[247568 + j - 1] = <<32, 125, 10, 10, 32, 32, 32, 32, 97, 99, 116, 105, 111, 110, 115, 32>>[j] \* CallerInputPage15474
    /\ \A j \in 1..16: CallerInputByte[247584 + j - 1] = <<61, 32, 116, 114, 121, 32, 97, 99, 116, 105, 111, 110, 115, 46, 109, 97>>[j] \* CallerInputPage15475
    /\ \A j \in 1..16: CallerInputByte[247600 + j - 1] = <<112, 32, 123, 32, 116, 114, 121, 32, 36, 48, 46, 99, 111, 109, 112, 108>>[j] \* CallerInputPage15476
    /\ \A j \in 1..16: CallerInputByte[247616 + j - 1] = <<101, 116, 105, 110, 103, 70, 114, 97, 109, 101, 40, 118, 97, 114, 105, 97>>[j] \* CallerInputPage15477
    /\ \A j \in 1..16: CallerInputByte[247632 + j - 1] = <<98, 108, 101, 115, 58, 32, 118, 97, 114, 105, 97, 98, 108, 101, 115, 41>>[j] \* CallerInputPage15478
    /\ \A j \in 1..16: CallerInputByte[247648 + j - 1] = <<32, 125, 10, 10, 32, 32, 32, 32, 102, 111, 114, 32, 97, 99, 116, 105>>[j] \* CallerInputPage15479
    /\ \A j \in 1..16: CallerInputByte[247664 + j - 1] = <<111, 110, 32, 105, 110, 32, 97, 99, 116, 105, 111, 110, 115, 32, 123, 10>>[j] \* CallerInputPage15480
    /\ \A j \in 1..16: CallerInputByte[247680 + j - 1] = <<32, 32, 32, 32, 32, 32, 116, 114, 121, 32, 65, 99, 116, 105, 111, 110>>[j] \* CallerInputPage15481
    /\ \A j \in 1..16: CallerInputByte[247696 + j - 1] = <<78, 111, 114, 109, 97, 108, 105, 122, 97, 116, 105, 111, 110, 46, 118, 101>>[j] \* CallerInputPage15482
    /\ \A j \in 1..16: CallerInputByte[247712 + j - 1] = <<114, 105, 102, 121, 67, 111, 109, 112, 108, 101, 116, 101, 40, 97, 99, 116>>[j] \* CallerInputPage15483
    /\ \A j \in 1..16: CallerInputByte[247728 + j - 1] = <<105, 111, 110, 46, 98, 111, 100, 121, 44, 32, 118, 97, 114, 105, 97, 98>>[j] \* CallerInputPage15484
    /\ \A j \in 1..16: CallerInputByte[247744 + j - 1] = <<108, 101, 115, 58, 32, 118, 97, 114, 105, 97, 98, 108, 101, 115, 44, 10>>[j] \* CallerInputPage15485
    /\ \A j \in 1..16: CallerInputByte[247760 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 97, 116, 58, 32, 34, 97, 99, 116>>[j] \* CallerInputPage15486
    /\ \A j \in 1..16: CallerInputByte[247776 + j - 1] = <<105, 111, 110, 115, 46, 92, 40, 97, 99, 116, 105, 111, 110, 46, 110, 97>>[j] \* CallerInputPage15487
    /\ \A j \in 1..16: CallerInputByte[247792 + j - 1] = <<109, 101, 41, 46, 98, 111, 100, 121, 34, 41, 10, 32, 32, 32, 32, 125>>[j] \* CallerInputPage15488

LOCAL THEOREM DirectFrameBytes242Matches == DirectFrameBytes242
    BY ONLY CallerInputPageBlock242AtFileOffsets, PTL DEF DirectFrameBytes242

LOCAL DirectFrameBytes243 ==
    /\ \A j \in 1..16: CallerInputByte[247808 + j - 1] = <<10, 10, 32, 32, 32, 32, 118, 97, 114, 32, 108, 111, 119, 101, 114, 101>>[j] \* CallerInputPage15489
    /\ \A j \in 1..16: CallerInputByte[247824 + j - 1] = <<100, 32, 61, 32, 84, 76, 65, 83, 112, 101, 99, 40, 10, 32, 32, 32>>[j] \* CallerInputPage15490
    /\ \A j \in 1..16: CallerInputByte[247840 + j - 1] = <<32, 32, 32, 110, 97, 109, 101, 58, 32, 110, 97, 109, 101, 44, 10, 32>>[j] \* CallerInputPage15491
    /\ \A j \in 1..16: CallerInputByte[247856 + j - 1] = <<32, 32, 32, 32, 32, 118, 97, 114, 105, 97, 98, 108, 101, 115, 58, 32>>[j] \* CallerInputPage15492
    /\ \A j \in 1..16: CallerInputByte[247872 + j - 1] = <<118, 97, 114, 105, 97, 98, 108, 101, 115, 44, 10, 32, 32, 32, 32, 32>>[j] \* CallerInputPage15493
    /\ \A j \in 1..16: CallerInputByte[247888 + j - 1] = <<32, 99, 111, 110, 115, 116, 97, 110, 116, 115, 58, 32, 99, 111, 110, 115>>[j] \* CallerInputPage15494
    /\ \A j \in 1..16: CallerInputByte[247904 + j - 1] = <<116, 97, 110, 116, 115, 44, 10, 32, 32, 32, 32, 32, 32, 102, 111, 114>>[j] \* CallerInputPage15495
    /\ \A j \in 1..16: CallerInputByte[247920 + j - 1] = <<109, 97, 108, 80, 97, 114, 97, 109, 101, 116, 101, 114, 115, 58, 32, 102>>[j] \* CallerInputPage15496
    /\ \A j \in 1..16: CallerInputByte[247936 + j - 1] = <<111, 114, 109, 97, 108, 80, 97, 114, 97, 109, 101, 116, 101, 114, 115, 44>>[j] \* CallerInputPage15497
    /\ \A j \in 1..16: CallerInputByte[247952 + j - 1] = <<10, 32, 32, 32, 32, 32, 32, 97, 99, 116, 105, 111, 110, 115, 58, 32>>[j] \* CallerInputPage15498
    /\ \A j \in 1..16: CallerInputByte[247968 + j - 1] = <<97, 99, 116, 105, 111, 110, 115, 44, 10, 32, 32, 32, 32, 32, 32, 105>>[j] \* CallerInputPage15499

LOCAL THEOREM DirectFrameBytes243Matches == DirectFrameBytes243
    BY ONLY CallerInputPageBlock243AtFileOffsets, PTL DEF DirectFrameBytes243

LOCAL DirectFrameBytes244 ==
    /\ \A j \in 1..16: CallerInputByte[249392 + j - 1] = <<101, 115, 115, 10, 32, 32, 32, 32, 108, 111, 119, 101, 114, 101, 100, 46>>[j] \* CallerInputPage15588
    /\ \A j \in 1..16: CallerInputByte[249408 + j - 1] = <<111, 114, 100, 101, 114, 101, 100, 73, 110, 116, 83, 111, 117, 114, 99, 101>>[j] \* CallerInputPage15589
    /\ \A j \in 1..16: CallerInputByte[249424 + j - 1] = <<67, 111, 109, 112, 111, 110, 101, 110, 116, 115, 32, 61, 32, 111, 114, 100>>[j] \* CallerInputPage15590
    /\ \A j \in 1..16: CallerInputByte[249440 + j - 1] = <<101, 114, 101, 100, 73, 110, 116, 83, 111, 117, 114, 99, 101, 67, 111, 109>>[j] \* CallerInputPage15591
    /\ \A j \in 1..16: CallerInputByte[249456 + j - 1] = <<112, 111, 110, 101, 110, 116, 115, 10, 32, 32, 32, 32, 114, 101, 116, 117>>[j] \* CallerInputPage15592
    /\ \A j \in 1..16: CallerInputByte[249472 + j - 1] = <<114, 110, 32, 108, 111, 119, 101, 114, 101, 100, 10, 32, 32, 125, 10, 10>>[j] \* CallerInputPage15593

LOCAL THEOREM DirectFrameBytes244Matches == DirectFrameBytes244
    BY ONLY CallerInputPageBlock244AtFileOffsets, PTL DEF DirectFrameBytes244

LOCAL DirectFrameBytes267 ==
    /\ \A j \in 1..16: CallerInputByte[272576 + j - 1] = <<10, 10, 32, 32, 112, 97, 99, 107, 97, 103, 101, 32, 105, 110, 105, 116>>[j] \* CallerInputPage17037
    /\ \A j \in 1..16: CallerInputByte[272592 + j - 1] = <<40, 10, 32, 32, 32, 32, 110, 97, 109, 101, 58, 32, 83, 116, 114, 105>>[j] \* CallerInputPage17038
    /\ \A j \in 1..16: CallerInputByte[272608 + j - 1] = <<110, 103, 44, 32, 118, 97, 114, 105, 97, 98, 108, 101, 115, 58, 32, 91>>[j] \* CallerInputPage17039
    /\ \A j \in 1..16: CallerInputByte[272624 + j - 1] = <<78, 97, 109, 101, 100, 86, 97, 114, 93, 44, 32, 99, 111, 110, 115, 116>>[j] \* CallerInputPage17040
    /\ \A j \in 1..16: CallerInputByte[272640 + j - 1] = <<97, 110, 116, 115, 58, 32, 91, 67, 111, 110, 115, 116, 97, 110, 116, 68>>[j] \* CallerInputPage17041
    /\ \A j \in 1..16: CallerInputByte[272656 + j - 1] = <<101, 99, 108, 93, 32, 61, 32, 91, 93, 44, 10, 32, 32, 32, 32, 102>>[j] \* CallerInputPage17042
    /\ \A j \in 1..16: CallerInputByte[272672 + j - 1] = <<111, 114, 109, 97, 108, 80, 97, 114, 97, 109, 101, 116, 101, 114, 115, 58>>[j] \* CallerInputPage17043
    /\ \A j \in 1..16: CallerInputByte[272688 + j - 1] = <<32, 91, 70, 111, 114, 109, 97, 108, 77, 111, 100, 117, 108, 101, 80, 97>>[j] \* CallerInputPage17044
    /\ \A j \in 1..16: CallerInputByte[272704 + j - 1] = <<114, 97, 109, 101, 116, 101, 114, 93, 32, 61, 32, 91, 93, 44, 10, 32>>[j] \* CallerInputPage17045
    /\ \A j \in 1..16: CallerInputByte[272720 + j - 1] = <<32, 32, 32, 97, 99, 116, 105, 111, 110, 115, 58, 32, 91, 78, 97, 109>>[j] \* CallerInputPage17046
    /\ \A j \in 1..16: CallerInputByte[272736 + j - 1] = <<101, 100, 65, 99, 116, 105, 111, 110, 93, 44, 32, 105, 110, 118, 97, 114>>[j] \* CallerInputPage17047
    /\ \A j \in 1..16: CallerInputByte[272752 + j - 1] = <<105, 97, 110, 116, 115, 58, 32, 91, 78, 97, 109, 101, 100, 83, 116, 97>>[j] \* CallerInputPage17048
    /\ \A j \in 1..16: CallerInputByte[272768 + j - 1] = <<116, 101, 80, 114, 101, 100, 105, 99, 97, 116, 101, 93, 44, 32, 114, 101>>[j] \* CallerInputPage17049
    /\ \A j \in 1..16: CallerInputByte[272784 + j - 1] = <<97, 99, 104, 97, 98, 105, 108, 105, 116, 121, 80, 114, 111, 112, 101, 114>>[j] \* CallerInputPage17050
    /\ \A j \in 1..16: CallerInputByte[272800 + j - 1] = <<116, 105, 101, 115, 58, 32, 91, 78, 97, 109, 101, 100, 83, 116, 97, 116>>[j] \* CallerInputPage17051
    /\ \A j \in 1..16: CallerInputByte[272816 + j - 1] = <<101, 80, 114, 101, 100, 105, 99, 97, 116, 101, 93, 32, 61, 32, 91, 93>>[j] \* CallerInputPage17052
    /\ \A j \in 1..16: CallerInputByte[272832 + j - 1] = <<44, 32, 116, 101, 109, 112, 111, 114, 97, 108, 80, 114, 111, 112, 101, 114>>[j] \* CallerInputPage17053
    /\ \A j \in 1..16: CallerInputByte[272848 + j - 1] = <<116, 105, 101, 115, 58, 32, 91, 78, 97, 109, 101, 100, 84, 101, 109, 112>>[j] \* CallerInputPage17054
    /\ \A j \in 1..16: CallerInputByte[272864 + j - 1] = <<111, 114, 97, 108, 93, 32, 61, 32, 91, 93, 44, 10, 32, 32, 32, 32>>[j] \* CallerInputPage17055
    /\ \A j \in 1..16: CallerInputByte[272880 + j - 1] = <<102, 97, 105, 114, 110, 101, 115, 115, 58, 32, 91, 70, 97, 105, 114, 110>>[j] \* CallerInputPage17056
    /\ \A j \in 1..16: CallerInputByte[272896 + j - 1] = <<101, 115, 115, 67, 111, 110, 100, 105, 116, 105, 111, 110, 93, 32, 61, 32>>[j] \* CallerInputPage17057
    /\ \A j \in 1..16: CallerInputByte[272912 + j - 1] = <<91, 93, 44, 32, 97, 115, 115, 117, 109, 112, 116, 105, 111, 110, 115, 58>>[j] \* CallerInputPage17058
    /\ \A j \in 1..16: CallerInputByte[272928 + j - 1] = <<32, 91, 77, 111, 100, 101, 108, 80, 114, 101, 100, 105, 99, 97, 116, 101>>[j] \* CallerInputPage17059
    /\ \A j \in 1..16: CallerInputByte[272944 + j - 1] = <<67, 108, 97, 117, 115, 101, 93, 32, 61, 32, 91, 93, 44, 32, 99, 104>>[j] \* CallerInputPage17060
    /\ \A j \in 1..16: CallerInputByte[272960 + j - 1] = <<101, 99, 107, 68, 101, 97, 100, 108, 111, 99, 107, 58, 32, 66, 111, 111>>[j] \* CallerInputPage17061
    /\ \A j \in 1..16: CallerInputByte[272976 + j - 1] = <<108, 32, 61, 32, 116, 114, 117, 101, 44, 10, 32, 32, 32, 32, 101, 120>>[j] \* CallerInputPage17062
    /\ \A j \in 1..16: CallerInputByte[272992 + j - 1] = <<116, 101, 110, 100, 115, 77, 111, 100, 117, 108, 101, 115, 58, 32, 91, 83>>[j] \* CallerInputPage17063
    /\ \A j \in 1..16: CallerInputByte[273008 + j - 1] = <<116, 97, 110, 100, 97, 114, 100, 77, 111, 100, 117, 108, 101, 93, 32, 61>>[j] \* CallerInputPage17064
    /\ \A j \in 1..16: CallerInputByte[273024 + j - 1] = <<32, 91, 46, 105, 110, 116, 101, 103, 101, 114, 115, 93, 44, 10, 32, 32>>[j] \* CallerInputPage17065
    /\ \A j \in 1..16: CallerInputByte[273040 + j - 1] = <<32, 32, 99, 111, 110, 115, 116, 114, 97, 105, 110, 116, 115, 58, 32, 91>>[j] \* CallerInputPage17066
    /\ \A j \in 1..16: CallerInputByte[273056 + j - 1] = <<77, 111, 100, 101, 108, 80, 114, 101, 100, 105, 99, 97, 116, 101, 67, 108>>[j] \* CallerInputPage17067
    /\ \A j \in 1..16: CallerInputByte[273072 + j - 1] = <<97, 117, 115, 101, 93, 32, 61, 32, 91, 93, 44, 10, 32, 32, 32, 32>>[j] \* CallerInputPage17068
    /\ \A j \in 1..16: CallerInputByte[273088 + j - 1] = <<114, 101, 99, 117, 114, 115, 105, 118, 101, 70, 117, 110, 99, 115, 58, 32>>[j] \* CallerInputPage17069
    /\ \A j \in 1..16: CallerInputByte[273104 + j - 1] = <<91, 82, 101, 99, 117, 114, 115, 105, 118, 101, 70, 117, 110, 99, 93, 32>>[j] \* CallerInputPage17070
    /\ \A j \in 1..16: CallerInputByte[273120 + j - 1] = <<61, 32, 91, 93, 44, 10, 32, 32, 32, 32, 102, 111, 114, 109, 97, 108>>[j] \* CallerInputPage17071
    /\ \A j \in 1..16: CallerInputByte[273136 + j - 1] = <<79, 112, 101, 114, 97, 116, 111, 114, 68, 101, 102, 105, 110, 105, 116, 105>>[j] \* CallerInputPage17072
    /\ \A j \in 1..16: CallerInputByte[273152 + j - 1] = <<111, 110, 115, 58, 32, 91, 70, 111, 114, 109, 97, 108, 79, 112, 101, 114>>[j] \* CallerInputPage17073
    /\ \A j \in 1..16: CallerInputByte[273168 + j - 1] = <<97, 116, 111, 114, 68, 101, 102, 105, 110, 105, 116, 105, 111, 110, 93, 32>>[j] \* CallerInputPage17074
    /\ \A j \in 1..16: CallerInputByte[273184 + j - 1] = <<61, 32, 91, 93, 44, 32, 105, 109, 112, 111, 114, 116, 115, 58, 32, 91>>[j] \* CallerInputPage17075
    /\ \A j \in 1..16: CallerInputByte[273200 + j - 1] = <<84, 76, 65, 83, 112, 101, 99, 93, 32, 61, 32, 91, 93, 44, 10, 32>>[j] \* CallerInputPage17076
    /\ \A j \in 1..16: CallerInputByte[273216 + j - 1] = <<32, 32, 32, 105, 109, 112, 111, 114, 116, 67, 111, 110, 102, 105, 103, 117>>[j] \* CallerInputPage17077
    /\ \A j \in 1..16: CallerInputByte[273232 + j - 1] = <<114, 97, 116, 105, 111, 110, 115, 58, 32, 91, 70, 111, 114, 109, 97, 108>>[j] \* CallerInputPage17078
    /\ \A j \in 1..16: CallerInputByte[273248 + j - 1] = <<77, 111, 100, 117, 108, 101, 67, 111, 110, 102, 105, 103, 117, 114, 97, 116>>[j] \* CallerInputPage17079
    /\ \A j \in 1..16: CallerInputByte[273264 + j - 1] = <<105, 111, 110, 93, 32, 61, 32, 91, 93, 44, 10, 32, 32, 32, 32, 109>>[j] \* CallerInputPage17080
    /\ \A j \in 1..16: CallerInputByte[273280 + j - 1] = <<111, 100, 117, 108, 101, 73, 110, 115, 116, 97, 110, 99, 101, 115, 58, 32>>[j] \* CallerInputPage17081
    /\ \A j \in 1..16: CallerInputByte[273296 + j - 1] = <<91, 70, 111, 114, 109, 97, 108, 77, 111, 100, 117, 108, 101, 73, 110, 115>>[j] \* CallerInputPage17082
    /\ \A j \in 1..16: CallerInputByte[273312 + j - 1] = <<116, 97, 110, 99, 101, 93, 32, 61, 32, 91, 93, 44, 32, 114, 101, 102>>[j] \* CallerInputPage17083
    /\ \A j \in 1..16: CallerInputByte[273328 + j - 1] = <<105, 110, 101, 109, 101, 110, 116, 115, 58, 32, 91, 82, 101, 102, 105, 110>>[j] \* CallerInputPage17084
    /\ \A j \in 1..16: CallerInputByte[273344 + j - 1] = <<101, 109, 101, 110, 116, 68, 101, 99, 108, 93, 32, 61, 32, 91, 93, 44>>[j] \* CallerInputPage17085
    /\ \A j \in 1..16: CallerInputByte[273360 + j - 1] = <<32, 115, 121, 109, 109, 101, 116, 114, 121, 83, 101, 116, 115, 58, 32, 91>>[j] \* CallerInputPage17086
    /\ \A j \in 1..16: CallerInputByte[273376 + j - 1] = <<83, 121, 109, 109, 101, 116, 114, 121, 83, 101, 116, 93, 32, 61, 32, 91>>[j] \* CallerInputPage17087
    /\ \A j \in 1..16: CallerInputByte[273392 + j - 1] = <<93, 44, 10, 32, 32, 32, 32, 115, 111, 117, 114, 99, 101, 65, 108, 103>>[j] \* CallerInputPage17088

LOCAL THEOREM DirectFrameBytes267Matches == DirectFrameBytes267
    BY ONLY CallerInputPageBlock267AtFileOffsets, PTL DEF DirectFrameBytes267

LOCAL DirectFrameBytes268 ==
    /\ \A j \in 1..16: CallerInputByte[273408 + j - 1] = <<111, 114, 105, 116, 104, 109, 115, 58, 32, 91, 65, 108, 103, 111, 114, 105>>[j] \* CallerInputPage17089
    /\ \A j \in 1..16: CallerInputByte[273424 + j - 1] = <<116, 104, 109, 93, 32, 61, 32, 91, 93, 10, 32, 32, 41, 32, 123, 10>>[j] \* CallerInputPage17090
    /\ \A j \in 1..16: CallerInputByte[273440 + j - 1] = <<32, 32, 32, 32, 115, 101, 108, 102, 46, 110, 97, 109, 101, 32, 61, 32>>[j] \* CallerInputPage17091
    /\ \A j \in 1..16: CallerInputByte[273456 + j - 1] = <<110, 97, 109, 101, 10, 32, 32, 32, 32, 115, 101, 108, 102, 46, 118, 97>>[j] \* CallerInputPage17092
    /\ \A j \in 1..16: CallerInputByte[273472 + j - 1] = <<114, 105, 97, 98, 108, 101, 115, 32, 61, 32, 118, 97, 114, 105, 97, 98>>[j] \* CallerInputPage17093
    /\ \A j \in 1..16: CallerInputByte[273488 + j - 1] = <<108, 101, 115, 10, 32, 32, 32, 32, 115, 101, 108, 102, 46, 99, 111, 110>>[j] \* CallerInputPage17094
    /\ \A j \in 1..16: CallerInputByte[273504 + j - 1] = <<115, 116, 97, 110, 116, 115, 32, 61, 32, 99, 111, 110, 115, 116, 97, 110>>[j] \* CallerInputPage17095
    /\ \A j \in 1..16: CallerInputByte[273520 + j - 1] = <<116, 115, 10, 32, 32, 32, 32, 115, 101, 108, 102, 46, 102, 111, 114, 109>>[j] \* CallerInputPage17096
    /\ \A j \in 1..16: CallerInputByte[273536 + j - 1] = <<97, 108, 80, 97, 114, 97, 109, 101, 116, 101, 114, 115, 32, 61, 32, 102>>[j] \* CallerInputPage17097
    /\ \A j \in 1..16: CallerInputByte[273552 + j - 1] = <<111, 114, 109, 97, 108, 80, 97, 114, 97, 109, 101, 116, 101, 114, 115, 10>>[j] \* CallerInputPage17098
    /\ \A j \in 1..16: CallerInputByte[273568 + j - 1] = <<32, 32, 32, 32, 115, 101, 108, 102, 46, 97, 99, 116, 105, 111, 110, 115>>[j] \* CallerInputPage17099
    /\ \A j \in 1..16: CallerInputByte[273584 + j - 1] = <<32, 61, 32, 97, 99, 116, 105, 111, 110, 115, 10, 32, 32, 32, 32, 115>>[j] \* CallerInputPage17100

LOCAL THEOREM DirectFrameBytes268Matches == DirectFrameBytes268
    BY ONLY CallerInputPageBlock268AtFileOffsets, PTL DEF DirectFrameBytes268

DirectFrameCallerSource == DirectFrameBytes239 /\ DirectFrameBytes242 /\ DirectFrameBytes243 /\ DirectFrameBytes244 /\ DirectFrameBytes267 /\ DirectFrameBytes268

THEOREM RecognizedDirectFrameCaller == DirectFrameCallerSource
    BY ONLY DirectFrameBytes239Matches, DirectFrameBytes242Matches, DirectFrameBytes243Matches, DirectFrameBytes244Matches, DirectFrameBytes267Matches, DirectFrameBytes268Matches DEF DirectFrameCallerSource


\* Normal return of loweredSourceModel's map, frame check, and TLASpec.init
\* for the selected action. Other actions and independent checks are outside
\* this projection.
PublishedFrameBody(completed,FrameAccept(_)) ==
    IF DirectFrameCallerSource /\ FrameAccept(completed)
    THEN completed ELSE "frame normalization rejected"

\* The actual lowerAtomicStep result is registered with the same .action.
\* CompleteTerminal is the actual visit after the leading definition chain.
\* Accept denotes normal return from the source and normalization checks.
DirectAssignmentFrameReturn(lowered,count,CompleteTerminal(_),Accept(_,_),FrameAccept(_)) ==
    LET source == lowered.action
        completed == ActualScalarFrameCompletion(source,count,CompleteTerminal)
    IN IF DirectFrameCallerSource /\ GuardedFrameSource /\ source.kind # "existsAction"
          /\ Accept(source,completed)
       THEN PublishedFrameBody(completed,FrameAccept)
       ELSE "frame normalization rejected"

THEOREM TheReturnedDirectBlockRetainsItsEntireDefinitionColumn ==
    ASSUME NEW lowered, NEW source, NEW count \in Nat,
           NEW CompleteTerminal(_), NEW Accept(_,_), NEW FrameAccept(_),
           lowered.action.kind # "existsAction",
           SourceFrameDefinitionPrefix(lowered.action,source,count),
           DirectAssignmentFrameReturn(lowered,count,CompleteTerminal,Accept,FrameAccept)
               # "frame normalization rejected"
    PROVE \E column :
            /\ SourceAssignmentEntry(
                   DirectAssignmentFrameReturn(lowered,count,CompleteTerminal,Accept,FrameAccept),column,count,0)
            /\ \A i \in 1..count :
                  /\ column[i].name=source[i].name /\ column[i].value=source[i].value
PROOF
<1>. DEFINE completed == DirectAssignmentFrameReturn(lowered,count,CompleteTerminal,Accept,FrameAccept)
            terminal == CompleteTerminal(source[count+1])
            column == ScalarFrameDefinitionColumn(lowered.action,count,terminal)
<1>returned. completed=ActualScalarFrameCompletion(lowered.action,count,CompleteTerminal)
    BY ONLY (DirectAssignmentFrameReturn(lowered,count,CompleteTerminal,Accept,FrameAccept)
                 # "frame normalization rejected"),SMT
        DEF completed,DirectAssignmentFrameReturn,PublishedFrameBody
<1>each. /\ ScalarFrameTerminalInput(lowered.action,count)=source[count+1]
         /\ DOMAIN column=1..(count+1)
         /\ column[count+1]=terminal
         /\ \A i \in 1..count :
               column[i]=[kind |-> "define", name |-> source[i].name,
                           value |-> source[i].value, body |-> column[i+1]]
    BY ONLY (count \in Nat),SourceFrameDefinitionPrefix(lowered.action,source,count),
        TheSingletonFrameCompletionRetainsEveryDefinitionAndItsOrder,IsaM("blast"),SMT DEF column
<1>head. column[1]=completed
    BY ONLY <1>returned,<1>each,RecognizedGuardedFrameOperations,SMT
        DEF column,terminal,ActualScalarFrameCompletion
<1>shape. SourceAssignmentEntry(completed,column,count,0)
    BY ONLY <1>head,<1>each,IsaM("simp"),SMT
        DEF SourceAssignmentEntry,CompiledFrameEntryPrefix,CompiledFrameEntryBody,CompiledFrameDefinitionColumn
<1>payload. \A i \in 1..count :
                /\ column[i].name=source[i].name /\ column[i].value=source[i].value
    BY ONLY <1>each,IsaM("simp"),SMT
<1>. WITNESS column
<1>. QED BY ONLY <1>shape,<1>payload DEF completed
====
