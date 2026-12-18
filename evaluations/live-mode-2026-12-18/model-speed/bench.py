"""Time-to-first-word and cost: GPT-6.2 Sol (low) vs Claude Sonnet 5.5 (low).

Each of 10 short voice-style questions is sent once to each model, alternating
models so both see the same network conditions. One unrecorded warm-up per
model opens the connection first, as Oko keeps a warm connection.

  send ──▶ first event from server ──▶ first visible text ──▶ last text
           (ttfb)                      (ttft: what a voice   (total)
                                        reply waits on)

Keys are read from ~/.config/projects/.env (OPENAI_API_KEY, CLAUDE_API_KEY)
and never printed. Results go to results.json and results.md here.
"""

import json
import pathlib
import statistics
import time

import anthropic
import openai

HERE = pathlib.Path(__file__).parent
SYSTEM = (
    "You are Oko, a voice assistant on the user's Mac. Your reply is spoken aloud. "
    "Answer in one or two short sentences, no lists or markdown."
)
QUESTIONS = [
    "What's the capital of Japan?",
    "How do I take a screenshot on a Mac?",
    "What's fifteen percent of eighty?",
    "Translate good morning into Spanish.",
    "What does RAM stand for?",
    "How many minutes are there in a day?",
    "Suggest a name for a black cat.",
    "What's a quick breakfast I can make in five minutes?",
    "Is a tomato a fruit or a vegetable?",
    "Give me one tip to fall asleep faster.",
]
# USD per 1M tokens. Sonnet 5.5: Anthropic list price. GPT-6.2 Sol: third-party
# aggregators (OpenAI's own page not confirmed). Reasoning/thinking tokens bill as output.
PRICES = {
    "gpt-6.2-sol": {"in": 2.00, "out": 10.00},
    "claude-sonnet-5-5": {"in": 2.00, "out": 10.00},
}


def load_env():
    env = {}
    for line in (pathlib.Path.home() / ".config/projects/.env").read_text().splitlines():
        if "=" in line and not line.lstrip().startswith("#"):
            k, v = line.split("=", 1)
            env[k.strip().removeprefix("export ").strip()] = v.strip().strip('"').strip("'")
    return env


ENV = load_env()
oa = openai.OpenAI(api_key=ENV["OPENAI_API_KEY"])
an = anthropic.Anthropic(api_key=ENV["CLAUDE_API_KEY"])


def run_openai(question):
    t0 = time.perf_counter()
    ttfb = ttft = None
    text, usage = "", None
    stream = oa.responses.create(
        model="gpt-6.2-sol",
        instructions=SYSTEM,
        input=question,
        reasoning={"effort": "low"},
        stream=True,
    )
    for ev in stream:
        now = time.perf_counter()
        if ttfb is None:
            ttfb = now - t0
        if ev.type == "response.output_text.delta":
            if ttft is None:
                ttft = now - t0
            text += ev.delta
        elif ev.type == "response.completed":
            u = ev.response.usage
            usage = {
                "input": u.input_tokens,
                "output": u.output_tokens,
                "reasoning": getattr(u.output_tokens_details, "reasoning_tokens", 0) or 0,
            }
    total = time.perf_counter() - t0
    return {"ttfb": ttfb, "ttft": ttft, "total": total, "text": text, "usage": usage}


def run_claude(question):
    t0 = time.perf_counter()
    ttfb = ttft = None
    text = ""
    with an.messages.stream(
        model="claude-sonnet-5-5",
        max_tokens=2000,
        system=SYSTEM,
        output_config={"effort": "low"},
        messages=[{"role": "user", "content": question}],
    ) as stream:
        for ev in stream:
            now = time.perf_counter()
            if ttfb is None:
                ttfb = now - t0
            if ev.type == "content_block_delta" and ev.delta.type == "text_delta":
                if ttft is None:
                    ttft = now - t0
                text += ev.delta.text
        msg = stream.get_final_message()
    total = time.perf_counter() - t0
    usage = {"input": msg.usage.input_tokens, "output": msg.usage.output_tokens, "reasoning": None}
    return {"ttfb": ttfb, "ttft": ttft, "total": total, "text": text, "usage": usage,
            "stop": msg.stop_reason}


RUNNERS = {"gpt-6.2-sol": run_openai, "claude-sonnet-5-5": run_claude}


def cost(model, usage):
    p = PRICES[model]
    return (usage["input"] * p["in"] + usage["output"] * p["out"]) / 1e6


def main():
    for model, fn in RUNNERS.items():  # warm-up, not recorded
        fn("Say hi.")
    rows = []
    for i, q in enumerate(QUESTIONS):
        order = list(RUNNERS) if i % 2 == 0 else list(reversed(RUNNERS))
        for model in order:
            r = RUNNERS[model](q)
            r.update(model=model, question=q, cost_usd=cost(model, r["usage"]))
            rows.append(r)
            print(f"{model:18} ttft {r['ttft']:.2f}s total {r['total']:.2f}s "
                  f"tok {r['usage']['input']}/{r['usage']['output']}  {q}")
    (HERE / "results.json").write_text(json.dumps(rows, indent=2))

    lines = ["| Model | TTFT median | TTFT min | TTFT max | Total median | Avg in/out tokens | Cost per reply | Cost per 1,000 replies |",
             "|---|---:|---:|---:|---:|---:|---:|---:|"]
    for model in RUNNERS:
        rs = [r for r in rows if r["model"] == model]
        tt = [r["ttft"] for r in rs]
        c = statistics.mean(r["cost_usd"] for r in rs)
        lines.append(
            f"| {model} | {statistics.median(tt):.2f} s | {min(tt):.2f} s | {max(tt):.2f} s | "
            f"{statistics.median(r['total'] for r in rs):.2f} s | "
            f"{statistics.mean(r['usage']['input'] for r in rs):.0f} / "
            f"{statistics.mean(r['usage']['output'] for r in rs):.0f} | "
            f"${c:.5f} | ${c*1000:.2f} |")
    (HERE / "results.md").write_text("\n".join(lines) + "\n")
    print("\n".join(lines))


if __name__ == "__main__":
    main()
