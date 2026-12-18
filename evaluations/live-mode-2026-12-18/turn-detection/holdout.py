"""Held-out transcripts for the end-of-turn test: none of them appear in the
prompt's examples or in cases.py. Same format as cases.json."""

import json
import pathlib

from cases import bare, size

S, W = "SEND", "WAIT"
CASES = [
    ("Play some music.", S), ("Play some music by", W),
    ("I've got a couple of things to ask you.", W), ("Okay, three things.", W),
    ("First, open my mail.", W), ("Forget it.", S), ("That's it.", S),
    ("Delete the", W), ("Move this file to the", W), ("Move this file to the desktop", S),
    ("Schedule a call with Ankit on", W), ("Schedule a call with Ankit on Thursday", S),
    ("The code is four seven two", W), ("Wake me up at seven", S), ("Wake me up at", W),
    ("Is this good enough or should I", W), ("Is this good enough or should I redo it", S),
    ("Hmm, let me see.", W), ("So here's my question.", W), ("What's this", S), ("Help", S),
    ("I was wondering if you could", W), ("Can you make this shorter and", W),
    ("Can you make this shorter and more formal", S),
    ("Okay I just pasted the error, it says module not found, what do I do", S),
    ("Okay I just pasted the error, it says module not found, and when I run it again it", W),
    ("Check my last email from", W), ("Check my last email from Sarah", S), ("Write it in Hindi", S),
    ("Wait, actually", W), ("Uh", W), ("Yeah, go ahead.", S),
    ("Reply to him saying I'll be there by eight but", W),
    ("Reply to him saying I'll be there by eight but might be a bit late", S),
    ("Tell me a joke", S), ("Before you do that", W), ("Add milk, eggs and bread to my list", S),
    ("Add milk, eggs and", W),
    ("I've been using this app for a week and the battery drains really fast whenever I have it open in the "
     "background, is that normal or is something wrong with my settings", S),
    ("I've been using this app for a week and the battery drains really fast whenever I have it open in the "
     "background, and the weird thing is that when I close it", W),
]
rows = []
for i, (text, label) in enumerate(CASES):
    for style, t in (("punctuated", text), ("bare", bare(text))):
        rows.append({"id": f"h{i:03d}-{style}", "text": t, "label": label, "kind": "tough",
                     "size": size(text), "style": style, "words": len(text.split())})
pathlib.Path(__file__).with_name("holdout.json").write_text(json.dumps(rows, indent=1))
print(len(CASES), "held-out cases,", len(rows), "runs")
