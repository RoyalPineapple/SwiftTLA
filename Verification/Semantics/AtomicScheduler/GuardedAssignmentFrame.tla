---- MODULE GuardedAssignmentFrame ----
EXTENDS TLAPS, Integers, Sequences, NaturalsInduction, CallerInputPageBlock176, CallerInputPageBlock177, CallerInputPageBlock179, CallerInputPageBlock209, CallerInputPageBlock210, CallerInputPageBlock211, CallerInputPageBlock219, CallerInputPageBlock220, CallerInputPageBlock221, CallerInputPageBlock222, CallerInputPageBlock223, CallerInputPageBlock231, CallerInputPageBlock232

LOCAL GuardedFrameBytes176 ==
    /\ \A j \in 1..16: CallerInputByte[179392 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 108, 101, 116, 32, 115, 116>>[j] \* CallerInputPage11213
    /\ \A j \in 1..16: CallerInputByte[179408 + j - 1] = <<97, 116, 101, 109, 101, 110, 116, 115, 32, 61, 32, 108, 111, 119, 101, 114>>[j] \* CallerInputPage11214
    /\ \A j \in 1..16: CallerInputByte[179424 + j - 1] = <<40, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage11215
    /\ \A j \in 1..16: CallerInputByte[179440 + j - 1] = <<32, 32, 97, 116, 111, 109, 105, 99, 46, 115, 116, 97, 116, 101, 109, 101>>[j] \* CallerInputPage11216
    /\ \A j \in 1..16: CallerInputByte[179456 + j - 1] = <<110, 116, 115, 44, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage11217
    /\ \A j \in 1..16: CallerInputByte[179472 + j - 1] = <<32, 32, 32, 32, 32, 112, 114, 111, 99, 101, 115, 115, 76, 111, 99, 97>>[j] \* CallerInputPage11218
    /\ \A j \in 1..16: CallerInputByte[179488 + j - 1] = <<108, 82, 111, 111, 116, 115, 58, 32, 110, 105, 108, 44, 10, 32, 32, 32>>[j] \* CallerInputPage11219
    /\ \A j \in 1..16: CallerInputByte[179504 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 112, 114, 111>>[j] \* CallerInputPage11220
    /\ \A j \in 1..16: CallerInputByte[179520 + j - 1] = <<99, 101, 100, 117, 114, 101, 115, 58, 32, 112, 114, 111, 99, 101, 100, 117>>[j] \* CallerInputPage11221
    /\ \A j \in 1..16: CallerInputByte[179536 + j - 1] = <<114, 101, 115, 44, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage11222
    /\ \A j \in 1..16: CallerInputByte[179552 + j - 1] = <<32, 32, 32, 32, 32, 111, 119, 110, 101, 114, 58, 32, 111, 119, 110, 101>>[j] \* CallerInputPage11223
    /\ \A j \in 1..16: CallerInputByte[179568 + j - 1] = <<114, 44, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage11224
    /\ \A j \in 1..16: CallerInputByte[179584 + j - 1] = <<32, 32, 32, 110, 101, 120, 116, 76, 97, 98, 101, 108, 58, 32, 99, 111>>[j] \* CallerInputPage11225
    /\ \A j \in 1..16: CallerInputByte[179600 + j - 1] = <<110, 116, 105, 110, 117, 97, 116, 105, 111, 110, 44, 10, 32, 32, 32, 32>>[j] \* CallerInputPage11226
    /\ \A j \in 1..16: CallerInputByte[179616 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 99, 111, 110, 116>>[j] \* CallerInputPage11227
    /\ \A j \in 1..16: CallerInputByte[179632 + j - 1] = <<114, 111, 108, 58, 32, 99, 111, 110, 116, 114, 111, 108, 44, 10, 32, 32>>[j] \* CallerInputPage11228
    /\ \A j \in 1..16: CallerInputByte[179648 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 99, 111>>[j] \* CallerInputPage11229
    /\ \A j \in 1..16: CallerInputByte[179664 + j - 1] = <<109, 112, 108, 101, 116, 105, 111, 110, 58, 32, 110, 101, 101, 100, 115, 80>>[j] \* CallerInputPage11230
    /\ \A j \in 1..16: CallerInputByte[179680 + j - 1] = <<114, 111, 103, 114, 97, 109, 67, 111, 117, 110, 116, 101, 114, 32, 63, 32>>[j] \* CallerInputPage11231
    /\ \A j \in 1..16: CallerInputByte[179696 + j - 1] = <<115, 101, 113, 117, 101, 110, 116, 105, 97, 108, 84, 114, 97, 110, 115, 102>>[j] \* CallerInputPage11232
    /\ \A j \in 1..16: CallerInputByte[179712 + j - 1] = <<101, 114, 40, 116, 111, 58, 32, 99, 111, 110, 116, 105, 110, 117, 97, 116>>[j] \* CallerInputPage11233
    /\ \A j \in 1..16: CallerInputByte[179728 + j - 1] = <<105, 111, 110, 41, 32, 58, 32, 110, 105, 108, 10, 32, 32, 32, 32, 32>>[j] \* CallerInputPage11234
    /\ \A j \in 1..16: CallerInputByte[179744 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 41, 10, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage11235
    /\ \A j \in 1..16: CallerInputByte[179760 + j - 1] = <<32, 32, 32, 32, 32, 108, 101, 116, 32, 98, 111, 100, 121, 58, 32, 65>>[j] \* CallerInputPage11236
    /\ \A j \in 1..16: CallerInputByte[179776 + j - 1] = <<99, 116, 105, 111, 110, 69, 120, 112, 114, 10, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage11237
    /\ \A j \in 1..16: CallerInputByte[179792 + j - 1] = <<32, 32, 32, 32, 32, 32, 105, 102, 32, 110, 101, 101, 100, 115, 80, 114>>[j] \* CallerInputPage11238
    /\ \A j \in 1..16: CallerInputByte[179808 + j - 1] = <<111, 103, 114, 97, 109, 67, 111, 117, 110, 116, 101, 114, 44, 32, 108, 101>>[j] \* CallerInputPage11239
    /\ \A j \in 1..16: CallerInputByte[179824 + j - 1] = <<116, 32, 99, 111, 110, 100, 105, 116, 105, 111, 110, 32, 61, 32, 97, 116>>[j] \* CallerInputPage11240
    /\ \A j \in 1..16: CallerInputByte[179840 + j - 1] = <<111, 109, 105, 99, 46, 108, 111, 111, 112, 67, 111, 110, 100, 105, 116, 105>>[j] \* CallerInputPage11241
    /\ \A j \in 1..16: CallerInputByte[179856 + j - 1] = <<111, 110, 32, 123, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage11242
    /\ \A j \in 1..16: CallerInputByte[179872 + j - 1] = <<32, 32, 32, 32, 32, 98, 111, 100, 121, 32, 61, 32, 46, 105, 102, 69>>[j] \* CallerInputPage11243
    /\ \A j \in 1..16: CallerInputByte[179888 + j - 1] = <<108, 115, 101, 40, 99, 111, 110, 100, 105, 116, 105, 111, 110, 44, 32, 115>>[j] \* CallerInputPage11244
    /\ \A j \in 1..16: CallerInputByte[179904 + j - 1] = <<116, 97, 116, 101, 109, 101, 110, 116, 115, 46, 97, 99, 116, 105, 111, 110>>[j] \* CallerInputPage11245
    /\ \A j \in 1..16: CallerInputByte[179920 + j - 1] = <<44, 32, 115, 101, 113, 117, 101, 110, 116, 105, 97, 108, 84, 114, 97, 110>>[j] \* CallerInputPage11246
    /\ \A j \in 1..16: CallerInputByte[179936 + j - 1] = <<115, 102, 101, 114, 40, 116, 111, 58, 32, 110, 101, 120, 116, 76, 97, 98>>[j] \* CallerInputPage11247
    /\ \A j \in 1..16: CallerInputByte[179952 + j - 1] = <<101, 108, 41, 41, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage11248
    /\ \A j \in 1..16: CallerInputByte[179968 + j - 1] = <<32, 125, 32, 101, 108, 115, 101, 32, 123, 10, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage11249
    /\ \A j \in 1..16: CallerInputByte[179984 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 98, 111, 100, 121, 32, 61>>[j] \* CallerInputPage11250
    /\ \A j \in 1..16: CallerInputByte[180000 + j - 1] = <<32, 115, 116, 97, 116, 101, 109, 101, 110, 116, 115, 46, 97, 99, 116, 105>>[j] \* CallerInputPage11251
    /\ \A j \in 1..16: CallerInputByte[180016 + j - 1] = <<111, 110, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 125>>[j] \* CallerInputPage11252
    /\ \A j \in 1..16: CallerInputByte[180032 + j - 1] = <<10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 108, 101, 116>>[j] \* CallerInputPage11253
    /\ \A j \in 1..16: CallerInputByte[180048 + j - 1] = <<32, 103, 117, 97, 114, 100, 101, 100, 32, 61, 32, 110, 101, 101, 100, 115>>[j] \* CallerInputPage11254
    /\ \A j \in 1..16: CallerInputByte[180064 + j - 1] = <<80, 114, 111, 103, 114, 97, 109, 67, 111, 117, 110, 116, 101, 114, 10, 32>>[j] \* CallerInputPage11255
    /\ \A j \in 1..16: CallerInputByte[180080 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 63>>[j] \* CallerInputPage11256
    /\ \A j \in 1..16: CallerInputByte[180096 + j - 1] = <<32, 46, 97, 110, 100, 40, 46, 103, 117, 97, 114, 100, 95, 40, 46, 101>>[j] \* CallerInputPage11257
    /\ \A j \in 1..16: CallerInputByte[180112 + j - 1] = <<113, 117, 97, 108, 40, 46, 112, 114, 111, 103, 114, 97, 109, 67, 111, 117>>[j] \* CallerInputPage11258
    /\ \A j \in 1..16: CallerInputByte[180128 + j - 1] = <<110, 116, 101, 114, 44, 32, 99, 111, 110, 116, 114, 111, 108, 46, 108, 111>>[j] \* CallerInputPage11259
    /\ \A j \in 1..16: CallerInputByte[180144 + j - 1] = <<99, 97, 116, 105, 111, 110, 40, 97, 116, 111, 109, 105, 99, 46, 108, 97>>[j] \* CallerInputPage11260
    /\ \A j \in 1..16: CallerInputByte[180160 + j - 1] = <<98, 101, 108, 46, 110, 97, 109, 101, 41, 41, 41, 44, 32, 98, 111, 100>>[j] \* CallerInputPage11261
    /\ \A j \in 1..16: CallerInputByte[180176 + j - 1] = <<121, 41, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage11262
    /\ \A j \in 1..16: CallerInputByte[180192 + j - 1] = <<32, 32, 32, 58, 32, 98, 111, 100, 121, 10, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage11263
    /\ \A j \in 1..16: CallerInputByte[180208 + j - 1] = <<32, 32, 32, 32, 32, 32, 97, 99, 116, 105, 111, 110, 115, 46, 97, 112>>[j] \* CallerInputPage11264

LOCAL THEOREM GuardedFrameBytes176Matches == GuardedFrameBytes176
    BY ONLY CallerInputPageBlock176AtFileOffsets, PTL DEF GuardedFrameBytes176

LOCAL GuardedFrameBytes177 ==
    /\ \A j \in 1..16: CallerInputByte[180224 + j - 1] = <<112, 101, 110, 100, 40, 116, 114, 121, 32, 78, 97, 109, 101, 100, 65, 99>>[j] \* CallerInputPage11265
    /\ \A j \in 1..16: CallerInputByte[180240 + j - 1] = <<116, 105, 111, 110, 40, 110, 97, 109, 101, 58, 32, 108, 97, 98, 101, 108>>[j] \* CallerInputPage11266
    /\ \A j \in 1..16: CallerInputByte[180256 + j - 1] = <<44, 32, 98, 111, 100, 121, 58, 32, 103, 117, 97, 114, 100, 101, 100, 44>>[j] \* CallerInputPage11267
    /\ \A j \in 1..16: CallerInputByte[180272 + j - 1] = <<32, 105, 115, 84, 101, 114, 109, 105, 110, 97, 116, 105, 111, 110, 58, 32>>[j] \* CallerInputPage11268
    /\ \A j \in 1..16: CallerInputByte[180288 + j - 1] = <<102, 97, 108, 115, 101, 44, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage11269
    /\ \A j \in 1..16: CallerInputByte[180304 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 100, 105, 115, 112, 108, 97, 99, 101, 100>>[j] \* CallerInputPage11270
    /\ \A j \in 1..16: CallerInputByte[180320 + j - 1] = <<65, 115, 115, 105, 103, 110, 109, 101, 110, 116, 84, 97, 114, 103, 101, 116>>[j] \* CallerInputPage11271
    /\ \A j \in 1..16: CallerInputByte[180336 + j - 1] = <<115, 58, 32, 97, 116, 111, 109, 105, 99, 46, 100, 105, 115, 112, 108, 97>>[j] \* CallerInputPage11272
    /\ \A j \in 1..16: CallerInputByte[180352 + j - 1] = <<99, 101, 100, 65, 115, 115, 105, 103, 110, 109, 101, 110, 116, 84, 97, 114>>[j] \* CallerInputPage11273
    /\ \A j \in 1..16: CallerInputByte[180368 + j - 1] = <<103, 101, 116, 115, 41, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage11274
    /\ \A j \in 1..16: CallerInputByte[180384 + j - 1] = <<32, 32, 32, 32, 32, 32, 46, 99, 111, 109, 112, 108, 101, 116, 105, 110>>[j] \* CallerInputPage11275
    /\ \A j \in 1..16: CallerInputByte[180400 + j - 1] = <<103, 70, 114, 97, 109, 101, 40, 118, 97, 114, 105, 97, 98, 108, 101, 115>>[j] \* CallerInputPage11276
    /\ \A j \in 1..16: CallerInputByte[180416 + j - 1] = <<58, 32, 118, 97, 114, 105, 97, 98, 108, 101, 115, 44, 32, 112, 114, 101>>[j] \* CallerInputPage11277
    /\ \A j \in 1..16: CallerInputByte[180432 + j - 1] = <<115, 101, 114, 118, 105, 110, 103, 79, 117, 116, 101, 114, 68, 111, 109, 97>>[j] \* CallerInputPage11278
    /\ \A j \in 1..16: CallerInputByte[180448 + j - 1] = <<105, 110, 58, 32, 102, 97, 108, 115, 101, 41, 41, 10, 32, 32, 32, 32>>[j] \* CallerInputPage11279
    /\ \A j \in 1..16: CallerInputByte[180464 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 108, 101, 116, 32, 97, 116, 83, 116>>[j] \* CallerInputPage11280
    /\ \A j \in 1..16: CallerInputByte[180480 + j - 1] = <<101, 112, 32, 61, 32, 83, 116, 97, 116, 101, 69, 120, 112, 114, 46, 101>>[j] \* CallerInputPage11281

LOCAL THEOREM GuardedFrameBytes177Matches == GuardedFrameBytes177
    BY ONLY CallerInputPageBlock177AtFileOffsets, PTL DEF GuardedFrameBytes177

LOCAL GuardedFrameBytes179 ==
    /\ \A j \in 1..16: CallerInputByte[182832 + j - 1] = <<32, 125, 10, 10, 32, 32, 32, 32, 112, 114, 105, 118, 97, 116, 101, 32>>[j] \* CallerInputPage11428
    /\ \A j \in 1..16: CallerInputByte[182848 + j - 1] = <<115, 116, 97, 116, 105, 99, 32, 102, 117, 110, 99, 32, 115, 101, 113, 117>>[j] \* CallerInputPage11429
    /\ \A j \in 1..16: CallerInputByte[182864 + j - 1] = <<101, 110, 116, 105, 97, 108, 84, 114, 97, 110, 115, 102, 101, 114, 40, 116>>[j] \* CallerInputPage11430
    /\ \A j \in 1..16: CallerInputByte[182880 + j - 1] = <<111, 32, 108, 111, 99, 97, 116, 105, 111, 110, 58, 32, 83, 116, 97, 116>>[j] \* CallerInputPage11431
    /\ \A j \in 1..16: CallerInputByte[182896 + j - 1] = <<101, 69, 120, 112, 114, 41, 32, 45, 62, 32, 65, 99, 116, 105, 111, 110>>[j] \* CallerInputPage11432
    /\ \A j \in 1..16: CallerInputByte[182912 + j - 1] = <<69, 120, 112, 114, 32, 123, 10, 32, 32, 32, 32, 32, 32, 32, 32, 46>>[j] \* CallerInputPage11433
    /\ \A j \in 1..16: CallerInputByte[182928 + j - 1] = <<97, 115, 115, 105, 103, 110, 40, 46, 112, 114, 111, 103, 114, 97, 109, 67>>[j] \* CallerInputPage11434
    /\ \A j \in 1..16: CallerInputByte[182944 + j - 1] = <<111, 117, 110, 116, 101, 114, 44, 32, 108, 111, 99, 97, 116, 105, 111, 110>>[j] \* CallerInputPage11435
    /\ \A j \in 1..16: CallerInputByte[182960 + j - 1] = <<41, 10, 32, 32, 32, 32, 125, 10, 10, 32, 32, 32, 32, 112, 114, 105>>[j] \* CallerInputPage11436

LOCAL THEOREM GuardedFrameBytes179Matches == GuardedFrameBytes179
    BY ONLY CallerInputPageBlock179AtFileOffsets, PTL DEF GuardedFrameBytes179

LOCAL GuardedFrameBytes209 ==
    /\ \A j \in 1..16: CallerInputByte[213520 + j - 1] = <<32, 32, 32, 32, 102, 117, 110, 99, 32, 99, 111, 109, 112, 108, 101, 116>>[j] \* CallerInputPage13346
    /\ \A j \in 1..16: CallerInputByte[213536 + j - 1] = <<105, 110, 103, 70, 114, 97, 109, 101, 40, 118, 97, 114, 105, 97, 98, 108>>[j] \* CallerInputPage13347
    /\ \A j \in 1..16: CallerInputByte[213552 + j - 1] = <<101, 115, 58, 32, 91, 78, 97, 109, 101, 100, 86, 97, 114, 93, 44, 32>>[j] \* CallerInputPage13348
    /\ \A j \in 1..16: CallerInputByte[213568 + j - 1] = <<112, 114, 101, 115, 101, 114, 118, 105, 110, 103, 79, 117, 116, 101, 114, 68>>[j] \* CallerInputPage13349
    /\ \A j \in 1..16: CallerInputByte[213584 + j - 1] = <<111, 109, 97, 105, 110, 58, 32, 66, 111, 111, 108, 32, 61, 32, 116, 114>>[j] \* CallerInputPage13350
    /\ \A j \in 1..16: CallerInputByte[213600 + j - 1] = <<117, 101, 41, 32, 116, 104, 114, 111, 119, 115, 32, 45, 62, 32, 78, 97>>[j] \* CallerInputPage13351
    /\ \A j \in 1..16: CallerInputByte[213616 + j - 1] = <<109, 101, 100, 65, 99, 116, 105, 111, 110, 32, 123, 10, 32, 32, 32, 32>>[j] \* CallerInputPage13352
    /\ \A j \in 1..16: CallerInputByte[213632 + j - 1] = <<32, 32, 32, 32, 118, 97, 114, 32, 100, 105, 115, 112, 108, 97, 99, 101>>[j] \* CallerInputPage13353
    /\ \A j \in 1..16: CallerInputByte[213648 + j - 1] = <<100, 32, 61, 32, 100, 105, 115, 112, 108, 97, 99, 101, 100, 65, 115, 115>>[j] \* CallerInputPage13354
    /\ \A j \in 1..16: CallerInputByte[213664 + j - 1] = <<105, 103, 110, 109, 101, 110, 116, 84, 97, 114, 103, 101, 116, 115, 10, 32>>[j] \* CallerInputPage13355
    /\ \A j \in 1..16: CallerInputByte[213680 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 102, 117, 110, 99, 32, 99, 111, 109, 112>>[j] \* CallerInputPage13356
    /\ \A j \in 1..16: CallerInputByte[213696 + j - 1] = <<108, 101, 116, 101, 40, 95, 32, 97, 99, 116, 105, 111, 110, 58, 32, 65>>[j] \* CallerInputPage13357
    /\ \A j \in 1..16: CallerInputByte[213712 + j - 1] = <<99, 116, 105, 111, 110, 69, 120, 112, 114, 41, 32, 116, 104, 114, 111, 119>>[j] \* CallerInputPage13358
    /\ \A j \in 1..16: CallerInputByte[213728 + j - 1] = <<115, 32, 45, 62, 32, 65, 99, 116, 105, 111, 110, 69, 120, 112, 114, 32>>[j] \* CallerInputPage13359
    /\ \A j \in 1..16: CallerInputByte[213744 + j - 1] = <<123, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 116, 114>>[j] \* CallerInputPage13360
    /\ \A j \in 1..16: CallerInputByte[213760 + j - 1] = <<121, 32, 65, 99, 116, 105, 111, 110, 78, 111, 114, 109, 97, 108, 105, 122>>[j] \* CallerInputPage13361
    /\ \A j \in 1..16: CallerInputByte[213776 + j - 1] = <<97, 116, 105, 111, 110, 46, 99, 104, 101, 99, 107, 101, 100, 67, 111, 109>>[j] \* CallerInputPage13362
    /\ \A j \in 1..16: CallerInputByte[213792 + j - 1] = <<112, 108, 101, 116, 101, 40, 97, 99, 116, 105, 111, 110, 44, 32, 118, 97>>[j] \* CallerInputPage13363
    /\ \A j \in 1..16: CallerInputByte[213808 + j - 1] = <<114, 105, 97, 98, 108, 101, 115, 58, 32, 118, 97, 114, 105, 97, 98, 108>>[j] \* CallerInputPage13364
    /\ \A j \in 1..16: CallerInputByte[213824 + j - 1] = <<101, 115, 44, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage13365
    /\ \A j \in 1..16: CallerInputByte[213840 + j - 1] = <<32, 32, 32, 32, 97, 116, 58, 32, 34, 97, 99, 116, 105, 111, 110, 115>>[j] \* CallerInputPage13366
    /\ \A j \in 1..16: CallerInputByte[213856 + j - 1] = <<46, 92, 40, 110, 97, 109, 101, 41, 46, 110, 111, 114, 109, 97, 108, 105>>[j] \* CallerInputPage13367
    /\ \A j \in 1..16: CallerInputByte[213872 + j - 1] = <<122, 97, 116, 105, 111, 110, 34, 41, 32, 123, 32, 112, 114, 101, 118, 105>>[j] \* CallerInputPage13368
    /\ \A j \in 1..16: CallerInputByte[213888 + j - 1] = <<111, 117, 115, 44, 32, 102, 114, 101, 115, 104, 32, 105, 110, 10, 32, 32>>[j] \* CallerInputPage13369
    /\ \A j \in 1..16: CallerInputByte[213904 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 105, 102>>[j] \* CallerInputPage13370
    /\ \A j \in 1..16: CallerInputByte[213920 + j - 1] = <<32, 108, 101, 116, 32, 116, 97, 114, 103, 101, 116, 32, 61, 32, 100, 105>>[j] \* CallerInputPage13371
    /\ \A j \in 1..16: CallerInputByte[213936 + j - 1] = <<115, 112, 108, 97, 99, 101, 100, 91, 112, 114, 101, 118, 105, 111, 117, 115>>[j] \* CallerInputPage13372
    /\ \A j \in 1..16: CallerInputByte[213952 + j - 1] = <<93, 32, 123, 32, 100, 105, 115, 112, 108, 97, 99, 101, 100, 91, 102, 114>>[j] \* CallerInputPage13373
    /\ \A j \in 1..16: CallerInputByte[213968 + j - 1] = <<101, 115, 104, 93, 32, 61, 32, 116, 97, 114, 103, 101, 116, 32, 125, 10>>[j] \* CallerInputPage13374
    /\ \A j \in 1..16: CallerInputByte[213984 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 125, 10, 32, 32>>[j] \* CallerInputPage13375
    /\ \A j \in 1..16: CallerInputByte[214000 + j - 1] = <<32, 32, 32, 32, 32, 32, 125, 10, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage13376

LOCAL THEOREM GuardedFrameBytes209Matches == GuardedFrameBytes209
    BY ONLY CallerInputPageBlock209AtFileOffsets, PTL DEF GuardedFrameBytes209

LOCAL GuardedFrameBytes210 ==
    /\ \A j \in 1..16: CallerInputByte[214016 + j - 1] = <<108, 101, 116, 32, 99, 111, 109, 112, 108, 101, 116, 101, 100, 58, 32, 65>>[j] \* CallerInputPage13377
    /\ \A j \in 1..16: CallerInputByte[214032 + j - 1] = <<99, 116, 105, 111, 110, 69, 120, 112, 114, 10, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage13378
    /\ \A j \in 1..16: CallerInputByte[214048 + j - 1] = <<32, 32, 105, 102, 32, 112, 114, 101, 115, 101, 114, 118, 105, 110, 103, 79>>[j] \* CallerInputPage13379
    /\ \A j \in 1..16: CallerInputByte[214064 + j - 1] = <<117, 116, 101, 114, 68, 111, 109, 97, 105, 110, 44, 32, 99, 97, 115, 101>>[j] \* CallerInputPage13380
    /\ \A j \in 1..16: CallerInputByte[214080 + j - 1] = <<32, 46, 101, 120, 105, 115, 116, 115, 65, 99, 116, 105, 111, 110, 40, 108>>[j] \* CallerInputPage13381
    /\ \A j \in 1..16: CallerInputByte[214096 + j - 1] = <<101, 116, 32, 98, 105, 110, 100, 101, 114, 44, 32, 108, 101, 116, 32, 100>>[j] \* CallerInputPage13382
    /\ \A j \in 1..16: CallerInputByte[214112 + j - 1] = <<111, 109, 97, 105, 110, 44, 32, 108, 101, 116, 32, 109, 101, 109, 98, 101>>[j] \* CallerInputPage13383
    /\ \A j \in 1..16: CallerInputByte[214128 + j - 1] = <<114, 41, 32, 61, 32, 98, 111, 100, 121, 32, 123, 10, 32, 32, 32, 32>>[j] \* CallerInputPage13384
    /\ \A j \in 1..16: CallerInputByte[214144 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 99, 111, 109, 112, 108, 101, 116, 101>>[j] \* CallerInputPage13385
    /\ \A j \in 1..16: CallerInputByte[214160 + j - 1] = <<100, 32, 61, 32, 116, 114, 121, 32, 46, 101, 120, 105, 115, 116, 115, 65>>[j] \* CallerInputPage13386
    /\ \A j \in 1..16: CallerInputByte[214176 + j - 1] = <<99, 116, 105, 111, 110, 40, 98, 105, 110, 100, 101, 114, 44, 32, 100, 111>>[j] \* CallerInputPage13387
    /\ \A j \in 1..16: CallerInputByte[214192 + j - 1] = <<109, 97, 105, 110, 44, 32, 99, 111, 109, 112, 108, 101, 116, 101, 40, 109>>[j] \* CallerInputPage13388
    /\ \A j \in 1..16: CallerInputByte[214208 + j - 1] = <<101, 109, 98, 101, 114, 41, 41, 10, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage13389
    /\ \A j \in 1..16: CallerInputByte[214224 + j - 1] = <<125, 32, 101, 108, 115, 101, 32, 123, 10, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage13390
    /\ \A j \in 1..16: CallerInputByte[214240 + j - 1] = <<32, 32, 32, 32, 32, 99, 111, 109, 112, 108, 101, 116, 101, 100, 32, 61>>[j] \* CallerInputPage13391
    /\ \A j \in 1..16: CallerInputByte[214256 + j - 1] = <<32, 116, 114, 121, 32, 99, 111, 109, 112, 108, 101, 116, 101, 40, 98, 111>>[j] \* CallerInputPage13392
    /\ \A j \in 1..16: CallerInputByte[214272 + j - 1] = <<100, 121, 41, 10, 32, 32, 32, 32, 32, 32, 32, 32, 125, 10, 32, 32>>[j] \* CallerInputPage13393
    /\ \A j \in 1..16: CallerInputByte[214288 + j - 1] = <<32, 32, 32, 32, 32, 32, 105, 102, 32, 33, 100, 105, 115, 112, 108, 97>>[j] \* CallerInputPage13394
    /\ \A j \in 1..16: CallerInputByte[214304 + j - 1] = <<99, 101, 100, 46, 105, 115, 69, 109, 112, 116, 121, 32, 123, 10, 32, 32>>[j] \* CallerInputPage13395
    /\ \A j \in 1..16: CallerInputByte[214320 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 118, 97, 114, 32, 99, 104>>[j] \* CallerInputPage13396
    /\ \A j \in 1..16: CallerInputByte[214336 + j - 1] = <<111, 105, 99, 101, 32, 61, 32, 99, 111, 109, 112, 108, 101, 116, 101, 100>>[j] \* CallerInputPage13397
    /\ \A j \in 1..16: CallerInputByte[214352 + j - 1] = <<10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 105, 102, 32>>[j] \* CallerInputPage13398
    /\ \A j \in 1..16: CallerInputByte[214368 + j - 1] = <<99, 97, 115, 101, 32, 46, 97, 110, 100, 40, 46, 103, 117, 97, 114, 100>>[j] \* CallerInputPage13399
    /\ \A j \in 1..16: CallerInputByte[214384 + j - 1] = <<95, 40, 46, 101, 113, 117, 97, 108, 40, 46, 112, 114, 111, 103, 114, 97>>[j] \* CallerInputPage13400
    /\ \A j \in 1..16: CallerInputByte[214400 + j - 1] = <<109, 67, 111, 117, 110, 116, 101, 114, 44, 32, 46, 99, 111, 110, 116, 114>>[j] \* CallerInputPage13401
    /\ \A j \in 1..16: CallerInputByte[214416 + j - 1] = <<111, 108, 76, 111, 99, 97, 116, 105, 111, 110, 41, 41, 44, 32, 108, 101>>[j] \* CallerInputPage13402
    /\ \A j \in 1..16: CallerInputByte[214432 + j - 1] = <<116, 32, 115, 101, 108, 101, 99, 116, 101, 100, 41, 32, 61, 32, 99, 104>>[j] \* CallerInputPage13403
    /\ \A j \in 1..16: CallerInputByte[214448 + j - 1] = <<111, 105, 99, 101, 44, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage13404
    /\ \A j \in 1..16: CallerInputByte[214464 + j - 1] = <<32, 32, 32, 32, 32, 99, 97, 115, 101, 32, 46, 105, 102, 69, 108, 115>>[j] \* CallerInputPage13405
    /\ \A j \in 1..16: CallerInputByte[214480 + j - 1] = <<101, 32, 61, 32, 115, 101, 108, 101, 99, 116, 101, 100, 32, 123, 10, 32>>[j] \* CallerInputPage13406
    /\ \A j \in 1..16: CallerInputByte[214496 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 99>>[j] \* CallerInputPage13407
    /\ \A j \in 1..16: CallerInputByte[214512 + j - 1] = <<104, 111, 105, 99, 101, 32, 61, 32, 115, 101, 108, 101, 99, 116, 101, 100>>[j] \* CallerInputPage13408
    /\ \A j \in 1..16: CallerInputByte[214528 + j - 1] = <<10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 125, 10, 32>>[j] \* CallerInputPage13409
    /\ \A j \in 1..16: CallerInputByte[214544 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 119, 104, 105, 108, 101>>[j] \* CallerInputPage13410
    /\ \A j \in 1..16: CallerInputByte[214560 + j - 1] = <<32, 99, 97, 115, 101, 32, 46, 100, 101, 102, 105, 110, 101, 40, 95, 44>>[j] \* CallerInputPage13411
    /\ \A j \in 1..16: CallerInputByte[214576 + j - 1] = <<32, 95, 44, 32, 108, 101, 116, 32, 98, 111, 100, 121, 41, 32, 61, 32>>[j] \* CallerInputPage13412
    /\ \A j \in 1..16: CallerInputByte[214592 + j - 1] = <<99, 104, 111, 105, 99, 101, 32, 123, 32, 99, 104, 111, 105, 99, 101, 32>>[j] \* CallerInputPage13413
    /\ \A j \in 1..16: CallerInputByte[214608 + j - 1] = <<61, 32, 98, 111, 100, 121, 32, 125, 10, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage13414
    /\ \A j \in 1..16: CallerInputByte[214624 + j - 1] = <<32, 32, 32, 32, 32, 115, 119, 105, 116, 99, 104, 32, 99, 104, 111, 105>>[j] \* CallerInputPage13415
    /\ \A j \in 1..16: CallerInputByte[214640 + j - 1] = <<99, 101, 32, 123, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage13416
    /\ \A j \in 1..16: CallerInputByte[214656 + j - 1] = <<32, 99, 97, 115, 101, 32, 46, 111, 114, 44, 32, 46, 105, 102, 69, 108>>[j] \* CallerInputPage13417
    /\ \A j \in 1..16: CallerInputByte[214672 + j - 1] = <<115, 101, 58, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage13418
    /\ \A j \in 1..16: CallerInputByte[214688 + j - 1] = <<32, 32, 32, 32, 47, 47, 32, 78, 111, 114, 109, 97, 108, 105, 122, 97>>[j] \* CallerInputPage13419
    /\ \A j \in 1..16: CallerInputByte[214704 + j - 1] = <<116, 105, 111, 110, 32, 99, 97, 110, 32, 100, 114, 111, 112, 32, 97, 32>>[j] \* CallerInputPage13420
    /\ \A j \in 1..16: CallerInputByte[214720 + j - 1] = <<115, 116, 97, 116, 105, 99, 97, 108, 108, 121, 32, 98, 108, 111, 99, 107>>[j] \* CallerInputPage13421
    /\ \A j \in 1..16: CallerInputByte[214736 + j - 1] = <<101, 100, 32, 114, 101, 109, 97, 105, 110, 100, 101, 114, 32, 99, 111, 110>>[j] \* CallerInputPage13422
    /\ \A j \in 1..16: CallerInputByte[214752 + j - 1] = <<116, 97, 105, 110, 105, 110, 103, 32, 116, 104, 101, 115, 101, 32, 98, 105>>[j] \* CallerInputPage13423
    /\ \A j \in 1..16: CallerInputByte[214768 + j - 1] = <<110, 100, 105, 110, 103, 115, 46, 10, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage13424
    /\ \A j \in 1..16: CallerInputByte[214784 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 108, 101, 116, 32, 114, 101, 116, 97>>[j] \* CallerInputPage13425
    /\ \A j \in 1..16: CallerInputByte[214800 + j - 1] = <<105, 110, 101, 100, 78, 97, 109, 101, 115, 32, 61, 32, 99, 111, 109, 112>>[j] \* CallerInputPage13426
    /\ \A j \in 1..16: CallerInputByte[214816 + j - 1] = <<108, 101, 116, 101, 100, 46, 115, 99, 111, 112, 101, 78, 97, 109, 101, 115>>[j] \* CallerInputPage13427
    /\ \A j \in 1..16: CallerInputByte[214832 + j - 1] = <<10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage13428
    /\ \A j \in 1..16: CallerInputByte[214848 + j - 1] = <<32, 100, 105, 115, 112, 108, 97, 99, 101, 100, 32, 61, 32, 100, 105, 115>>[j] \* CallerInputPage13429
    /\ \A j \in 1..16: CallerInputByte[214864 + j - 1] = <<112, 108, 97, 99, 101, 100, 46, 102, 105, 108, 116, 101, 114, 32, 123, 32>>[j] \* CallerInputPage13430
    /\ \A j \in 1..16: CallerInputByte[214880 + j - 1] = <<114, 101, 116, 97, 105, 110, 101, 100, 78, 97, 109, 101, 115, 46, 99, 111>>[j] \* CallerInputPage13431
    /\ \A j \in 1..16: CallerInputByte[214896 + j - 1] = <<110, 116, 97, 105, 110, 115, 40, 36, 48, 46, 107, 101, 121, 41, 32, 125>>[j] \* CallerInputPage13432
    /\ \A j \in 1..16: CallerInputByte[214912 + j - 1] = <<10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 100, 101, 102>>[j] \* CallerInputPage13433
    /\ \A j \in 1..16: CallerInputByte[214928 + j - 1] = <<97, 117, 108, 116, 58, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage13434
    /\ \A j \in 1..16: CallerInputByte[214944 + j - 1] = <<32, 32, 32, 32, 32, 32, 100, 105, 115, 112, 108, 97, 99, 101, 100, 32>>[j] \* CallerInputPage13435
    /\ \A j \in 1..16: CallerInputByte[214960 + j - 1] = <<61, 32, 91, 58, 93, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage13436
    /\ \A j \in 1..16: CallerInputByte[214976 + j - 1] = <<32, 32, 125, 10, 32, 32, 32, 32, 32, 32, 32, 32, 125, 10, 32, 32>>[j] \* CallerInputPage13437
    /\ \A j \in 1..16: CallerInputByte[214992 + j - 1] = <<32, 32, 32, 32, 32, 32, 114, 101, 116, 117, 114, 110, 32, 78, 97, 109>>[j] \* CallerInputPage13438
    /\ \A j \in 1..16: CallerInputByte[215008 + j - 1] = <<101, 100, 65, 99, 116, 105, 111, 110, 40, 110, 97, 109, 101, 58, 32, 110>>[j] \* CallerInputPage13439
    /\ \A j \in 1..16: CallerInputByte[215024 + j - 1] = <<97, 109, 101, 44, 32, 98, 111, 100, 121, 58, 32, 99, 111, 109, 112, 108>>[j] \* CallerInputPage13440

LOCAL THEOREM GuardedFrameBytes210Matches == GuardedFrameBytes210
    BY ONLY CallerInputPageBlock210AtFileOffsets, PTL DEF GuardedFrameBytes210

LOCAL GuardedFrameBytes211 ==
    /\ \A j \in 1..16: CallerInputByte[215040 + j - 1] = <<101, 116, 101, 100, 44, 32, 98, 105, 110, 100, 105, 110, 103, 115, 58, 32>>[j] \* CallerInputPage13441
    /\ \A j \in 1..16: CallerInputByte[215056 + j - 1] = <<98, 105, 110, 100, 105, 110, 103, 115, 44, 32, 105, 115, 84, 101, 114, 109>>[j] \* CallerInputPage13442
    /\ \A j \in 1..16: CallerInputByte[215072 + j - 1] = <<105, 110, 97, 116, 105, 111, 110, 58, 32, 105, 115, 84, 101, 114, 109, 105>>[j] \* CallerInputPage13443
    /\ \A j \in 1..16: CallerInputByte[215088 + j - 1] = <<110, 97, 116, 105, 111, 110, 44, 10, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage13444
    /\ \A j \in 1..16: CallerInputByte[215104 + j - 1] = <<32, 32, 32, 32, 100, 105, 115, 112, 108, 97, 99, 101, 100, 65, 115, 115>>[j] \* CallerInputPage13445
    /\ \A j \in 1..16: CallerInputByte[215120 + j - 1] = <<105, 103, 110, 109, 101, 110, 116, 84, 97, 114, 103, 101, 116, 115, 58, 32>>[j] \* CallerInputPage13446
    /\ \A j \in 1..16: CallerInputByte[215136 + j - 1] = <<100, 105, 115, 112, 108, 97, 99, 101, 100, 41, 10, 32, 32, 32, 32, 125>>[j] \* CallerInputPage13447

LOCAL THEOREM GuardedFrameBytes211Matches == GuardedFrameBytes211
    BY ONLY CallerInputPageBlock211AtFileOffsets, PTL DEF GuardedFrameBytes211

LOCAL GuardedFrameBytes219 ==
    /\ \A j \in 1..16: CallerInputByte[223824 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 108, 101, 116, 32, 116, 97, 114, 103>>[j] \* CallerInputPage13990
    /\ \A j \in 1..16: CallerInputByte[223840 + j - 1] = <<101, 116, 115, 32, 61, 32, 118, 97, 114, 105, 97, 98, 108, 101, 115, 46>>[j] \* CallerInputPage13991
    /\ \A j \in 1..16: CallerInputByte[223856 + j - 1] = <<109, 97, 112, 40, 97, 99, 116, 105, 111, 110, 84, 97, 114, 103, 101, 116>>[j] \* CallerInputPage13992
    /\ \A j \in 1..16: CallerInputByte[223872 + j - 1] = <<40, 102, 111, 114, 58, 41, 41, 10, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage13993
    /\ \A j \in 1..16: CallerInputByte[223888 + j - 1] = <<118, 97, 114, 32, 117, 110, 97, 118, 97, 105, 108, 97, 98, 108, 101, 32>>[j] \* CallerInputPage13994
    /\ \A j \in 1..16: CallerInputByte[223904 + j - 1] = <<61, 32, 97, 99, 116, 105, 111, 110, 46, 115, 99, 111, 112, 101, 78, 97>>[j] \* CallerInputPage13995
    /\ \A j \in 1..16: CallerInputByte[223920 + j - 1] = <<109, 101, 115, 10, 32, 32, 32, 32, 32, 32, 32, 32, 118, 97, 114, 32>>[j] \* CallerInputPage13996
    /\ \A j \in 1..16: CallerInputByte[223936 + j - 1] = <<116, 97, 115, 107, 115, 32, 61, 32, 91, 67, 111, 109, 112, 108, 101, 116>>[j] \* CallerInputPage13997
    /\ \A j \in 1..16: CallerInputByte[223952 + j - 1] = <<105, 111, 110, 84, 97, 115, 107, 46, 118, 105, 115, 105, 116, 40, 91, 97>>[j] \* CallerInputPage13998
    /\ \A j \in 1..16: CallerInputByte[223968 + j - 1] = <<99, 116, 105, 111, 110, 93, 44, 32, 91, 93, 41, 93, 10, 32, 32, 32>>[j] \* CallerInputPage13999
    /\ \A j \in 1..16: CallerInputByte[223984 + j - 1] = <<32, 32, 32, 32, 32, 118, 97, 114, 32, 114, 101, 115, 117, 108, 116, 115>>[j] \* CallerInputPage14000
    /\ \A j \in 1..16: CallerInputByte[224000 + j - 1] = <<58, 32, 91, 65, 99, 116, 105, 111, 110, 69, 120, 112, 114, 93, 32, 61>>[j] \* CallerInputPage14001
    /\ \A j \in 1..16: CallerInputByte[224016 + j - 1] = <<32, 91, 93, 10, 32, 32, 32, 32, 32, 32, 32, 32, 119, 104, 105, 108>>[j] \* CallerInputPage14002
    /\ \A j \in 1..16: CallerInputByte[224032 + j - 1] = <<101, 32, 108, 101, 116, 32, 116, 97, 115, 107, 32, 61, 32, 116, 97, 115>>[j] \* CallerInputPage14003
    /\ \A j \in 1..16: CallerInputByte[224048 + j - 1] = <<107, 115, 46, 112, 111, 112, 76, 97, 115, 116, 40, 41, 32, 123, 10, 32>>[j] \* CallerInputPage14004
    /\ \A j \in 1..16: CallerInputByte[224064 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 115, 119, 105, 116, 99>>[j] \* CallerInputPage14005
    /\ \A j \in 1..16: CallerInputByte[224080 + j - 1] = <<104, 32, 116, 97, 115, 107, 32, 123, 10, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14006
    /\ \A j \in 1..16: CallerInputByte[224096 + j - 1] = <<32, 32, 32, 32, 32, 99, 97, 115, 101, 32, 46, 118, 105, 115, 105, 116>>[j] \* CallerInputPage14007
    /\ \A j \in 1..16: CallerInputByte[224112 + j - 1] = <<40, 118, 97, 114, 32, 112, 101, 110, 100, 105, 110, 103, 44, 32, 118, 97>>[j] \* CallerInputPage14008
    /\ \A j \in 1..16: CallerInputByte[224128 + j - 1] = <<114, 32, 100, 101, 102, 105, 110, 101, 100, 41, 58, 10, 32, 32, 32, 32>>[j] \* CallerInputPage14009
    /\ \A j \in 1..16: CallerInputByte[224144 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 118, 97, 114, 32>>[j] \* CallerInputPage14010
    /\ \A j \in 1..16: CallerInputByte[224160 + j - 1] = <<112, 114, 101, 102, 105, 120, 58, 32, 91, 65, 99, 116, 105, 111, 110, 69>>[j] \* CallerInputPage14011
    /\ \A j \in 1..16: CallerInputByte[224176 + j - 1] = <<120, 112, 114, 93, 32, 61, 32, 91, 93, 10, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14012
    /\ \A j \in 1..16: CallerInputByte[224192 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 118, 97, 114, 32, 115, 117>>[j] \* CallerInputPage14013
    /\ \A j \in 1..16: CallerInputByte[224208 + j - 1] = <<115, 112, 101, 110, 100, 101, 100, 32, 61, 32, 102, 97, 108, 115, 101, 10>>[j] \* CallerInputPage14014
    /\ \A j \in 1..16: CallerInputByte[224224 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14015
    /\ \A j \in 1..16: CallerInputByte[224240 + j - 1] = <<116, 114, 97, 118, 101, 114, 115, 97, 108, 58, 32, 119, 104, 105, 108, 101>>[j] \* CallerInputPage14016

LOCAL THEOREM GuardedFrameBytes219Matches == GuardedFrameBytes219
    BY ONLY CallerInputPageBlock219AtFileOffsets, PTL DEF GuardedFrameBytes219

LOCAL GuardedFrameBytes220 ==
    /\ \A j \in 1..16: CallerInputByte[224256 + j - 1] = <<32, 108, 101, 116, 32, 110, 111, 100, 101, 32, 61, 32, 112, 101, 110, 100>>[j] \* CallerInputPage14017
    /\ \A j \in 1..16: CallerInputByte[224272 + j - 1] = <<105, 110, 103, 46, 112, 111, 112, 76, 97, 115, 116, 40, 41, 32, 123, 10>>[j] \* CallerInputPage14018
    /\ \A j \in 1..16: CallerInputByte[224288 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14019
    /\ \A j \in 1..16: CallerInputByte[224304 + j - 1] = <<32, 32, 32, 32, 115, 119, 105, 116, 99, 104, 32, 110, 111, 100, 101, 32>>[j] \* CallerInputPage14020
    /\ \A j \in 1..16: CallerInputByte[224320 + j - 1] = <<123, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14021
    /\ \A j \in 1..16: CallerInputByte[224336 + j - 1] = <<32, 32, 32, 32, 32, 32, 99, 97, 115, 101, 32, 46, 97, 110, 100, 40>>[j] \* CallerInputPage14022
    /\ \A j \in 1..16: CallerInputByte[224352 + j - 1] = <<108, 101, 116, 32, 108, 101, 102, 116, 44, 32, 108, 101, 116, 32, 114, 105>>[j] \* CallerInputPage14023
    /\ \A j \in 1..16: CallerInputByte[224368 + j - 1] = <<103, 104, 116, 41, 58, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14024
    /\ \A j \in 1..16: CallerInputByte[224384 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 112, 101>>[j] \* CallerInputPage14025
    /\ \A j \in 1..16: CallerInputByte[224400 + j - 1] = <<110, 100, 105, 110, 103, 46, 97, 112, 112, 101, 110, 100, 40, 114, 105, 103>>[j] \* CallerInputPage14026
    /\ \A j \in 1..16: CallerInputByte[224416 + j - 1] = <<104, 116, 41, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14027
    /\ \A j \in 1..16: CallerInputByte[224432 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 112, 101, 110, 100>>[j] \* CallerInputPage14028
    /\ \A j \in 1..16: CallerInputByte[224448 + j - 1] = <<105, 110, 103, 46, 97, 112, 112, 101, 110, 100, 40, 108, 101, 102, 116, 41>>[j] \* CallerInputPage14029
    /\ \A j \in 1..16: CallerInputByte[224464 + j - 1] = <<10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14030
    /\ \A j \in 1..16: CallerInputByte[224480 + j - 1] = <<32, 32, 32, 32, 32, 99, 97, 115, 101, 32, 46, 97, 115, 115, 105, 103>>[j] \* CallerInputPage14031
    /\ \A j \in 1..16: CallerInputByte[224496 + j - 1] = <<110, 40, 108, 101, 116, 32, 116, 97, 114, 103, 101, 116, 44, 32, 95, 41>>[j] \* CallerInputPage14032
    /\ \A j \in 1..16: CallerInputByte[224512 + j - 1] = <<44, 32, 46, 117, 110, 99, 104, 97, 110, 103, 101, 100, 40, 108, 101, 116>>[j] \* CallerInputPage14033
    /\ \A j \in 1..16: CallerInputByte[224528 + j - 1] = <<32, 116, 97, 114, 103, 101, 116, 41, 58, 10, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14034
    /\ \A j \in 1..16: CallerInputByte[224544 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14035
    /\ \A j \in 1..16: CallerInputByte[224560 + j - 1] = <<32, 32, 100, 101, 102, 105, 110, 101, 100, 46, 105, 110, 115, 101, 114, 116>>[j] \* CallerInputPage14036
    /\ \A j \in 1..16: CallerInputByte[224576 + j - 1] = <<40, 116, 97, 114, 103, 101, 116, 41, 10, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14037
    /\ \A j \in 1..16: CallerInputByte[224592 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14038
    /\ \A j \in 1..16: CallerInputByte[224608 + j - 1] = <<32, 112, 114, 101, 102, 105, 120, 46, 97, 112, 112, 101, 110, 100, 40, 110>>[j] \* CallerInputPage14039
    /\ \A j \in 1..16: CallerInputByte[224624 + j - 1] = <<111, 100, 101, 41, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14040
    /\ \A j \in 1..16: CallerInputByte[224640 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 99, 97, 115, 101, 32, 46, 103>>[j] \* CallerInputPage14041
    /\ \A j \in 1..16: CallerInputByte[224656 + j - 1] = <<117, 97, 114, 100, 95, 58, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14042
    /\ \A j \in 1..16: CallerInputByte[224672 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 112>>[j] \* CallerInputPage14043
    /\ \A j \in 1..16: CallerInputByte[224688 + j - 1] = <<114, 101, 102, 105, 120, 46, 97, 112, 112, 101, 110, 100, 40, 110, 111, 100>>[j] \* CallerInputPage14044
    /\ \A j \in 1..16: CallerInputByte[224704 + j - 1] = <<101, 41, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14045
    /\ \A j \in 1..16: CallerInputByte[224720 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 105, 102, 32, 99, 97>>[j] \* CallerInputPage14046
    /\ \A j \in 1..16: CallerInputByte[224736 + j - 1] = <<115, 101, 32, 46, 103, 117, 97, 114, 100, 95, 40, 46, 118, 97, 108, 117>>[j] \* CallerInputPage14047
    /\ \A j \in 1..16: CallerInputByte[224752 + j - 1] = <<101, 40, 46, 98, 111, 111, 108, 40, 102, 97, 108, 115, 101, 41, 41, 41>>[j] \* CallerInputPage14048
    /\ \A j \in 1..16: CallerInputByte[224768 + j - 1] = <<32, 61, 32, 110, 111, 100, 101, 32, 123, 10, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14049
    /\ \A j \in 1..16: CallerInputByte[224784 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14050
    /\ \A j \in 1..16: CallerInputByte[224800 + j - 1] = <<32, 32, 32, 32, 32, 32, 114, 101, 115, 117, 108, 116, 115, 46, 97, 112>>[j] \* CallerInputPage14051
    /\ \A j \in 1..16: CallerInputByte[224816 + j - 1] = <<112, 101, 110, 100, 40, 99, 111, 109, 98, 105, 110, 101, 40, 112, 114, 101>>[j] \* CallerInputPage14052
    /\ \A j \in 1..16: CallerInputByte[224832 + j - 1] = <<102, 105, 120, 44, 32, 119, 105, 116, 104, 58, 32, 65, 99, 116, 105, 111>>[j] \* CallerInputPage14053
    /\ \A j \in 1..16: CallerInputByte[224848 + j - 1] = <<110, 69, 120, 112, 114, 46, 97, 110, 100, 41, 33, 41, 10, 32, 32, 32>>[j] \* CallerInputPage14054
    /\ \A j \in 1..16: CallerInputByte[224864 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14055
    /\ \A j \in 1..16: CallerInputByte[224880 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 115, 117, 115, 112, 101, 110, 100>>[j] \* CallerInputPage14056
    /\ \A j \in 1..16: CallerInputByte[224896 + j - 1] = <<101, 100, 32, 61, 32, 116, 114, 117, 101, 10, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14057
    /\ \A j \in 1..16: CallerInputByte[224912 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14058
    /\ \A j \in 1..16: CallerInputByte[224928 + j - 1] = <<32, 32, 32, 32, 32, 32, 98, 114, 101, 97, 107, 32, 116, 114, 97, 118>>[j] \* CallerInputPage14059
    /\ \A j \in 1..16: CallerInputByte[224944 + j - 1] = <<101, 114, 115, 97, 108, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14060
    /\ \A j \in 1..16: CallerInputByte[224960 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 125, 10>>[j] \* CallerInputPage14061
    /\ \A j \in 1..16: CallerInputByte[224976 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14062
    /\ \A j \in 1..16: CallerInputByte[224992 + j - 1] = <<32, 32, 32, 32, 99, 97, 115, 101, 32, 46, 111, 114, 40, 108, 101, 116>>[j] \* CallerInputPage14063
    /\ \A j \in 1..16: CallerInputByte[225008 + j - 1] = <<32, 108, 101, 102, 116, 44, 32, 108, 101, 116, 32, 114, 105, 103, 104, 116>>[j] \* CallerInputPage14064
    /\ \A j \in 1..16: CallerInputByte[225024 + j - 1] = <<41, 44, 32, 46, 105, 102, 69, 108, 115, 101, 40, 95, 44, 32, 108, 101>>[j] \* CallerInputPage14065
    /\ \A j \in 1..16: CallerInputByte[225040 + j - 1] = <<116, 32, 108, 101, 102, 116, 44, 32, 108, 101, 116, 32, 114, 105, 103, 104>>[j] \* CallerInputPage14066
    /\ \A j \in 1..16: CallerInputByte[225056 + j - 1] = <<116, 41, 58, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14067
    /\ \A j \in 1..16: CallerInputByte[225072 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 105, 102, 32, 33>>[j] \* CallerInputPage14068
    /\ \A j \in 1..16: CallerInputByte[225088 + j - 1] = <<112, 114, 101, 102, 105, 120, 46, 105, 115, 69, 109, 112, 116, 121, 32, 123>>[j] \* CallerInputPage14069
    /\ \A j \in 1..16: CallerInputByte[225104 + j - 1] = <<32, 116, 97, 115, 107, 115, 46, 97, 112, 112, 101, 110, 100, 40, 46, 112>>[j] \* CallerInputPage14070
    /\ \A j \in 1..16: CallerInputByte[225120 + j - 1] = <<114, 101, 112, 101, 110, 100, 40, 112, 114, 101, 102, 105, 120, 41, 41, 32>>[j] \* CallerInputPage14071
    /\ \A j \in 1..16: CallerInputByte[225136 + j - 1] = <<125, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14072
    /\ \A j \in 1..16: CallerInputByte[225152 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 105, 102, 32, 99, 97, 115>>[j] \* CallerInputPage14073
    /\ \A j \in 1..16: CallerInputByte[225168 + j - 1] = <<101, 32, 46, 105, 102, 69, 108, 115, 101, 40, 108, 101, 116, 32, 99, 111>>[j] \* CallerInputPage14074
    /\ \A j \in 1..16: CallerInputByte[225184 + j - 1] = <<110, 100, 105, 116, 105, 111, 110, 44, 32, 95, 44, 32, 95, 41, 32, 61>>[j] \* CallerInputPage14075
    /\ \A j \in 1..16: CallerInputByte[225200 + j - 1] = <<32, 110, 111, 100, 101, 32, 123, 10, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14076
    /\ \A j \in 1..16: CallerInputByte[225216 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14077
    /\ \A j \in 1..16: CallerInputByte[225232 + j - 1] = <<32, 32, 32, 32, 116, 97, 115, 107, 115, 46, 97, 112, 112, 101, 110, 100>>[j] \* CallerInputPage14078
    /\ \A j \in 1..16: CallerInputByte[225248 + j - 1] = <<40, 46, 99, 111, 110, 100, 105, 116, 105, 111, 110, 97, 108, 40, 99, 111>>[j] \* CallerInputPage14079
    /\ \A j \in 1..16: CallerInputByte[225264 + j - 1] = <<110, 100, 105, 116, 105, 111, 110, 41, 41, 10, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14080

LOCAL THEOREM GuardedFrameBytes220Matches == GuardedFrameBytes220
    BY ONLY CallerInputPageBlock220AtFileOffsets, PTL DEF GuardedFrameBytes220

LOCAL GuardedFrameBytes221 ==
    /\ \A j \in 1..16: CallerInputByte[225280 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14081
    /\ \A j \in 1..16: CallerInputByte[225296 + j - 1] = <<32, 32, 125, 32, 101, 108, 115, 101, 32, 123, 10, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14082
    /\ \A j \in 1..16: CallerInputByte[225312 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14083
    /\ \A j \in 1..16: CallerInputByte[225328 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 116, 97, 115, 107, 115, 46, 97, 112, 112>>[j] \* CallerInputPage14084
    /\ \A j \in 1..16: CallerInputByte[225344 + j - 1] = <<101, 110, 100, 40, 46, 100, 105, 115, 106, 111, 105, 110, 41, 10, 32, 32>>[j] \* CallerInputPage14085
    /\ \A j \in 1..16: CallerInputByte[225360 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14086
    /\ \A j \in 1..16: CallerInputByte[225376 + j - 1] = <<32, 32, 32, 32, 32, 32, 125, 10, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14087
    /\ \A j \in 1..16: CallerInputByte[225392 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14088
    /\ \A j \in 1..16: CallerInputByte[225408 + j - 1] = <<116, 97, 115, 107, 115, 46, 97, 112, 112, 101, 110, 100, 40, 46, 118, 105>>[j] \* CallerInputPage14089
    /\ \A j \in 1..16: CallerInputByte[225424 + j - 1] = <<115, 105, 116, 40, 112, 101, 110, 100, 105, 110, 103, 32, 43, 32, 91, 114>>[j] \* CallerInputPage14090
    /\ \A j \in 1..16: CallerInputByte[225440 + j - 1] = <<105, 103, 104, 116, 93, 44, 32, 100, 101, 102, 105, 110, 101, 100, 41, 41>>[j] \* CallerInputPage14091
    /\ \A j \in 1..16: CallerInputByte[225456 + j - 1] = <<10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14092
    /\ \A j \in 1..16: CallerInputByte[225472 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 116, 97, 115, 107, 115, 46, 97>>[j] \* CallerInputPage14093
    /\ \A j \in 1..16: CallerInputByte[225488 + j - 1] = <<112, 112, 101, 110, 100, 40, 46, 118, 105, 115, 105, 116, 40, 112, 101, 110>>[j] \* CallerInputPage14094
    /\ \A j \in 1..16: CallerInputByte[225504 + j - 1] = <<100, 105, 110, 103, 32, 43, 32, 91, 108, 101, 102, 116, 93, 44, 32, 100>>[j] \* CallerInputPage14095
    /\ \A j \in 1..16: CallerInputByte[225520 + j - 1] = <<101, 102, 105, 110, 101, 100, 41, 41, 10, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14096
    /\ \A j \in 1..16: CallerInputByte[225536 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14097
    /\ \A j \in 1..16: CallerInputByte[225552 + j - 1] = <<32, 115, 117, 115, 112, 101, 110, 100, 101, 100, 32, 61, 32, 116, 114, 117>>[j] \* CallerInputPage14098
    /\ \A j \in 1..16: CallerInputByte[225568 + j - 1] = <<101, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14099
    /\ \A j \in 1..16: CallerInputByte[225584 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 98, 114, 101, 97, 107, 32>>[j] \* CallerInputPage14100
    /\ \A j \in 1..16: CallerInputByte[225600 + j - 1] = <<116, 114, 97, 118, 101, 114, 115, 97, 108, 10, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14101
    /\ \A j \in 1..16: CallerInputByte[225616 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 99, 97>>[j] \* CallerInputPage14102
    /\ \A j \in 1..16: CallerInputByte[225632 + j - 1] = <<115, 101, 32, 46, 101, 120, 105, 115, 116, 115, 65, 99, 116, 105, 111, 110>>[j] \* CallerInputPage14103
    /\ \A j \in 1..16: CallerInputByte[225648 + j - 1] = <<40, 108, 101, 116, 32, 98, 105, 110, 100, 101, 114, 44, 32, 108, 101, 116>>[j] \* CallerInputPage14104
    /\ \A j \in 1..16: CallerInputByte[225664 + j - 1] = <<32, 100, 111, 109, 97, 105, 110, 44, 32, 108, 101, 116, 32, 98, 111, 100>>[j] \* CallerInputPage14105
    /\ \A j \in 1..16: CallerInputByte[225680 + j - 1] = <<121, 41, 44, 32, 46, 100, 101, 102, 105, 110, 101, 40, 108, 101, 116, 32>>[j] \* CallerInputPage14106
    /\ \A j \in 1..16: CallerInputByte[225696 + j - 1] = <<98, 105, 110, 100, 101, 114, 44, 32, 108, 101, 116, 32, 100, 111, 109, 97>>[j] \* CallerInputPage14107
    /\ \A j \in 1..16: CallerInputByte[225712 + j - 1] = <<105, 110, 44, 32, 108, 101, 116, 32, 98, 111, 100, 121, 41, 58, 10, 32>>[j] \* CallerInputPage14108
    /\ \A j \in 1..16: CallerInputByte[225728 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14109
    /\ \A j \in 1..16: CallerInputByte[225744 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 108, 101, 116, 32, 102, 114, 101, 115, 104>>[j] \* CallerInputPage14110
    /\ \A j \in 1..16: CallerInputByte[225760 + j - 1] = <<32, 61, 32, 112, 101, 110, 100, 105, 110, 103, 46, 99, 111, 110, 116, 97>>[j] \* CallerInputPage14111
    /\ \A j \in 1..16: CallerInputByte[225776 + j - 1] = <<105, 110, 115, 32, 123, 32, 36, 48, 46, 115, 99, 111, 112, 101, 78, 97>>[j] \* CallerInputPage14112
    /\ \A j \in 1..16: CallerInputByte[225792 + j - 1] = <<109, 101, 115, 46, 99, 111, 110, 116, 97, 105, 110, 115, 40, 98, 105, 110>>[j] \* CallerInputPage14113
    /\ \A j \in 1..16: CallerInputByte[225808 + j - 1] = <<100, 101, 114, 41, 32, 125, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14114
    /\ \A j \in 1..16: CallerInputByte[225824 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14115
    /\ \A j \in 1..16: CallerInputByte[225840 + j - 1] = <<32, 32, 32, 63, 32, 83, 116, 97, 116, 101, 69, 120, 112, 114, 46, 102>>[j] \* CallerInputPage14116
    /\ \A j \in 1..16: CallerInputByte[225856 + j - 1] = <<114, 101, 115, 104, 66, 111, 117, 110, 100, 78, 97, 109, 101, 40, 98, 105>>[j] \* CallerInputPage14117
    /\ \A j \in 1..16: CallerInputByte[225872 + j - 1] = <<110, 100, 101, 114, 44, 32, 97, 118, 111, 105, 100, 105, 110, 103, 58, 32>>[j] \* CallerInputPage14118
    /\ \A j \in 1..16: CallerInputByte[225888 + j - 1] = <<117, 110, 97, 118, 97, 105, 108, 97, 98, 108, 101, 41, 32, 58, 32, 98>>[j] \* CallerInputPage14119
    /\ \A j \in 1..16: CallerInputByte[225904 + j - 1] = <<105, 110, 100, 101, 114, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14120
    /\ \A j \in 1..16: CallerInputByte[225920 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 117, 110>>[j] \* CallerInputPage14121
    /\ \A j \in 1..16: CallerInputByte[225936 + j - 1] = <<97, 118, 97, 105, 108, 97, 98, 108, 101, 46, 105, 110, 115, 101, 114, 116>>[j] \* CallerInputPage14122
    /\ \A j \in 1..16: CallerInputByte[225952 + j - 1] = <<40, 102, 114, 101, 115, 104, 41, 10, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14123
    /\ \A j \in 1..16: CallerInputByte[225968 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14124
    /\ \A j \in 1..16: CallerInputByte[225984 + j - 1] = <<108, 101, 116, 32, 114, 101, 110, 97, 109, 101, 100, 32, 61, 32, 102, 114>>[j] \* CallerInputPage14125
    /\ \A j \in 1..16: CallerInputByte[226000 + j - 1] = <<101, 115, 104, 32, 61, 61, 32, 98, 105, 110, 100, 101, 114, 32, 63, 32>>[j] \* CallerInputPage14126
    /\ \A j \in 1..16: CallerInputByte[226016 + j - 1] = <<98, 111, 100, 121, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14127
    /\ \A j \in 1..16: CallerInputByte[226032 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14128
    /\ \A j \in 1..16: CallerInputByte[226048 + j - 1] = <<32, 58, 32, 98, 111, 100, 121, 46, 115, 117, 98, 115, 116, 105, 116, 117>>[j] \* CallerInputPage14129
    /\ \A j \in 1..16: CallerInputByte[226064 + j - 1] = <<116, 105, 110, 103, 86, 97, 114, 105, 97, 98, 108, 101, 40, 98, 105, 110>>[j] \* CallerInputPage14130
    /\ \A j \in 1..16: CallerInputByte[226080 + j - 1] = <<100, 101, 114, 44, 32, 119, 105, 116, 104, 58, 32, 46, 118, 97, 114, 105>>[j] \* CallerInputPage14131
    /\ \A j \in 1..16: CallerInputByte[226096 + j - 1] = <<97, 98, 108, 101, 40, 102, 114, 101, 115, 104, 41, 41, 10, 32, 32, 32>>[j] \* CallerInputPage14132
    /\ \A j \in 1..16: CallerInputByte[226112 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14133
    /\ \A j \in 1..16: CallerInputByte[226128 + j - 1] = <<32, 32, 32, 32, 32, 105, 102, 32, 33, 112, 114, 101, 102, 105, 120, 46>>[j] \* CallerInputPage14134
    /\ \A j \in 1..16: CallerInputByte[226144 + j - 1] = <<105, 115, 69, 109, 112, 116, 121, 32, 123, 32, 116, 97, 115, 107, 115, 46>>[j] \* CallerInputPage14135
    /\ \A j \in 1..16: CallerInputByte[226160 + j - 1] = <<97, 112, 112, 101, 110, 100, 40, 46, 112, 114, 101, 112, 101, 110, 100, 40>>[j] \* CallerInputPage14136
    /\ \A j \in 1..16: CallerInputByte[226176 + j - 1] = <<112, 114, 101, 102, 105, 120, 41, 41, 32, 125, 10, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14137
    /\ \A j \in 1..16: CallerInputByte[226192 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14138
    /\ \A j \in 1..16: CallerInputByte[226208 + j - 1] = <<32, 32, 32, 105, 102, 32, 99, 97, 115, 101, 32, 46, 100, 101, 102, 105>>[j] \* CallerInputPage14139
    /\ \A j \in 1..16: CallerInputByte[226224 + j - 1] = <<110, 101, 32, 61, 32, 110, 111, 100, 101, 32, 123, 10, 32, 32, 32, 32>>[j] \* CallerInputPage14140
    /\ \A j \in 1..16: CallerInputByte[226240 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14141
    /\ \A j \in 1..16: CallerInputByte[226256 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 105, 102, 32, 102, 114, 101, 115, 104>>[j] \* CallerInputPage14142
    /\ \A j \in 1..16: CallerInputByte[226272 + j - 1] = <<32, 33, 61, 32, 98, 105, 110, 100, 101, 114, 32, 123, 32, 114, 101, 110>>[j] \* CallerInputPage14143
    /\ \A j \in 1..16: CallerInputByte[226288 + j - 1] = <<97, 109, 105, 110, 103, 68, 101, 102, 105, 110, 105, 116, 105, 111, 110, 40>>[j] \* CallerInputPage14144

LOCAL THEOREM GuardedFrameBytes221Matches == GuardedFrameBytes221
    BY ONLY CallerInputPageBlock221AtFileOffsets, PTL DEF GuardedFrameBytes221

LOCAL GuardedFrameBytes222 ==
    /\ \A j \in 1..16: CallerInputByte[226304 + j - 1] = <<98, 105, 110, 100, 101, 114, 44, 32, 102, 114, 101, 115, 104, 41, 32, 125>>[j] \* CallerInputPage14145
    /\ \A j \in 1..16: CallerInputByte[226320 + j - 1] = <<10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14146
    /\ \A j \in 1..16: CallerInputByte[226336 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 116, 97, 115>>[j] \* CallerInputPage14147
    /\ \A j \in 1..16: CallerInputByte[226352 + j - 1] = <<107, 115, 46, 97, 112, 112, 101, 110, 100, 40, 46, 100, 101, 102, 105, 110>>[j] \* CallerInputPage14148
    /\ \A j \in 1..16: CallerInputByte[226368 + j - 1] = <<105, 116, 105, 111, 110, 40, 102, 114, 101, 115, 104, 44, 32, 100, 111, 109>>[j] \* CallerInputPage14149
    /\ \A j \in 1..16: CallerInputByte[226384 + j - 1] = <<97, 105, 110, 41, 41, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14150
    /\ \A j \in 1..16: CallerInputByte[226400 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 125, 32>>[j] \* CallerInputPage14151
    /\ \A j \in 1..16: CallerInputByte[226416 + j - 1] = <<101, 108, 115, 101, 32, 123, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14152
    /\ \A j \in 1..16: CallerInputByte[226432 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14153
    /\ \A j \in 1..16: CallerInputByte[226448 + j - 1] = <<32, 32, 32, 116, 97, 115, 107, 115, 46, 97, 112, 112, 101, 110, 100, 40>>[j] \* CallerInputPage14154
    /\ \A j \in 1..16: CallerInputByte[226464 + j - 1] = <<46, 101, 120, 105, 115, 116, 101, 110, 116, 105, 97, 108, 40, 102, 114, 101>>[j] \* CallerInputPage14155
    /\ \A j \in 1..16: CallerInputByte[226480 + j - 1] = <<115, 104, 44, 32, 100, 111, 109, 97, 105, 110, 41, 41, 10, 32, 32, 32>>[j] \* CallerInputPage14156
    /\ \A j \in 1..16: CallerInputByte[226496 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14157
    /\ \A j \in 1..16: CallerInputByte[226512 + j - 1] = <<32, 32, 32, 32, 32, 125, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14158
    /\ \A j \in 1..16: CallerInputByte[226528 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 116>>[j] \* CallerInputPage14159
    /\ \A j \in 1..16: CallerInputByte[226544 + j - 1] = <<97, 115, 107, 115, 46, 97, 112, 112, 101, 110, 100, 40, 46, 118, 105, 115>>[j] \* CallerInputPage14160
    /\ \A j \in 1..16: CallerInputByte[226560 + j - 1] = <<105, 116, 40, 112, 101, 110, 100, 105, 110, 103, 32, 43, 32, 91, 114, 101>>[j] \* CallerInputPage14161
    /\ \A j \in 1..16: CallerInputByte[226576 + j - 1] = <<110, 97, 109, 101, 100, 93, 44, 32, 100, 101, 102, 105, 110, 101, 100, 41>>[j] \* CallerInputPage14162
    /\ \A j \in 1..16: CallerInputByte[226592 + j - 1] = <<41, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14163
    /\ \A j \in 1..16: CallerInputByte[226608 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 115, 117, 115, 112, 101, 110>>[j] \* CallerInputPage14164
    /\ \A j \in 1..16: CallerInputByte[226624 + j - 1] = <<100, 101, 100, 32, 61, 32, 116, 114, 117, 101, 10, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14165
    /\ \A j \in 1..16: CallerInputByte[226640 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14166
    /\ \A j \in 1..16: CallerInputByte[226656 + j - 1] = <<32, 32, 32, 98, 114, 101, 97, 107, 32, 116, 114, 97, 118, 101, 114, 115>>[j] \* CallerInputPage14167
    /\ \A j \in 1..16: CallerInputByte[226672 + j - 1] = <<97, 108, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14168
    /\ \A j \in 1..16: CallerInputByte[226688 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 125, 10, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14169
    /\ \A j \in 1..16: CallerInputByte[226704 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 125, 10, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14170
    /\ \A j \in 1..16: CallerInputByte[226720 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 105, 102, 32, 33, 115>>[j] \* CallerInputPage14171
    /\ \A j \in 1..16: CallerInputByte[226736 + j - 1] = <<117, 115, 112, 101, 110, 100, 101, 100, 32, 123, 10, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14172
    /\ \A j \in 1..16: CallerInputByte[226960 + j - 1] = <<32, 99, 97, 115, 101, 32, 46, 112, 114, 101, 112, 101, 110, 100, 40, 108>>[j] \* CallerInputPage14186
    /\ \A j \in 1..16: CallerInputByte[226976 + j - 1] = <<101, 116, 32, 112, 114, 101, 102, 105, 120, 41, 58, 10, 32, 32, 32, 32>>[j] \* CallerInputPage14187
    /\ \A j \in 1..16: CallerInputByte[226992 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 114, 101, 115, 117>>[j] \* CallerInputPage14188
    /\ \A j \in 1..16: CallerInputByte[227008 + j - 1] = <<108, 116, 115, 46, 97, 112, 112, 101, 110, 100, 40, 99, 111, 109, 98, 105>>[j] \* CallerInputPage14189
    /\ \A j \in 1..16: CallerInputByte[227024 + j - 1] = <<110, 101, 40, 112, 114, 101, 102, 105, 120, 32, 43, 32, 91, 114, 101, 115>>[j] \* CallerInputPage14190
    /\ \A j \in 1..16: CallerInputByte[227040 + j - 1] = <<117, 108, 116, 115, 46, 114, 101, 109, 111, 118, 101, 76, 97, 115, 116, 40>>[j] \* CallerInputPage14191
    /\ \A j \in 1..16: CallerInputByte[227056 + j - 1] = <<41, 93, 44, 32, 119, 105, 116, 104, 58, 32, 65, 99, 116, 105, 111, 110>>[j] \* CallerInputPage14192
    /\ \A j \in 1..16: CallerInputByte[227072 + j - 1] = <<69, 120, 112, 114, 46, 97, 110, 100, 41, 33, 41, 10, 32, 32, 32, 32>>[j] \* CallerInputPage14193
    /\ \A j \in 1..16: CallerInputByte[227088 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 99, 97, 115, 101, 32, 46, 100, 105>>[j] \* CallerInputPage14194
    /\ \A j \in 1..16: CallerInputByte[227104 + j - 1] = <<115, 106, 111, 105, 110, 58, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14195
    /\ \A j \in 1..16: CallerInputByte[227120 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 108, 101, 116, 32, 114, 105, 103, 104, 116>>[j] \* CallerInputPage14196
    /\ \A j \in 1..16: CallerInputByte[227136 + j - 1] = <<32, 61, 32, 114, 101, 115, 117, 108, 116, 115, 46, 114, 101, 109, 111, 118>>[j] \* CallerInputPage14197
    /\ \A j \in 1..16: CallerInputByte[227152 + j - 1] = <<101, 76, 97, 115, 116, 40, 41, 10, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14198
    /\ \A j \in 1..16: CallerInputByte[227168 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 108, 101, 116, 32, 108, 101, 102, 116>>[j] \* CallerInputPage14199
    /\ \A j \in 1..16: CallerInputByte[227184 + j - 1] = <<32, 61, 32, 114, 101, 115, 117, 108, 116, 115, 46, 114, 101, 109, 111, 118>>[j] \* CallerInputPage14200
    /\ \A j \in 1..16: CallerInputByte[227200 + j - 1] = <<101, 76, 97, 115, 116, 40, 41, 10, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14201
    /\ \A j \in 1..16: CallerInputByte[227216 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 114, 101, 115, 117, 108, 116, 115, 46>>[j] \* CallerInputPage14202
    /\ \A j \in 1..16: CallerInputByte[227232 + j - 1] = <<97, 112, 112, 101, 110, 100, 40, 46, 111, 114, 40, 108, 101, 102, 116, 44>>[j] \* CallerInputPage14203
    /\ \A j \in 1..16: CallerInputByte[227248 + j - 1] = <<32, 114, 105, 103, 104, 116, 41, 41, 10, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14204
    /\ \A j \in 1..16: CallerInputByte[227264 + j - 1] = <<32, 32, 32, 32, 32, 99, 97, 115, 101, 32, 46, 99, 111, 110, 100, 105>>[j] \* CallerInputPage14205
    /\ \A j \in 1..16: CallerInputByte[227280 + j - 1] = <<116, 105, 111, 110, 97, 108, 40, 108, 101, 116, 32, 99, 111, 110, 100, 105>>[j] \* CallerInputPage14206
    /\ \A j \in 1..16: CallerInputByte[227296 + j - 1] = <<116, 105, 111, 110, 41, 58, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14207
    /\ \A j \in 1..16: CallerInputByte[227312 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 108, 101, 116, 32, 110, 111, 32, 61, 32>>[j] \* CallerInputPage14208

LOCAL THEOREM GuardedFrameBytes222Matches == GuardedFrameBytes222
    BY ONLY CallerInputPageBlock222AtFileOffsets, PTL DEF GuardedFrameBytes222

LOCAL GuardedFrameBytes223 ==
    /\ \A j \in 1..16: CallerInputByte[227328 + j - 1] = <<114, 101, 115, 117, 108, 116, 115, 46, 114, 101, 109, 111, 118, 101, 76, 97>>[j] \* CallerInputPage14209
    /\ \A j \in 1..16: CallerInputByte[227344 + j - 1] = <<115, 116, 40, 41, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14210
    /\ \A j \in 1..16: CallerInputByte[227360 + j - 1] = <<32, 32, 32, 32, 32, 108, 101, 116, 32, 121, 101, 115, 32, 61, 32, 114>>[j] \* CallerInputPage14211
    /\ \A j \in 1..16: CallerInputByte[227376 + j - 1] = <<101, 115, 117, 108, 116, 115, 46, 114, 101, 109, 111, 118, 101, 76, 97, 115>>[j] \* CallerInputPage14212
    /\ \A j \in 1..16: CallerInputByte[227392 + j - 1] = <<116, 40, 41, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14213
    /\ \A j \in 1..16: CallerInputByte[227408 + j - 1] = <<32, 32, 32, 32, 114, 101, 115, 117, 108, 116, 115, 46, 97, 112, 112, 101>>[j] \* CallerInputPage14214
    /\ \A j \in 1..16: CallerInputByte[227424 + j - 1] = <<110, 100, 40, 46, 105, 102, 69, 108, 115, 101, 40, 99, 111, 110, 100, 105>>[j] \* CallerInputPage14215
    /\ \A j \in 1..16: CallerInputByte[227440 + j - 1] = <<116, 105, 111, 110, 44, 32, 121, 101, 115, 44, 32, 110, 111, 41, 41, 10>>[j] \* CallerInputPage14216
    /\ \A j \in 1..16: CallerInputByte[227456 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 99, 97, 115, 101>>[j] \* CallerInputPage14217
    /\ \A j \in 1..16: CallerInputByte[227472 + j - 1] = <<32, 46, 101, 120, 105, 115, 116, 101, 110, 116, 105, 97, 108, 40, 108, 101>>[j] \* CallerInputPage14218
    /\ \A j \in 1..16: CallerInputByte[227488 + j - 1] = <<116, 32, 98, 105, 110, 100, 101, 114, 44, 32, 108, 101, 116, 32, 100, 111>>[j] \* CallerInputPage14219
    /\ \A j \in 1..16: CallerInputByte[227504 + j - 1] = <<109, 97, 105, 110, 41, 58, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14220
    /\ \A j \in 1..16: CallerInputByte[227520 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 114, 101, 115, 117, 108, 116, 115, 46, 97>>[j] \* CallerInputPage14221
    /\ \A j \in 1..16: CallerInputByte[227536 + j - 1] = <<112, 112, 101, 110, 100, 40, 46, 101, 120, 105, 115, 116, 115, 65, 99, 116>>[j] \* CallerInputPage14222
    /\ \A j \in 1..16: CallerInputByte[227552 + j - 1] = <<105, 111, 110, 40, 98, 105, 110, 100, 101, 114, 44, 32, 100, 111, 109, 97>>[j] \* CallerInputPage14223
    /\ \A j \in 1..16: CallerInputByte[227568 + j - 1] = <<105, 110, 44, 32, 114, 101, 115, 117, 108, 116, 115, 46, 114, 101, 109, 111>>[j] \* CallerInputPage14224
    /\ \A j \in 1..16: CallerInputByte[227584 + j - 1] = <<118, 101, 76, 97, 115, 116, 40, 41, 41, 41, 10, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14225
    /\ \A j \in 1..16: CallerInputByte[227600 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 99, 97, 115, 101, 32, 46, 100, 101, 102>>[j] \* CallerInputPage14226
    /\ \A j \in 1..16: CallerInputByte[227616 + j - 1] = <<105, 110, 105, 116, 105, 111, 110, 40, 108, 101, 116, 32, 98, 105, 110, 100>>[j] \* CallerInputPage14227
    /\ \A j \in 1..16: CallerInputByte[227632 + j - 1] = <<101, 114, 44, 32, 108, 101, 116, 32, 118, 97, 108, 117, 101, 41, 58, 10>>[j] \* CallerInputPage14228
    /\ \A j \in 1..16: CallerInputByte[227648 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14229
    /\ \A j \in 1..16: CallerInputByte[227664 + j - 1] = <<114, 101, 115, 117, 108, 116, 115, 46, 97, 112, 112, 101, 110, 100, 40, 46>>[j] \* CallerInputPage14230
    /\ \A j \in 1..16: CallerInputByte[227680 + j - 1] = <<100, 101, 102, 105, 110, 101, 40, 98, 105, 110, 100, 101, 114, 44, 32, 118>>[j] \* CallerInputPage14231
    /\ \A j \in 1..16: CallerInputByte[227696 + j - 1] = <<97, 108, 117, 101, 44, 32, 114, 101, 115, 117, 108, 116, 115, 46, 114, 101>>[j] \* CallerInputPage14232
    /\ \A j \in 1..16: CallerInputByte[227712 + j - 1] = <<109, 111, 118, 101, 76, 97, 115, 116, 40, 41, 41, 41, 10, 32, 32, 32>>[j] \* CallerInputPage14233
    /\ \A j \in 1..16: CallerInputByte[227728 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 125, 10, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14234
    /\ \A j \in 1..16: CallerInputByte[227744 + j - 1] = <<32, 32, 32, 125, 10, 32, 32, 32, 32, 32, 32, 32, 32, 114, 101, 116>>[j] \* CallerInputPage14235
    /\ \A j \in 1..16: CallerInputByte[227760 + j - 1] = <<117, 114, 110, 32, 114, 101, 115, 117, 108, 116, 115, 91, 48, 93, 10, 32>>[j] \* CallerInputPage14236
    /\ \A j \in 1..16: CallerInputByte[227984 + j - 1] = <<69, 120, 112, 114, 32, 123, 10, 32, 32, 32, 32, 32, 32, 32, 32, 108>>[j] \* CallerInputPage14250
    /\ \A j \in 1..16: CallerInputByte[228000 + j - 1] = <<101, 116, 32, 110, 111, 114, 109, 97, 108, 105, 122, 101, 100, 32, 61, 32>>[j] \* CallerInputPage14251
    /\ \A j \in 1..16: CallerInputByte[228016 + j - 1] = <<99, 111, 109, 112, 108, 101, 116, 101, 40, 97, 99, 116, 105, 111, 110, 44>>[j] \* CallerInputPage14252
    /\ \A j \in 1..16: CallerInputByte[228032 + j - 1] = <<32, 118, 97, 114, 105, 97, 98, 108, 101, 115, 58, 32, 118, 97, 114, 105>>[j] \* CallerInputPage14253
    /\ \A j \in 1..16: CallerInputByte[228048 + j - 1] = <<97, 98, 108, 101, 115, 44, 32, 114, 101, 110, 97, 109, 105, 110, 103, 68>>[j] \* CallerInputPage14254
    /\ \A j \in 1..16: CallerInputByte[228064 + j - 1] = <<101, 102, 105, 110, 105, 116, 105, 111, 110, 58, 32, 114, 101, 110, 97, 109>>[j] \* CallerInputPage14255
    /\ \A j \in 1..16: CallerInputByte[228080 + j - 1] = <<105, 110, 103, 68, 101, 102, 105, 110, 105, 116, 105, 111, 110, 41, 10, 32>>[j] \* CallerInputPage14256
    /\ \A j \in 1..16: CallerInputByte[228096 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 116, 114, 121, 32, 83, 116, 114, 97, 105>>[j] \* CallerInputPage14257
    /\ \A j \in 1..16: CallerInputByte[228112 + j - 1] = <<103, 104, 116, 76, 105, 110, 101, 65, 115, 115, 105, 103, 110, 109, 101, 110>>[j] \* CallerInputPage14258
    /\ \A j \in 1..16: CallerInputByte[228128 + j - 1] = <<116, 67, 104, 101, 99, 107, 46, 118, 101, 114, 105, 102, 121, 78, 111, 114>>[j] \* CallerInputPage14259
    /\ \A j \in 1..16: CallerInputByte[228144 + j - 1] = <<109, 97, 108, 105, 122, 97, 116, 105, 111, 110, 40, 97, 99, 116, 105, 111>>[j] \* CallerInputPage14260
    /\ \A j \in 1..16: CallerInputByte[228160 + j - 1] = <<110, 44, 32, 110, 111, 114, 109, 97, 108, 105, 122, 101, 100, 58, 32, 110>>[j] \* CallerInputPage14261
    /\ \A j \in 1..16: CallerInputByte[228176 + j - 1] = <<111, 114, 109, 97, 108, 105, 122, 101, 100, 44, 10, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14262
    /\ \A j \in 1..16: CallerInputByte[228192 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 118, 97, 114, 105, 97, 98, 108, 101, 115>>[j] \* CallerInputPage14263
    /\ \A j \in 1..16: CallerInputByte[228208 + j - 1] = <<58, 32, 118, 97, 114, 105, 97, 98, 108, 101, 115, 44, 32, 97, 116, 58>>[j] \* CallerInputPage14264
    /\ \A j \in 1..16: CallerInputByte[228224 + j - 1] = <<32, 112, 97, 116, 104, 41, 10, 32, 32, 32, 32, 32, 32, 32, 32, 114>>[j] \* CallerInputPage14265
    /\ \A j \in 1..16: CallerInputByte[228240 + j - 1] = <<101, 116, 117, 114, 110, 32, 110, 111, 114, 109, 97, 108, 105, 122, 101, 100>>[j] \* CallerInputPage14266

LOCAL THEOREM GuardedFrameBytes223Matches == GuardedFrameBytes223
    BY ONLY CallerInputPageBlock223AtFileOffsets, PTL DEF GuardedFrameBytes223

LOCAL GuardedFrameBytes231 ==
    /\ \A j \in 1..16: CallerInputByte[236224 + j - 1] = <<109, 115, 10, 32, 32, 32, 32, 125, 10, 10, 32, 32, 32, 32, 112, 114>>[j] \* CallerInputPage14765
    /\ \A j \in 1..16: CallerInputByte[236240 + j - 1] = <<105, 118, 97, 116, 101, 32, 115, 116, 97, 116, 105, 99, 32, 102, 117, 110>>[j] \* CallerInputPage14766
    /\ \A j \in 1..16: CallerInputByte[236256 + j - 1] = <<99, 32, 99, 111, 109, 98, 105, 110, 101, 40, 10, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14767
    /\ \A j \in 1..16: CallerInputByte[236272 + j - 1] = <<32, 32, 32, 95, 32, 97, 99, 116, 105, 111, 110, 115, 58, 32, 91, 65>>[j] \* CallerInputPage14768
    /\ \A j \in 1..16: CallerInputByte[236288 + j - 1] = <<99, 116, 105, 111, 110, 69, 120, 112, 114, 93, 44, 10, 32, 32, 32, 32>>[j] \* CallerInputPage14769
    /\ \A j \in 1..16: CallerInputByte[236304 + j - 1] = <<32, 32, 32, 32, 119, 105, 116, 104, 32, 111, 112, 101, 114, 97, 116, 105>>[j] \* CallerInputPage14770
    /\ \A j \in 1..16: CallerInputByte[236320 + j - 1] = <<111, 110, 58, 32, 40, 65, 99, 116, 105, 111, 110, 69, 120, 112, 114, 44>>[j] \* CallerInputPage14771
    /\ \A j \in 1..16: CallerInputByte[236336 + j - 1] = <<32, 65, 99, 116, 105, 111, 110, 69, 120, 112, 114, 41, 32, 45, 62, 32>>[j] \* CallerInputPage14772
    /\ \A j \in 1..16: CallerInputByte[236352 + j - 1] = <<65, 99, 116, 105, 111, 110, 69, 120, 112, 114, 10, 32, 32, 32, 32, 41>>[j] \* CallerInputPage14773
    /\ \A j \in 1..16: CallerInputByte[236368 + j - 1] = <<32, 45, 62, 32, 65, 99, 116, 105, 111, 110, 69, 120, 112, 114, 63, 32>>[j] \* CallerInputPage14774
    /\ \A j \in 1..16: CallerInputByte[236384 + j - 1] = <<123, 10, 32, 32, 32, 32, 32, 32, 32, 32, 118, 97, 114, 32, 108, 101>>[j] \* CallerInputPage14775
    /\ \A j \in 1..16: CallerInputByte[236400 + j - 1] = <<118, 101, 108, 32, 61, 32, 97, 99, 116, 105, 111, 110, 115, 10, 32, 32>>[j] \* CallerInputPage14776
    /\ \A j \in 1..16: CallerInputByte[236416 + j - 1] = <<32, 32, 32, 32, 32, 32, 119, 104, 105, 108, 101, 32, 108, 101, 118, 101>>[j] \* CallerInputPage14777
    /\ \A j \in 1..16: CallerInputByte[236432 + j - 1] = <<108, 46, 99, 111, 117, 110, 116, 32, 62, 32, 49, 32, 123, 10, 32, 32>>[j] \* CallerInputPage14778
    /\ \A j \in 1..16: CallerInputByte[236448 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 118, 97, 114, 32, 110, 101>>[j] \* CallerInputPage14779
    /\ \A j \in 1..16: CallerInputByte[236464 + j - 1] = <<120, 116, 58, 32, 91, 65, 99, 116, 105, 111, 110, 69, 120, 112, 114, 93>>[j] \* CallerInputPage14780
    /\ \A j \in 1..16: CallerInputByte[236480 + j - 1] = <<32, 61, 32, 91, 93, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14781
    /\ \A j \in 1..16: CallerInputByte[236496 + j - 1] = <<32, 32, 110, 101, 120, 116, 46, 114, 101, 115, 101, 114, 118, 101, 67, 97>>[j] \* CallerInputPage14782
    /\ \A j \in 1..16: CallerInputByte[236512 + j - 1] = <<112, 97, 99, 105, 116, 121, 40, 40, 108, 101, 118, 101, 108, 46, 99, 111>>[j] \* CallerInputPage14783
    /\ \A j \in 1..16: CallerInputByte[236528 + j - 1] = <<117, 110, 116, 32, 43, 32, 49, 41, 32, 47, 32, 50, 41, 10, 32, 32>>[j] \* CallerInputPage14784

LOCAL THEOREM GuardedFrameBytes231Matches == GuardedFrameBytes231
    BY ONLY CallerInputPageBlock231AtFileOffsets, PTL DEF GuardedFrameBytes231

LOCAL GuardedFrameBytes232 ==
    /\ \A j \in 1..16: CallerInputByte[236544 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 118, 97, 114, 32, 105, 110>>[j] \* CallerInputPage14785
    /\ \A j \in 1..16: CallerInputByte[236560 + j - 1] = <<100, 101, 120, 32, 61, 32, 48, 10, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14786
    /\ \A j \in 1..16: CallerInputByte[236576 + j - 1] = <<32, 32, 32, 32, 119, 104, 105, 108, 101, 32, 105, 110, 100, 101, 120, 32>>[j] \* CallerInputPage14787
    /\ \A j \in 1..16: CallerInputByte[236592 + j - 1] = <<60, 32, 108, 101, 118, 101, 108, 46, 99, 111, 117, 110, 116, 32, 123, 10>>[j] \* CallerInputPage14788
    /\ \A j \in 1..16: CallerInputByte[236608 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14789
    /\ \A j \in 1..16: CallerInputByte[236624 + j - 1] = <<105, 102, 32, 108, 101, 118, 101, 108, 46, 105, 110, 100, 105, 99, 101, 115>>[j] \* CallerInputPage14790
    /\ \A j \in 1..16: CallerInputByte[236640 + j - 1] = <<46, 99, 111, 110, 116, 97, 105, 110, 115, 40, 105, 110, 100, 101, 120, 32>>[j] \* CallerInputPage14791
    /\ \A j \in 1..16: CallerInputByte[236656 + j - 1] = <<43, 32, 49, 41, 32, 123, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14792
    /\ \A j \in 1..16: CallerInputByte[236672 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 110, 101, 120, 116, 46>>[j] \* CallerInputPage14793
    /\ \A j \in 1..16: CallerInputByte[236688 + j - 1] = <<97, 112, 112, 101, 110, 100, 40, 111, 112, 101, 114, 97, 116, 105, 111, 110>>[j] \* CallerInputPage14794
    /\ \A j \in 1..16: CallerInputByte[236704 + j - 1] = <<40, 108, 101, 118, 101, 108, 91, 105, 110, 100, 101, 120, 93, 44, 32, 108>>[j] \* CallerInputPage14795
    /\ \A j \in 1..16: CallerInputByte[236720 + j - 1] = <<101, 118, 101, 108, 91, 105, 110, 100, 101, 120, 32, 43, 32, 49, 93, 41>>[j] \* CallerInputPage14796
    /\ \A j \in 1..16: CallerInputByte[236736 + j - 1] = <<41, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14797
    /\ \A j \in 1..16: CallerInputByte[236752 + j - 1] = <<32, 32, 125, 32, 101, 108, 115, 101, 32, 123, 10, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14798
    /\ \A j \in 1..16: CallerInputByte[236768 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 110>>[j] \* CallerInputPage14799
    /\ \A j \in 1..16: CallerInputByte[236784 + j - 1] = <<101, 120, 116, 46, 97, 112, 112, 101, 110, 100, 40, 108, 101, 118, 101, 108>>[j] \* CallerInputPage14800
    /\ \A j \in 1..16: CallerInputByte[236800 + j - 1] = <<91, 105, 110, 100, 101, 120, 93, 41, 10, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14801
    /\ \A j \in 1..16: CallerInputByte[236816 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 125, 10, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14802
    /\ \A j \in 1..16: CallerInputByte[236832 + j - 1] = <<32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 105, 110, 100, 101, 120>>[j] \* CallerInputPage14803
    /\ \A j \in 1..16: CallerInputByte[236848 + j - 1] = <<32, 43, 61, 32, 50, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14804
    /\ \A j \in 1..16: CallerInputByte[236864 + j - 1] = <<32, 32, 125, 10, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32, 32>>[j] \* CallerInputPage14805
    /\ \A j \in 1..16: CallerInputByte[236880 + j - 1] = <<108, 101, 118, 101, 108, 32, 61, 32, 110, 101, 120, 116, 10, 32, 32, 32>>[j] \* CallerInputPage14806
    /\ \A j \in 1..16: CallerInputByte[236896 + j - 1] = <<32, 32, 32, 32, 32, 125, 10, 32, 32, 32, 32, 32, 32, 32, 32, 114>>[j] \* CallerInputPage14807
    /\ \A j \in 1..16: CallerInputByte[236912 + j - 1] = <<101, 116, 117, 114, 110, 32, 108, 101, 118, 101, 108, 46, 102, 105, 114, 115>>[j] \* CallerInputPage14808
    /\ \A j \in 1..16: CallerInputByte[236928 + j - 1] = <<116, 10, 32, 32, 32, 32, 125, 10, 125, 10, 0, 0, 0, 0, 0, 0>>[j] \* CallerInputPage14809

LOCAL THEOREM GuardedFrameBytes232Matches == GuardedFrameBytes232
    BY ONLY CallerInputPageBlock232AtFileOffsets, PTL DEF GuardedFrameBytes232

GuardedFrameSource == GuardedFrameBytes176 /\ GuardedFrameBytes177 /\ GuardedFrameBytes179 /\ GuardedFrameBytes209 /\ GuardedFrameBytes210 /\ GuardedFrameBytes211 /\ GuardedFrameBytes219 /\ GuardedFrameBytes220 /\ GuardedFrameBytes221 /\ GuardedFrameBytes222 /\ GuardedFrameBytes223 /\ GuardedFrameBytes231 /\ GuardedFrameBytes232

THEOREM RecognizedGuardedFrameOperations == GuardedFrameSource
    BY ONLY GuardedFrameBytes176Matches, GuardedFrameBytes177Matches, GuardedFrameBytes179Matches, GuardedFrameBytes209Matches, GuardedFrameBytes210Matches, GuardedFrameBytes211Matches, GuardedFrameBytes219Matches, GuardedFrameBytes220Matches, GuardedFrameBytes221Matches, GuardedFrameBytes222Matches, GuardedFrameBytes223Matches, GuardedFrameBytes231Matches, GuardedFrameBytes232Matches DEF GuardedFrameSource

\* The selected scalar sequential branch has a program counter and no loop
\* predicate. lowered is the actual lower call's returned tuple.
GuardedSequentialSourceBody(lowered,location) ==
    IF GuardedFrameSource
    THEN [kind |-> "and",
          left |-> [kind |-> "guard", value |-> [kind |-> "equal",
                     left |-> [kind |-> "programCounter"], right |-> location]],
          right |-> lowered.action]
    ELSE "unrecognized sequential source action"

LOCAL GuardedEntryCanRun(action) ==
    /\ action.kind="and" /\ action.left.kind="guard"
    /\ action.left.value # [kind |-> "bool", value |-> FALSE]
    /\ action.right.kind="define"

\* Project the initial visit through the .and flattening, the guard visit,
\* and the first .define. On that visit pending is empty after its pop,
\* so the pending-sibling name check cannot rename the binder.
GuardedFirstFrameSuspension(action) ==
    IF GuardedFrameSource /\ GuardedEntryCanRun(action)
    THEN LET pendingAfterAnd == <<action.right,action.left>>
             guard == pendingAfterAnd[2]
             pendingAfterGuard == <<pendingAfterAnd[1]>>
             definition == pendingAfterGuard[1]
         IN [prepend |-> <<guard>>,
             definition |-> [name |-> definition.name, value |-> definition.value],
             availableVisit |-> [pending |-> <<definition.body>>, defined |-> {}]]
    ELSE "outside guarded definition frame"

\* .definition rebuilds from the returned continuation; .prepend combines
\* two elements in a single pairing round. The caller returns this result
\* from checkedComplete after its normalization check returns normally.
LOCAL GuardedFrameChildInput(action) == GuardedFirstFrameSuspension(action).availableVisit

LOCAL GuardedFrameAfterChild(action,value) ==
    LET saved == GuardedFirstFrameSuspension(action)
        definition == [kind |-> "define", name |-> saved.definition.name,
                       value |-> saved.definition.value, body |-> value]
    IN [kind |-> "and", left |-> saved.prepend[1], right |-> definition]

ActualGuardedFrameCompletion(action,CompleteChild(_,_),Accept(_,_)) ==
    IF GuardedFrameSource /\ GuardedEntryCanRun(action)
    THEN LET next == GuardedFrameChildInput(action)
             completed == GuardedFrameAfterChild(action,CompleteChild(next.pending,next.defined))
         IN IF Accept(action,completed) THEN completed ELSE "frame normalization rejected"
    ELSE "outside guarded definition frame"

THEOREM TheGuardedLowererPassesTheSameFirstDefinitionToFrameCompletion ==
    ASSUME NEW lowered, NEW location, lowered.action.kind="define", NEW value
    PROVE LET source == GuardedSequentialSourceBody(lowered,location)
          IN /\ GuardedEntryCanRun(source) /\ source.left.kind="guard"
             /\ GuardedFrameChildInput(source)=[pending |-> <<lowered.action.body>>, defined |-> {}]
             /\ GuardedFrameAfterChild(source,value)=
                    [kind |-> "and", left |-> source.left,
                     right |-> [kind |-> "define", name |-> lowered.action.name,
                                value |-> lowered.action.value, body |-> value]]
PROOF
<1>. DEFINE source == GuardedSequentialSourceBody(lowered,location)
            saved == GuardedFirstFrameSuspension(source)
<1>source. /\ source.kind="and" /\ source.right=lowered.action
           /\ source.left.kind="guard" /\ source.left.value.kind="equal"
    BY ONLY RecognizedGuardedFrameOperations,SMT DEF source,GuardedSequentialSourceBody
<1>entry. GuardedEntryCanRun(source)
    BY ONLY <1>source,(lowered.action.kind="define"),SMT DEF GuardedEntryCanRun
<1>suspension. saved=
    [prepend |-> <<source.left>>,
     definition |-> [name |-> lowered.action.name, value |-> lowered.action.value],
     availableVisit |-> [pending |-> <<lowered.action.body>>, defined |-> {}]]
    BY ONLY RecognizedGuardedFrameOperations,<1>source,<1>entry,IsaM("simp"),SMT
        DEF saved,GuardedFirstFrameSuspension
<1>child. GuardedFrameChildInput(source)=[pending |-> <<lowered.action.body>>, defined |-> {}]
    BY ONLY <1>suspension,IsaM("simp"),SMT DEF GuardedFrameChildInput,saved
<1>frame. GuardedFrameAfterChild(source,value)=
              [kind |-> "and", left |-> source.left,
               right |-> [kind |-> "define", name |-> lowered.action.name,
                          value |-> lowered.action.value, body |-> value]]
    BY ONLY <1>suspension,IsaM("simp"),SMT DEF GuardedFrameAfterChild,saved
<1>. QED BY ONLY <1>source,<1>entry,<1>child,<1>frame DEF source

THEOREM TheReturnedGuardedFrameRestoresItsOriginalControlGuardAndDefinition ==
    ASSUME NEW lowered, NEW location, lowered.action.kind="define",
           NEW CompleteChild(_,_), NEW Accept(_,_),
           ActualGuardedFrameCompletion(GuardedSequentialSourceBody(lowered,location),CompleteChild,Accept)
               # "frame normalization rejected"
    PROVE LET source == GuardedSequentialSourceBody(lowered,location)
              completed == ActualGuardedFrameCompletion(source,CompleteChild,Accept)
          IN /\ completed.kind="and"
             /\ completed.left=source.left /\ completed.left.kind="guard"
             /\ completed.right=[kind |-> "define", name |-> lowered.action.name,
                                  value |-> lowered.action.value,
                                  body |-> CompleteChild(<<lowered.action.body>>, {})]
PROOF
<1>. DEFINE source == GuardedSequentialSourceBody(lowered,location)
            completion == ActualGuardedFrameCompletion(source,CompleteChild,Accept)
            value == CompleteChild(<<lowered.action.body>>, {})
            definition == [kind |-> "define", name |-> lowered.action.name, value |-> lowered.action.value,
                           body |-> value]
            framed == [kind |-> "and", left |-> source.left, right |-> definition]
<1>frame. /\ GuardedEntryCanRun(source) /\ source.left.kind="guard"
          /\ GuardedFrameChildInput(source)=[pending |-> <<lowered.action.body>>, defined |-> {}]
          /\ GuardedFrameAfterChild(source,value)=framed
    BY ONLY (lowered.action.kind="define"),TheGuardedLowererPassesTheSameFirstDefinitionToFrameCompletion,
        SMT DEF source,framed,definition
<1>selected. completion=IF Accept(source,framed) THEN framed ELSE "frame normalization rejected"
    BY ONLY <1>frame,RecognizedGuardedFrameOperations,IsaM("simp"),SMT
        DEF completion,ActualGuardedFrameCompletion,value
<1>continued. completion=framed
    BY ONLY <1>selected,
        (ActualGuardedFrameCompletion(GuardedSequentialSourceBody(lowered,location),CompleteChild,Accept)
             # "frame normalization rejected"),SMT DEF completion,source
<1>fields. /\ completion.kind="and"
            /\ completion.left=source.left /\ completion.left.kind="guard"
            /\ completion.right=definition
    BY ONLY <1>continued,<1>frame,IsaM("simp"),SMT DEF framed
<1>. QED BY ONLY <1>fields DEF completion,source,definition,value

\* On the definition-only continuation, each visit has exactly one item.
\* The projected descent records the child field that was passed to visit.
LOCAL ScalarFrameCalls(root,count) ==
    LET calls[i \in 1..(count+1)] ==
           IF i=1 THEN root ELSE calls[i-1].body
    IN calls

LOCAL RestoredFrameDefinition(node,child) ==
    [kind |-> "define", name |-> node.name, value |-> node.value, body |-> child]

LOCAL ScalarFrameReturns(calls,count,terminal) ==
    LET returned[k \in 0..count] ==
           IF k=0 THEN terminal
           ELSE RestoredFrameDefinition(calls[count+1-k],returned[k-1])
    IN returned

\* The bound counts the known source definition prefix. CompleteTerminal
\* denotes the actual visit of the child left after all those definitions.
ScalarFrameTerminalInput(root,count) == ScalarFrameCalls(root,count)[count+1]

ScalarFrameDefinitionColumn(root,count,terminal) ==
    LET calls == ScalarFrameCalls(root,count)
        returns == ScalarFrameReturns(calls,count,terminal)
    IN [i \in 1..(count+1) |-> returns[count+1-i]]

ActualScalarFrameCompletion(root,count,CompleteTerminal(_)) ==
    IF GuardedFrameSource
    THEN ScalarFrameDefinitionColumn(root,count,CompleteTerminal(ScalarFrameTerminalInput(root,count)))[1]
    ELSE "unrecognized scalar frame completion"

SourceFrameDefinitionPrefix(root,source,count) ==
    /\ DOMAIN source=1..(count+1) /\ source[1]=root
    /\ \A i \in 1..count : source[i].kind="define" /\ source[i].body=source[i+1]

THEOREM TheSingletonFrameCompletionRetainsEveryDefinitionAndItsOrder ==
    ASSUME NEW root, NEW source, NEW count \in Nat, NEW terminal,
           SourceFrameDefinitionPrefix(root,source,count)
    PROVE LET column == ScalarFrameDefinitionColumn(root,count,terminal)
          IN /\ ScalarFrameTerminalInput(root,count)=source[count+1]
             /\ DOMAIN column=1..(count+1)
             /\ column[count+1]=terminal
             /\ \A i \in 1..count :
                   column[i]=[kind |-> "define", name |-> source[i].name,
                               value |-> source[i].value, body |-> column[i+1]]
PROOF
<1>. DEFINE calls == ScalarFrameCalls(root,count)
            returns == ScalarFrameReturns(calls,count,terminal)
            column == ScalarFrameDefinitionColumn(root,count,terminal)
            descend(previous,index) == previous.body
            unwind(child,k) == RestoredFrameDefinition(calls[count+1-k],child)
<1>nat. 0 \in Nat /\ 1 \in Nat /\ count+1 \in Nat
    BY ONLY (count \in Nat),SMT
<1>calls. FiniteNatInductiveDefConclusion(calls,root,descend,1,count+1)
    <2>spec. FiniteNatInductiveDefHypothesis(calls,root,descend,1,count+1)
        BY ONLY DEF FiniteNatInductiveDefHypothesis,calls,ScalarFrameCalls,descend
    <2>. QED BY ONLY <2>spec,<1>nat,FiniteNatInductiveDef,IsaM("blast")
<1>law. calls=[i \in 1..(count+1) |-> IF i=1 THEN root ELSE calls[i-1].body]
    BY ONLY <1>calls DEF FiniteNatInductiveDefConclusion,descend
<1>entry. /\ source[1]=root /\ \A i \in 1..count : source[i].body=source[i+1]
    BY ONLY SourceFrameDefinitionPrefix(root,source,count) DEF SourceFrameDefinitionPrefix
<1>. DEFINE P(k) == k <= count => calls[k+1]=source[k+1]
<1>zero. P(0)
    BY ONLY <1>law,<1>entry,(count \in Nat),SMT DEF P
<1>next. \A k \in Nat : P(k) => P(k+1)
    <2>. TAKE k \in Nat
    <2>nontrivial. ASSUME P(k), k+1 <= count
                   PROVE calls[k+1+1]=source[k+1+1]
        <3>index. /\ k <= count /\ k+1 \in 1..count
                  /\ k+1+1 \in 1..(count+1) /\ k+1+1 # 1 /\ k+1+1-1=k+1
            BY ONLY (k \in Nat),(count \in Nat),(k+1 <= count),SMT
        <3>current. calls[k+1]=source[k+1]
            BY ONLY <3>index,P(k),PTL DEF P
        <3>child. calls[k+1+1]=calls[k+1].body /\ source[k+1+1]=source[k+1].body
            BY ONLY <1>law,<1>entry,<3>index,SMT
        <3>. QED BY ONLY <3>current,<3>child,SMT
    <2>. QED BY ONLY <2>nontrivial,IsaM("blast"),SMT DEF P
<1>all. \A k \in Nat : P(k)
    BY ONLY <1>zero,<1>next,NatInduction
<1>same. \A i \in 1..(count+1) : calls[i]=source[i]
    <2>. TAKE i \in 1..(count+1)
    <2>index. /\ i-1 \in Nat /\ i-1 <= count /\ i-1+1=i
        BY ONLY (i \in 1..(count+1)),(count \in Nat),SMT
    <2>. QED BY ONLY <2>index,<1>all,SMT DEF P
<1>returns. FiniteNatInductiveDefConclusion(returns,terminal,unwind,0,count)
    <2>spec. FiniteNatInductiveDefHypothesis(returns,terminal,unwind,0,count)
        BY ONLY DEF FiniteNatInductiveDefHypothesis,returns,ScalarFrameReturns,unwind
    <2>. QED BY ONLY <2>spec,<1>nat,(count \in Nat),FiniteNatInductiveDef,IsaM("blast")
<1>unwindLaw. returns=[k \in 0..count |-> IF k=0 THEN terminal ELSE unwind(returns[k-1],k)]
    BY ONLY <1>returns DEF FiniteNatInductiveDefConclusion
<1>terminalInput. ScalarFrameTerminalInput(root,count)=source[count+1]
    BY ONLY <1>same,(count \in Nat),SMT DEF ScalarFrameTerminalInput,calls
<1>end. DOMAIN column=1..(count+1) /\ column[count+1]=terminal
    BY ONLY <1>unwindLaw,(count \in Nat),SMT DEF column,ScalarFrameDefinitionColumn
<1>each. \A i \in 1..count :
             column[i]=[kind |-> "define", name |-> source[i].name,
                         value |-> source[i].value, body |-> column[i+1]]
    <2>. TAKE i \in 1..count
    <2>depth. /\ count+1-i \in 0..count /\ count+1-i # 0
              /\ count+1-(count+1-i)=i
              /\ count+1-i-1=count+1-(i+1)
              /\ i \in 1..(count+1) /\ i+1 \in 1..(count+1)
        BY ONLY (i \in 1..count),(count \in Nat),SMT
    <2>input. /\ column[i]=returns[count+1-i] /\ column[i+1]=returns[count+1-i-1]
        BY ONLY <2>depth,SMT DEF column,ScalarFrameDefinitionColumn
    <2>output. returns[count+1-i]=unwind(returns[count+1-i-1],count+1-i)
        BY ONLY <2>depth,<1>unwindLaw,SMT
    <2>. QED BY ONLY (i \in 1..count),<2>depth,<2>input,<2>output,<1>same,SMT DEF unwind,RestoredFrameDefinition
<1>. QED BY ONLY <1>terminalInput,<1>end,<1>each DEF column

GuardedAssignmentFrameReturn(lowered,location,count,CompleteTerminal(_),Accept(_,_)) ==
    LET source == GuardedSequentialSourceBody(lowered,location)
        child(pending,defined) == ActualScalarFrameCompletion(pending[1],count-1,CompleteTerminal)
    IN IF count=0
       THEN LET completed == CompleteTerminal(source)
            IN IF Accept(source,completed) THEN completed ELSE "frame normalization rejected"
       ELSE ActualGuardedFrameCompletion(source,child,Accept)

THEOREM TheReturnedGuardedBlockRetainsItsEntireDefinitionColumn ==
    ASSUME NEW lowered, NEW location, NEW source, NEW count \in Nat,
           NEW CompleteTerminal(_), NEW Accept(_,_),
           SourceFrameDefinitionPrefix(lowered.action,source,count),
           GuardedAssignmentFrameReturn(lowered,location,count,CompleteTerminal,Accept)
               # "frame normalization rejected"
    PROVE \E column,start :
        LET completed == GuardedAssignmentFrameReturn(lowered,location,count,CompleteTerminal,Accept)
        IN /\ start \in Nat
           /\ IF count=0
              THEN start=0 /\ SourceFrameDefinitionPrefix(completed,column,count)
              ELSE /\ start=2 /\ completed.kind="and" /\ completed.left.kind="guard"
                   /\ SourceFrameDefinitionPrefix(completed.right,column,count)
           /\ \A i \in 1..count :
                 column[i].name=source[i].name /\ column[i].value=source[i].value
PROOF
<1>. DEFINE completed == GuardedAssignmentFrameReturn(lowered,location,count,CompleteTerminal,Accept)
<1>empty. CASE count=0
    <2>. WITNESS <<completed>>,0
    <2>. QED BY ONLY <1>empty,IsaM("simp"),SMT DEF completed,SourceFrameDefinitionPrefix
<1>nonempty. CASE count#0
    <2>. DEFINE rest == count-1
                childRoot == lowered.action.body
                tail == [i \in 1..count |-> source[i+1]]
                childTerminal == CompleteTerminal(tail[rest+1])
                childColumn == ScalarFrameDefinitionColumn(childRoot,rest,childTerminal)
                guardSource == GuardedSequentialSourceBody(lowered,location)
                child(pending,defined) == ActualScalarFrameCompletion(pending[1],rest,CompleteTerminal)
                column == [i \in 1..(count+1) |-> IF i=1 THEN completed.right ELSE childColumn[i-1]]
    <2>bounds. /\ count>0 /\ rest \in Nat /\ rest+1=count
        BY ONLY <1>nonempty,(count \in Nat),SMT DEF rest
    <2>first. /\ lowered.action=source[1] /\ lowered.action.kind="define"
              /\ childRoot=source[2]
        BY ONLY <2>bounds,SourceFrameDefinitionPrefix(lowered.action,source,count),SMT
            DEF SourceFrameDefinitionPrefix,childRoot
    <2>tail. SourceFrameDefinitionPrefix(childRoot,tail,rest)
        BY ONLY <2>first,<2>bounds,SourceFrameDefinitionPrefix(lowered.action,source,count),SMT
            DEF SourceFrameDefinitionPrefix,tail
    <2>frames. /\ ScalarFrameTerminalInput(childRoot,rest)=tail[rest+1]
                /\ DOMAIN childColumn=1..(rest+1)
                /\ childColumn[rest+1]=childTerminal
                /\ \A i \in 1..rest :
                        childColumn[i]=[kind |-> "define", name |-> tail[i].name,
                                        value |-> tail[i].value, body |-> childColumn[i+1]]
        BY ONLY <2>tail,<2>bounds,TheSingletonFrameCompletionRetainsEveryDefinitionAndItsOrder,IsaM("blast"),SMT DEF childColumn
    <2>childCompletion. childColumn[1]=ActualScalarFrameCompletion(childRoot,rest,CompleteTerminal)
        BY ONLY <2>frames,RecognizedGuardedFrameOperations,SMT
            DEF childColumn,childTerminal,ActualScalarFrameCompletion
    <2>passed. completed=ActualGuardedFrameCompletion(guardSource,child,Accept)
        BY ONLY <1>nonempty,SMT DEF completed,GuardedAssignmentFrameReturn,guardSource,child,rest
    <2>restored. /\ completed.kind="and" /\ completed.left.kind="guard"
                 /\ completed.right=[kind |-> "define", name |-> source[1].name,
                                      value |-> source[1].value, body |-> childColumn[1]]
        <3>. DEFINE definition == [kind |-> "define", name |-> lowered.action.name,
                                    value |-> lowered.action.value, body |-> childColumn[1]]
                    framed == [kind |-> "and", left |-> guardSource.left, right |-> definition]
        <3>sameChild. child(<<lowered.action.body>>, {})=childColumn[1]
            BY ONLY <2>childCompletion,IsaM("simp"),SMT DEF child,childRoot
        <3>frame. /\ GuardedEntryCanRun(guardSource) /\ guardSource.left.kind="guard"
                  /\ GuardedFrameChildInput(guardSource)=[pending |-> <<lowered.action.body>>, defined |-> {}]
                  /\ GuardedFrameAfterChild(guardSource,childColumn[1])=framed
            BY ONLY <2>first,TheGuardedLowererPassesTheSameFirstDefinitionToFrameCompletion,
                SMT DEF guardSource,framed,definition
        <3>selected. completed=IF Accept(guardSource,framed) THEN framed ELSE "frame normalization rejected"
            BY ONLY <2>passed,<3>sameChild,<3>frame,RecognizedGuardedFrameOperations,IsaM("simp"),SMT
                DEF ActualGuardedFrameCompletion
        <3>accepted. completed=framed
            BY ONLY <3>selected,
                (GuardedAssignmentFrameReturn(lowered,location,count,CompleteTerminal,Accept)
                   # "frame normalization rejected"),SMT DEF completed
        <3>. QED BY ONLY <2>first,<3>frame,<3>accepted,IsaM("simp"),SMT DEF framed,definition
    <2>shape. /\ SourceFrameDefinitionPrefix(completed.right,column,count)
              /\ \A i \in 1..count :
                       column[i].name=source[i].name /\ column[i].value=source[i].value
        <3>head. /\ column[1]=completed.right /\ column[2]=childColumn[1]
                  /\ column[1].kind="define" /\ column[1].body=column[2]
                  /\ column[1].name=source[1].name /\ column[1].value=source[1].value
            BY ONLY <2>bounds,<2>restored,SMT DEF column
        <3>tail. \A i \in 2..count :
              /\ column[i].kind="define" /\ column[i].body=column[i+1]
              /\ column[i].name=source[i].name /\ column[i].value=source[i].value
            <4>. TAKE i \in 2..count
            <4>index. /\ i-1 \in 1..rest /\ i \in 1..count /\ i+1 \in 1..(count+1)
                       /\ i-1+1=i /\ i+1-1=i
                BY ONLY (i \in 2..count),<2>bounds,(count \in Nat),SMT DEF rest
            <4>restored. column[i]=[kind |-> "define", name |-> source[i].name,
                                     value |-> source[i].value, body |-> column[i+1]]
                BY ONLY <4>index,(i \in 2..count),<2>frames,SMT DEF column,tail
            <4>. QED BY ONLY <4>restored,SMT
        <3>. QED BY ONLY <3>head,<3>tail,<2>bounds,SMT DEF SourceFrameDefinitionPrefix,column
    <2>. WITNESS column,2
    <2>. QED BY ONLY <1>nonempty,<2>bounds,<2>restored,<2>shape,SMT DEF completed
<1>. QED BY ONLY <1>empty,<1>nonempty,SMT

LOCAL FrameSingletonVisit(node) == [kind |-> "visit", pending |-> <<node>>, defined |-> {}]
LOCAL FrameSavedDefinition(node) == [kind |-> "definition", name |-> node.name, value |-> node.value]

\* Within these singleton visits, the candidate binder cannot occur in a
\* pending sibling. The unavailable-name set is therefore irrelevant to these
\* transitions. Earlier tasks on the stack remain in their original slots.
LOCAL ActualSingletonDefineVisit(before) ==
    LET h == before.height
        top == before.tasks[h]
        node == top.pending[1]
    IN IF GuardedFrameSource /\ top=FrameSingletonVisit(node) /\ node.kind="define"
       THEN [height |-> h+1,
             tasks |-> [i \in 1..(h+1) |->
                        CASE i=h+1 -> FrameSingletonVisit(node.body)
                          [] i=h -> FrameSavedDefinition(node)
                          [] OTHER -> before.tasks[i]],
             results |-> before.results]
       ELSE "outside singleton definition visit"

LOCAL ActualScalarFrameTerminal(before,CompleteTerminal(_)) ==
    LET h == before.height
        top == before.tasks[h]
        node == top.pending[1]
    IN IF GuardedFrameSource /\ top=FrameSingletonVisit(node)
       THEN [height |-> h-1, tasks |-> [i \in 1..(h-1) |-> before.tasks[i]],
             results |-> <<CompleteTerminal(node)>>]
       ELSE "outside singleton terminal frame"

LOCAL ActualSingletonDefinitionReturn(before) ==
    LET h == before.height
        top == before.tasks[h]
    IN IF GuardedFrameSource /\ top.kind="definition" /\ before.results # <<>>
       THEN [height |-> h-1, tasks |-> [i \in 1..(h-1) |-> before.tasks[i]],
             results |-> <<RestoredFrameDefinition(top,before.results[1])>>]
       ELSE "outside definition return"

\* The earlier tasks can include the guarded parent's .prepend and first
\* .definition. They are observers of the continuation's result only.
ScalarFrameTaskRun(root,count,CompleteTerminal(_),base,offset,descents,returns) ==
    /\ descents[0]=[height |-> offset+1,
                    tasks |-> [i \in 1..(offset+1) |->
                                     IF i=offset+1 THEN FrameSingletonVisit(root) ELSE base[i]],
                    results |-> <<>>]
    /\ \A d \in 0..(count-1) : descents[d+1]=ActualSingletonDefineVisit(descents[d])
    /\ returns[0]=ActualScalarFrameTerminal(descents[count],CompleteTerminal)
    /\ \A d \in 0..(count-1) : returns[d+1]=ActualSingletonDefinitionReturn(returns[d])

THEOREM TheScalarFrameColumnIsRealizedByTheActualCompletionTaskStack ==
    ASSUME NEW root, NEW source, NEW count \in Nat, NEW CompleteTerminal(_),
           SourceFrameDefinitionPrefix(root,source,count),
           NEW offset \in Nat, NEW base, DOMAIN base=1..offset
    PROVE \E descents,returns :
             /\ ScalarFrameTaskRun(root,count,CompleteTerminal,base,offset,descents,returns)
             /\ returns[count]=[height |-> offset, tasks |-> [i \in 1..offset |-> base[i]],
                                results |-> <<ActualScalarFrameCompletion(root,count,CompleteTerminal)>>]
PROOF
<1>. DEFINE terminal == CompleteTerminal(source[count+1])
            column == ScalarFrameDefinitionColumn(root,count,terminal)
            H(d) == offset+d+1
            K(d) == offset+count-d
            saved(i) == FrameSavedDefinition(source[i-offset])
            D(d) == [height |-> H(d),
                     tasks |-> [i \in 1..H(d) |->
                                  CASE i=H(d) -> FrameSingletonVisit(source[d+1])
                                    [] i<=offset -> base[i]
                                    [] OTHER -> saved(i)],
                     results |-> <<>>]
            U(d) == [height |-> K(d),
                     tasks |-> [i \in 1..K(d) |-> IF i<=offset THEN base[i] ELSE saved(i)],
                     results |-> <<column[count+1-d]>>]
            descents == [d \in 0..count |-> D(d)]
            returns == [d \in 0..count |-> U(d)]
<1>source. /\ source[1]=root /\ \A i \in 1..count :
                                  source[i].kind="define" /\ source[i].body=source[i+1]
    BY ONLY SourceFrameDefinitionPrefix(root,source,count) DEF SourceFrameDefinitionPrefix
<1>column. /\ ScalarFrameTerminalInput(root,count)=source[count+1]
           /\ DOMAIN column=1..(count+1)
           /\ column[count+1]=terminal
           /\ \A i \in 1..count :
                 column[i]=[kind |-> "define", name |-> source[i].name, value |-> source[i].value,
                             body |-> column[i+1]]
    BY ONLY SourceFrameDefinitionPrefix(root,source,count),(count \in Nat),
        TheSingletonFrameCompletionRetainsEveryDefinitionAndItsOrder,IsaM("blast"),SMT DEF column
<1>head. column[1]=ActualScalarFrameCompletion(root,count,CompleteTerminal)
    BY ONLY <1>column,RecognizedGuardedFrameOperations,SMT DEF column,terminal,ActualScalarFrameCompletion
<1>init. descents[0]=[height |-> offset+1,
                     tasks |-> [i \in 1..(offset+1) |->
                                  IF i=offset+1 THEN FrameSingletonVisit(root) ELSE base[i]],
                     results |-> <<>>]
    BY ONLY <1>source,(count \in Nat),(offset \in Nat),SMT DEF descents,D,H
<1>descending. \A d \in 0..(count-1) : descents[d+1]=ActualSingletonDefineVisit(descents[d])
    <2>. TAKE d \in 0..(count-1)
    <2>indices. /\ d \in 0..count /\ d+1 \in 1..count
                /\ H(d) \in 1..H(d) /\ offset<H(d) /\ H(d+1)=H(d)+1
        BY ONLY (d \in 0..(count-1)),(count \in Nat),(offset \in Nat),SMT DEF H
    <2>called. /\ descents[d]=D(d) /\ descents[d+1]=D(d+1)
               /\ D(d).height=H(d) /\ D(d).tasks[H(d)]=FrameSingletonVisit(source[d+1])
        BY ONLY <2>indices,SMT DEF descents,D,H
    <2>project. ActualSingletonDefineVisit(D(d)) =
                   [height |-> H(d)+1,
                    tasks |-> [i \in 1..(H(d)+1) |->
                                  CASE i=H(d)+1 -> FrameSingletonVisit(source[d+2])
                                    [] i=H(d) -> FrameSavedDefinition(source[d+1])
                                    [] OTHER -> D(d).tasks[i]],
                    results |-> D(d).results]
        BY ONLY <2>called,<2>indices,<1>source,RecognizedGuardedFrameOperations,IsaM("simp"),SMT
            DEF ActualSingletonDefineVisit,FrameSingletonVisit
    <2>states. ActualSingletonDefineVisit(D(d))=D(d+1)
        BY ONLY <2>project,<2>indices,(d \in 0..(count-1)),(offset \in Nat),SMT DEF D,H,saved
    <2>. QED BY ONLY <2>called,<2>states,SMT
<1>terminal. returns[0]=ActualScalarFrameTerminal(descents[count],CompleteTerminal)
    <2>indices. /\ H(count) \in 1..H(count) /\ H(count)-1=K(0)
        BY ONLY (count \in Nat),(offset \in Nat),SMT DEF H,K
    <2>called. /\ descents[count]=D(count) /\ returns[0]=U(0)
               /\ D(count).height=H(count) /\ D(count).tasks[H(count)]=FrameSingletonVisit(source[count+1])
        BY ONLY (count \in Nat),<2>indices,SMT DEF descents,returns,D,H
    <2>project. ActualScalarFrameTerminal(D(count),CompleteTerminal) =
                   [height |-> K(0), tasks |-> [i \in 1..K(0) |-> D(count).tasks[i]],
                    results |-> <<CompleteTerminal(source[count+1])>>]
        BY ONLY <2>called,<2>indices,RecognizedGuardedFrameOperations,IsaM("simp"),SMT
            DEF ActualScalarFrameTerminal,FrameSingletonVisit
    <2>. QED BY ONLY <2>called,<2>project,<2>indices,<1>column,SMT DEF D,U,H,K,terminal
<1>unwind. \A d \in 0..(count-1) : returns[d+1]=ActualSingletonDefinitionReturn(returns[d])
    <2>. TAKE d \in 0..(count-1)
    <2>indices. /\ d \in 0..count /\ d+1 \in 0..count
                /\ K(d) \in 1..K(d) /\ offset<K(d) /\ K(d+1)=K(d)-1
                /\ K(d)-offset=count-d /\ count-d \in 1..count /\ count+1-(d+1)=count-d
        BY ONLY (d \in 0..(count-1)),(count \in Nat),(offset \in Nat),SMT DEF K
    <2>called. /\ returns[d]=U(d) /\ returns[d+1]=U(d+1)
               /\ U(d).height=K(d) /\ U(d).tasks[K(d)]=FrameSavedDefinition(source[count-d])
               /\ U(d).results = <<column[count+1-d]>>
        BY ONLY <2>indices,SMT DEF returns,U,K,saved
    <2>value. RestoredFrameDefinition(FrameSavedDefinition(source[count-d]),column[count+1-d])=column[count-d]
        BY ONLY <2>indices,<1>column,SMT DEF FrameSavedDefinition,RestoredFrameDefinition
    <2>project. ActualSingletonDefinitionReturn(U(d)) =
                   [height |-> K(d)-1, tasks |-> [i \in 1..(K(d)-1) |-> U(d).tasks[i]],
                    results |-> <<column[count-d]>>]
        BY ONLY <2>called,<2>value,RecognizedGuardedFrameOperations,IsaM("simp"),SMT
            DEF FrameSavedDefinition,ActualSingletonDefinitionReturn
    <2>restored. ActualSingletonDefinitionReturn(U(d))=U(d+1)
        BY ONLY <2>indices,<2>project,SMT DEF U,K
    <2>. QED BY ONLY <2>called,<2>restored,SMT
<1>returnSlot. /\ count \in 0..count /\ K(count)=offset /\ count+1-count=1
    BY ONLY (count \in Nat),(offset \in Nat),SMT DEF K
<1>returned. returns[count]=[height |-> offset, tasks |-> [i \in 1..offset |-> base[i]],
                             results |-> <<ActualScalarFrameCompletion(root,count,CompleteTerminal)>>]
    BY ONLY <1>returnSlot,<1>head,(offset \in Nat),SMT DEF returns,U
<1>. WITNESS descents,returns
<1>. QED BY ONLY <1>init,<1>descending,<1>terminal,<1>unwind,<1>returned,PTL DEF ScalarFrameTaskRun
====
