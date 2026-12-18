### Apple on-device model, prompt v2 (with examples), prewarmed

| Group | Correct | Cut the person off (WAIT→SEND) | Made them wait (SEND→WAIT) | Median latency | p90 latency |
|---|---:|---:|---:|---:|---:|
| All | 173/182 (95%) | 4 | 5 | 335 ms | 376 ms |
| size: small | 82/84 (98%) | 0 | 2 | 301 ms | 335 ms |
| size: medium | 65/70 (93%) | 4 | 1 | 341 ms | 373 ms |
| size: long | 26/28 (93%) | 0 | 2 | 363 ms | 400 ms |
| kind: obvious | 95/96 (99%) | 1 | 0 | 338 ms | 382 ms |
| kind: tough | 78/86 (91%) | 3 | 5 | 331 ms | 364 ms |
| style: punctuated | 88/91 (97%) | 1 | 2 | 335 ms | 376 ms |
| style: bare | 85/91 (93%) | 3 | 3 | 333 ms | 366 ms |

Misses:

- want SEND, got WAIT (tough, bare): "send it to rahul no wait send it to priya"
- want SEND, got WAIT (tough, punctuated): "Set a timer for ten minutes"
- want SEND, got WAIT (tough, bare): "set a timer for ten minutes"
- want WAIT, got SEND (obvious, bare): "write a short birthday message for my sister she just moved to berlin for her master's she loves cats and terrible puns and i want it to be"
- want SEND, got WAIT (tough, punctuated): "So I've been thinking about whether to move our app from React Native to Swift. The team knows JavaScript well, but performance on older phones has been bad, and the client keeps complaining about the scroll. I'm not sure."
- want SEND, got WAIT (tough, bare): "so i've been thinking about whether to move our app from react native to swift the team knows javascript well but performance on older phones has been bad and the client keeps complaining about the scroll i'm not sure"
- want WAIT, got SEND (tough, punctuated): "can you look at this document and tell me if the tone is too formal for a startup audience and if it is rewrite the first paragraph to sound more"
- want WAIT, got SEND (tough, bare): "can you look at this document and tell me if the tone is too formal for a startup audience and if it is rewrite the first paragraph to sound more"
- want WAIT, got SEND (tough, bare): "book me a cab to the airport for tomorrow at six in the morning actually make it"
