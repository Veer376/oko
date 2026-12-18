### 'Hey Oko' with sherpa-onnx keyword spotting (3.3M model, int8, 1 CPU thread)

| Threshold | Boost | Caught (of 32) | False wakes on near-misses (of 64) | False wakes on requests (of 18) | CPU per audio second |
|---:|---:|---:|---:|---:|---:|
| 0.1 | 1.0 | 27/32 | 2/64 | 0/18 | 7.8 ms |
| 0.1 | 2.0 | 28/32 | 3/64 | 0/18 | 7.8 ms |
| 0.15 | 1.0 | 26/32 | 2/64 | 0/18 | 9.1 ms |
| 0.15 | 2.0 | 26/32 | 3/64 | 0/18 | 9.1 ms |
| 0.2 | 1.0 | 26/32 | 2/64 | 0/18 | 8.4 ms |
| 0.2 | 2.0 | 25/32 | 3/64 | 0/18 | 7.7 ms |
| 0.25 | 1.0 | 26/32 | 2/64 | 0/18 | 7.7 ms |
| 0.25 | 2.0 | 20/32 | 1/64 | 0/18 | 7.8 ms |
| 0.35 | 1.0 | 23/32 | 1/64 | 0/18 | 7.8 ms |
| 0.35 | 2.0 | 8/32 | 1/64 | 0/18 | 8.0 ms |

Best trade-off above (threshold 0.1, boost 1.0):
- missed: Aman: Hey Oko, what time is it?; Reed: Hey Oko, what time is it?; Aman: Hey Oko.; Tara: Hey Oko.; Aman: Hey Oko, open my calendar.
- false wakes: Daniel: Hey Otto, how are you?; Karen: Hey Otto, how are you?
