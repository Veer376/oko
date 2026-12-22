Picture tokens

| Size | OpenAI | Claude |
|---|---|---|
| 1280 | 1,248 | 1,380 |
| 1024 | 807 | 888 |
| 896 | 639 | 672 |
| 768 | 461 | 504 |
| 640 | 312 | 345 |

gpt-6.3-astra: keeping every picture is cheaper up to turn …

| Size | 50 tokens a turn | 200 | 2,200 in 3 calls | 200, 1 call in 6 cold | 2,200 in 3 calls, 1 in 6 cold |
|---|---|---|---|---|---|
| 1280 | 1 | 1 | 14 | 1 | 2 |
| 1024 | 2 | 2 | 22 | 1 | 3 |
| 896 | 3 | 3 | 28 | 1 | 4 |
| 768 | 5 | 5 | 41 | 1 | 6 |
| 640 | 8 | 8 | 64 | 1 | 10 |

gpt-6.3-astra, ChatGPT plan: keeping every picture is cheaper up to turn …

| Size | 50 tokens a turn | 200 | 2,200 in 3 calls | 200, 1 call in 6 cold | 2,200 in 3 calls, 1 in 6 cold |
|---|---|---|---|---|---|
| 1280 | 1 | 1 | 11 | 1 | 2 |
| 1024 | 2 | 2 | 17 | 1 | 3 |
| 896 | 2 | 2 | 22 | 1 | 4 |
| 768 | 4 | 4 | 32 | 1 | 6 |
| 640 | 6 | 6 | 50 | 1 | 10 |

Claude Sonnet 5.5: keeping every picture is cheaper up to turn …

| Size | 50 tokens a turn | 200 | 2,200 in 3 calls | 200, 1 call in 6 cold | 2,200 in 3 calls, 1 in 6 cold |
|---|---|---|---|---|---|
| 1280 | 1 | 1 | 12 | 1 | 2 |
| 1024 | 2 | 2 | 20 | 1 | 3 |
| 896 | 3 | 3 | 27 | 1 | 4 |
| 768 | 4 | 4 | 37 | 1 | 6 |
| 640 | 7 | 7 | 57 | 1 | 9 |

Claude Haiku 5.5: keeping every picture is cheaper up to turn …

| Size | 50 tokens a turn | 200 | 2,200 in 3 calls | 200, 1 call in 6 cold | 2,200 in 3 calls, 1 in 6 cold |
|---|---|---|---|---|---|
| 1280 | 1 | 1 | 6 | 1 | 1 |
| 1024 | 1 | 1 | 9 | 1 | 2 |
| 896 | 1 | 1 | 13 | 1 | 3 |
| 768 | 2 | 2 | 17 | 1 | 5 |
| 640 | 3 | 3 | 27 | 1 | 7 |

gpt-6.3-astra, input for 100 turns in chats of 10, 200 tokens a turn, warm cache

| Size | keep all | note next turn (today) | keep the last 3 | clear every 5 | clear every 10 | no picture |
|---|---|---|---|---|---|---|
| 1280 | $2.322 | $2.144 | $4.163 | $2.300 | $2.322 | $0.849 |
| 1024 | $1.801 | $1.703 | $3.100 | $1.823 | $1.801 | $0.849 |
| 896 | $1.603 | $1.535 | $2.694 | $1.642 | $1.603 | $0.849 |
| 768 | $1.393 | $1.357 | $2.265 | $1.450 | $1.393 | $0.849 |
| 640 | $1.217 | $1.208 | $1.906 | $1.289 | $1.217 | $0.849 |

gpt-6.3-astra, input for 100 turns in chats of 10, 200 tokens a turn, 1 call in 6 cold

| Size | keep all | note next turn (today) | keep the last 3 | clear every 5 | clear every 10 | no picture |
|---|---|---|---|---|---|---|
| 1280 | $5.872 | $4.822 | $6.845 | $5.353 | $5.872 | $3.501 |
| 1024 | $5.034 | $4.381 | $5.760 | $4.735 | $5.034 | $3.501 |
| 896 | $4.715 | $4.213 | $5.347 | $4.500 | $4.715 | $3.501 |
| 768 | $4.377 | $4.035 | $4.909 | $4.251 | $4.377 | $3.501 |
| 640 | $4.094 | $3.886 | $4.543 | $4.042 | $4.094 | $3.501 |

gpt-6.3-astra, ChatGPT plan, input for 100 turns in chats of 10, 200 tokens a turn, warm cache

