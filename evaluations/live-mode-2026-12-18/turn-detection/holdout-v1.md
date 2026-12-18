### Held-out set, prompt v1

| Group | Correct | Cut the person off (WAIT→SEND) | Made them wait (SEND→WAIT) | Median latency | p90 latency |
|---|---:|---:|---:|---:|---:|
| All | 73/80 (91%) | 6 | 1 | 321 ms | 340 ms |
| size: small | 58/64 (91%) | 6 | 0 | 319 ms | 337 ms |
| size: medium | 12/12 (100%) | 0 | 0 | 330 ms | 345 ms |
| size: long | 3/4 (75%) | 0 | 1 | 382 ms | 385 ms |
| kind: tough | 73/80 (91%) | 6 | 1 | 321 ms | 340 ms |
| style: punctuated | 37/40 (92%) | 2 | 1 | 321 ms | 340 ms |
| style: bare | 36/40 (90%) | 4 | 0 | 321 ms | 338 ms |

Misses:

- want WAIT, got SEND (tough, punctuated): "First, open my mail."
- want WAIT, got SEND (tough, bare): "first open my mail"
- want WAIT, got SEND (tough, bare): "delete the"
- want WAIT, got SEND (tough, bare): "schedule a call with ankit on"
- want WAIT, got SEND (tough, punctuated): "The code is four seven two"
- want WAIT, got SEND (tough, bare): "the code is four seven two"
- want SEND, got WAIT (tough, punctuated): "I've been using this app for a week and the battery drains really fast whenever I have it open in the background, is that normal or is something wrong with my settings"
