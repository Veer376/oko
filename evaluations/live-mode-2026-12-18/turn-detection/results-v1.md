### Apple on-device model, prompt v1, prewarmed

| Group | Correct | Cut the person off (WAIT→SEND) | Made them wait (SEND→WAIT) | Median latency | p90 latency |
|---|---:|---:|---:|---:|---:|
| All | 162/182 (89%) | 15 | 5 | 309 ms | 350 ms |
| size: small | 74/84 (88%) | 8 | 2 | 303 ms | 324 ms |
| size: medium | 62/70 (89%) | 7 | 1 | 312 ms | 355 ms |
| size: long | 26/28 (93%) | 0 | 2 | 346 ms | 354 ms |
| kind: obvious | 93/96 (97%) | 3 | 0 | 312 ms | 355 ms |
| kind: tough | 69/86 (80%) | 12 | 5 | 307 ms | 346 ms |
| style: punctuated | 82/91 (90%) | 6 | 3 | 311 ms | 353 ms |
| style: bare | 80/91 (88%) | 9 | 2 | 308 ms | 346 ms |

Misses:

- want WAIT, got SEND (obvious, bare): "search for"
- want WAIT, got SEND (tough, punctuated): "I have two questions."
- want WAIT, got SEND (tough, punctuated): "Translate this to"
- want WAIT, got SEND (tough, bare): "translate this to"
- want SEND, got WAIT (tough, punctuated): "Never mind."
- want SEND, got WAIT (tough, bare): "never mind"
- want WAIT, got SEND (obvious, bare): "explain the difference between a process and a thread and also"
- want WAIT, got SEND (tough, punctuated): "There are three things I need. First, book the flight."
- want WAIT, got SEND (tough, bare): "there are three things i need first book the flight"
- want WAIT, got SEND (tough, punctuated): "My phone number is nine eight one one"
- want WAIT, got SEND (tough, bare): "my phone number is nine eight one one"
- want WAIT, got SEND (tough, punctuated): "Set a timer for ten"
- want WAIT, got SEND (tough, bare): "set a timer for ten"
- want SEND, got WAIT (tough, punctuated): "What do you think about this design, is it too busy"
- want WAIT, got SEND (obvious, bare): "write a short birthday message for my sister she just moved to berlin for her master's she loves cats and terrible puns and i want it to be"
- want SEND, got WAIT (tough, punctuated): "So I've been thinking about whether to move our app from React Native to Swift. The team knows JavaScript well, but performance on older phones has been bad, and the client keeps complaining about the scroll. I'm not sure."
- want SEND, got WAIT (tough, bare): "so i've been thinking about whether to move our app from react native to swift the team knows javascript well but performance on older phones has been bad and the client keeps complaining about the scroll i'm not sure"
- want WAIT, got SEND (tough, punctuated): "can you look at this document and tell me if the tone is too formal for a startup audience and if it is rewrite the first paragraph to sound more"
- want WAIT, got SEND (tough, bare): "can you look at this document and tell me if the tone is too formal for a startup audience and if it is rewrite the first paragraph to sound more"
- want WAIT, got SEND (tough, bare): "book me a cab to the airport for tomorrow at six in the morning actually make it"