| Size | keep all | note next turn (today) | keep the last 3 | clear every 5 | clear every 10 | no picture |
|---|---|---|---|---|---|---|
| 1280 | 50.9 credits | 46.2 credits | 86.6 credits | 49.8 credits | 50.9 credits | 20.3 credits |
| 1024 | 40.1 credits | 37.4 credits | 65.3 credits | 40.1 credits | 40.1 credits | 20.3 credits |
| 896 | 35.9 credits | 34.0 credits | 57.2 credits | 36.4 credits | 35.9 credits | 20.3 credits |
| 768 | 31.6 credits | 30.5 credits | 48.6 credits | 32.5 credits | 31.6 credits | 20.3 credits |
| 640 | 27.9 credits | 27.5 credits | 41.4 credits | 29.2 credits | 27.9 credits | 20.3 credits |

gpt-6.3-astra, ChatGPT plan, input for 100 turns in chats of 10, 200 tokens a turn, 1 call in 6 cold

| Size | keep all | note next turn (today) | keep the last 3 | clear every 5 | clear every 10 | no picture |
|---|---|---|---|---|---|---|
| 1280 | 121.1 credits | 99.2 credits | 139.7 credits | 110.2 credits | 121.1 credits | 72.8 credits |
| 1024 | 104.0 credits | 90.4 credits | 118.0 credits | 97.7 credits | 104.0 credits | 72.8 credits |
| 896 | 97.5 credits | 87.0 credits | 109.7 credits | 93.0 credits | 97.5 credits | 72.8 credits |
| 768 | 90.6 credits | 83.5 credits | 100.9 credits | 87.9 credits | 90.6 credits | 72.8 credits |
| 640 | 84.9 credits | 80.5 credits | 93.6 credits | 83.7 credits | 84.9 credits | 72.8 credits |

Claude Sonnet 5.5, input for 100 turns in chats of 10, 200 tokens a turn, warm cache

| Size | keep all | note next turn (today) | keep the last 3 | clear every 5 | clear every 10 | no picture |
|---|---|---|---|---|---|---|
| 1280 | $0.619 | $0.569 | $1.120 | $0.611 | $0.619 | $0.212 |
| 1024 | $0.474 | $0.446 | $0.824 | $0.478 | $0.474 | $0.212 |
| 896 | $0.410 | $0.392 | $0.693 | $0.419 | $0.410 | $0.212 |
| 768 | $0.361 | $0.350 | $0.592 | $0.374 | $0.361 | $0.212 |
| 640 | $0.314 | $0.310 | $0.496 | $0.331 | $0.314 | $0.212 |

Claude Sonnet 5.5, input for 100 turns in chats of 10, 200 tokens a turn, 1 call in 6 cold

| Size | keep all | note next turn (today) | keep the last 3 | clear every 5 | clear every 10 | no picture |
|---|---|---|---|---|---|---|
| 1280 | $1.531 | $1.238 | $1.792 | $1.384 | $1.531 | $0.875 |
| 1024 | $1.297 | $1.115 | $1.490 | $1.212 | $1.297 | $0.875 |
| 896 | $1.194 | $1.061 | $1.357 | $1.137 | $1.194 | $0.875 |
| 768 | $1.115 | $1.019 | $1.254 | $1.078 | $1.115 | $0.875 |
| 640 | $1.039 | $0.980 | $1.156 | $1.022 | $1.039 | $0.875 |

Claude Haiku 5.5, input for 100 turns in chats of 10, 200 tokens a turn, warm cache

| Size | keep all | note next turn (today) | keep the last 3 | clear every 5 | clear every 10 | no picture |
|---|---|---|---|---|---|---|
| 1280 | $0.042 | $0.037 | $0.064 | $0.040 | $0.042 | $0.019 |
| 1024 | $0.034 | $0.031 | $0.050 | $0.033 | $0.034 | $0.019 |
| 896 | $0.030 | $0.028 | $0.043 | $0.030 | $0.030 | $0.019 |
| 768 | $0.027 | $0.026 | $0.038 | $0.027 | $0.027 | $0.019 |
| 640 | $0.025 | $0.024 | $0.033 | $0.025 | $0.025 | $0.019 |

Claude Haiku 5.5, input for 100 turns in chats of 10, 200 tokens a turn, 1 call in 6 cold

| Size | keep all | note next turn (today) | keep the last 3 | clear every 5 | clear every 10 | no picture |
|---|---|---|---|---|---|---|
| 1280 | $0.086 | $0.069 | $0.097 | $0.077 | $0.086 | $0.051 |
| 1024 | $0.073 | $0.063 | $0.081 | $0.068 | $0.073 | $0.051 |
| 896 | $0.068 | $0.060 | $0.075 | $0.064 | $0.068 | $0.051 |
| 768 | $0.064 | $0.058 | $0.070 | $0.061 | $0.064 | $0.051 |
| 640 | $0.060 | $0.056 | $0.065 | $0.058 | $0.060 | $0.051 |

One picture opened again with view_image at turn 10: 1280 px $0.022, 1024 px $0.018, 896 px $0.016, 768 px $0.014, 640 px $0.013
