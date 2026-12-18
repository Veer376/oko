### Held-out set, prompt v2 (with examples)

| Group | Correct | Cut the person off (WAIT→SEND) | Made them wait (SEND→WAIT) | Median latency | p90 latency |
|---|---:|---:|---:|---:|---:|
| All | 74/80 (92%) | 3 | 3 | 324 ms | 357 ms |
| size: small | 58/64 (91%) | 3 | 3 | 320 ms | 351 ms |
| size: medium | 12/12 (100%) | 0 | 0 | 355 ms | 373 ms |
| size: long | 4/4 (100%) | 0 | 0 | 346 ms | 357 ms |
| kind: tough | 74/80 (92%) | 3 | 3 | 324 ms | 357 ms |
| style: punctuated | 37/40 (92%) | 2 | 1 | 322 ms | 357 ms |
| style: bare | 37/40 (92%) | 1 | 2 | 328 ms | 355 ms |

Misses:

- want WAIT, got SEND (tough, punctuated): "First, open my mail."
- want WAIT, got SEND (tough, punctuated): "The code is four seven two"
- want WAIT, got SEND (tough, bare): "the code is four seven two"
- want SEND, got WAIT (tough, punctuated): "What's this"
- want SEND, got WAIT (tough, bare): "what's this"
- want SEND, got WAIT (tough, bare): "yeah go ahead"
