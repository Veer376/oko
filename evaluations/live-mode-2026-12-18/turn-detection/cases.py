"""Labelled transcripts for the end-of-turn test.

SEND = the person has finished; the assistant should answer now.
WAIT = the person paused mid-thought and is about to go on.
kind: "obvious" or "tough". Size comes from the word count:
small <= 8 words, medium 9-30, long > 30.

Every case runs twice: as written, and lowercased with punctuation removed,
which is closer to what a live transcriber gives mid-sentence.
"""

import json
import pathlib
import re

S, W = "SEND", "WAIT"

CASES = [
    # --- short, obvious ---
    ("What time is it?", S, "obvious"),
    ("Open Safari.", S, "obvious"),
    ("Thanks, that's all.", S, "obvious"),
    ("Yes.", S, "obvious"),
    ("No, cancel that.", S, "obvious"),
    ("Stop.", S, "obvious"),
    ("What's the weather today?", S, "obvious"),
    ("Turn up the volume.", S, "obvious"),
    ("Read this page to me.", S, "obvious"),
    ("How do I undo this?", S, "obvious"),
    ("Can you", W, "obvious"),
    ("What is the", W, "obvious"),
    ("Open the", W, "obvious"),
    ("I want to", W, "obvious"),
    ("Send an email to", W, "obvious"),
    ("So basically", W, "obvious"),
    ("Remind me to", W, "obvious"),
    ("Search for", W, "obvious"),
    ("What's the difference between", W, "obvious"),
    ("Um, can you help me with", W, "obvious"),
    # --- short, tough ---
    ("I have two questions.", W, "tough"),
    ("Hmm.", W, "tough"),
    ("Remind me tomorrow.", S, "tough"),
    ("Remind me tomorrow at", W, "tough"),
    ("Okay so", W, "tough"),
    ("Let me think.", W, "tough"),
    ("Call mom.", S, "tough"),
    ("Summarize this.", S, "tough"),
    ("Is it this one or", W, "tough"),
    ("Explain this error", S, "tough"),
    ("What does this mean", S, "tough"),
    ("and then", W, "tough"),
    ("Translate this to", W, "tough"),
    ("One more thing.", W, "tough"),
    ("Never mind.", S, "tough"),
    ("Actually", W, "tough"),
    # --- medium, obvious ---
    ("Can you summarize this article in three bullet points for me?", S, "obvious"),
    ("Write a short reply to this email saying I'll join the meeting at five.", S, "obvious"),
    ("What's the keyboard shortcut to split the screen on a Mac?", S, "obvious"),
    ("Find the cheapest flight from Delhi to Bangalore next Friday morning.", S, "obvious"),
    ("Explain what this function does and whether there is a bug in it.", S, "obvious"),
    ("Make the text on this slide bigger and change the title to Quarterly Review.", S, "obvious"),
    ("How long would it take to drive from Mumbai to Pune right now?", S, "obvious"),
    ("Open my calendar and tell me what I have tomorrow afternoon.", S, "obvious"),
    ("Can you write an email to my manager saying that I will be", W, "obvious"),
    ("I need you to look at this spreadsheet and find all the rows where the", W, "obvious"),
    ("Open the folder called projects and then", W, "obvious"),
    ("Explain the difference between a process and a thread and also", W, "obvious"),
    ("What I'm trying to do is take this list of names and", W, "obvious"),
    ("So the problem is that every time I click this button the", W, "obvious"),
    ("Book a table for two at the Italian place near my office for", W, "obvious"),
    ("Tell me how to fix this error because", W, "obvious"),
    # --- medium, tough ---
    ("Write a tweet about our launch. Make it funny. And", W, "tough"),
    ("Write a tweet about our launch, make it funny and short", S, "tough"),
    ("There are three things I need. First, book the flight.", W, "tough"),
    ("There are three things I need. First, book the flight. Second, the hotel. Third, a cab to the airport.", S, "tough"),
    ("Can you check if the meeting is at four or", W, "tough"),
    ("Can you check if the meeting is at four or five?", S, "tough"),
    ("Send it to Rahul, no wait, send it to Priya.", S, "tough"),
    ("Send it to Rahul, no wait, send it to", W, "tough"),
    ("My phone number is nine eight one one", W, "tough"),
    ("Set a timer for ten minutes", S, "tough"),
    ("Set a timer for ten", W, "tough"),
    ("What do you think about this design, is it too busy", S, "tough"),
    ("I'm not sure how to say this but um", W, "tough"),
    ("Look at this code and tell me why it crashes when I", W, "tough"),
    ("Look at this code and tell me why it crashes", S, "tough"),
    ("Compare these two laptops for me, the MacBook Air and the", W, "tough"),
    ("Compare these two laptops for me, the MacBook Air and the Dell XPS", S, "tough"),
    ("Yeah so basically what I want is", W, "tough"),
    # --- long, obvious ---
    ("Can you draft an email to the landlord telling him that the kitchen tap has been leaking for a week, "
     "that I already sent photos on Monday, and that I need someone to come and fix it before the weekend "
     "because my parents are visiting?", S, "obvious"),
    ("I'm preparing for an interview tomorrow for a mobile developer role at a fintech startup. Can you give me "
     "five questions they are likely to ask about React Native performance and how I should answer each one?", S, "obvious"),
    ("So I opened this spreadsheet my colleague sent, and the totals in column F don't match the sum of the "
     "individual rows. Some rows have text instead of numbers. Can you find which rows are wrong and fix them?", S, "obvious"),
    ("Here's what happened. I updated my Mac last night, and now my external monitor keeps flickering every few "
     "seconds, even after I changed the cable and restarted twice. What should I try next?", S, "obvious"),
    ("Write a short birthday message for my sister. She just moved to Berlin for her master's, she loves cats and "
     "terrible puns, and I want it to be warm but a little funny, around three sentences.", S, "obvious"),
    ("Look at this screen and walk me through how to set up two factor authentication for this account, step by "
     "step, because I keep getting lost on the part where it asks for a backup code.", S, "obvious"),
    ("Can you draft an email to the landlord telling him that the kitchen tap has been leaking for a week, that I "
     "already sent photos on Monday, and that", W, "obvious"),
    ("I'm preparing for an interview tomorrow for a mobile developer role at a fintech startup, and what I'd like "
     "you to do is go through the job description and", W, "obvious"),
    ("So I opened this spreadsheet my colleague sent, and the totals in column F don't match the sum of the "
     "individual rows. Some rows have text instead of numbers, and some of them", W, "obvious"),
    ("Here's what happened. I updated my Mac last night, and now my external monitor keeps flickering every few "
     "seconds, even after I changed the cable and", W, "obvious"),
    ("Write a short birthday message for my sister. She just moved to Berlin for her master's, she loves cats and "
     "terrible puns, and I want it to be", W, "obvious"),
    ("Okay so I have a bunch of things to go through today. The first one is the invoice for the client, which "
     "needs to go out by noon. The second one is", W, "obvious"),
    # --- long, tough ---
    ("So I've been thinking about whether to move our app from React Native to Swift. The team knows JavaScript "
     "well, but performance on older phones has been bad, and the client keeps complaining about the scroll. "
     "I'm not sure.", S, "tough"),
    ("can you look at this document and tell me if the tone is too formal for a startup audience and if it is "
     "rewrite the first paragraph to sound more friendly", S, "tough"),
    ("can you look at this document and tell me if the tone is too formal for a startup audience and if it is "
     "rewrite the first paragraph to sound more", W, "tough"),
    ("I need help planning a trip to Goa in January for four people with a budget of around fifty thousand rupees "
     "and we want a place near the beach that's quiet and um", W, "tough"),
    ("I need help planning a trip to Goa in January for four people with a budget of around fifty thousand "
     "rupees, and we want a place near the beach that's quiet.", S, "tough"),
    ("Let me explain the setup first. We have a Node server on Render, a Postgres database on Supabase, and the "
     "frontend on Vercel. Now here's the problem.", W, "tough"),
    ("We have a Node server on Render, a Postgres database on Supabase, and the frontend on Vercel. Since "
     "yesterday the login page times out after thirty seconds. Where should I start looking?", S, "tough"),
    ("Book me a cab to the airport for tomorrow at six in the morning, actually make it five thirty because the "
     "flight is at eight and I need time for security.", S, "tough"),
    ("Book me a cab to the airport for tomorrow at six in the morning, actually make it", W, "tough"),
]


def size(text):
    n = len(text.split())
    return "small" if n <= 8 else "medium" if n <= 30 else "long"


def bare(text):
    return re.sub(r"[^\w\s']", "", text).lower()


rows = []
for i, (text, label, kind) in enumerate(CASES):
    for style, t in (("punctuated", text), ("bare", bare(text))):
        rows.append({"id": f"{i:03d}-{style}", "text": t, "label": label, "kind": kind,
                     "size": size(text), "style": style, "words": len(text.split())})
pathlib.Path(__file__).with_name("cases.json").write_text(json.dumps(rows, indent=1))
print(len(CASES), "cases,", len(rows), "runs;",
      {s: sum(1 for c in CASES if size(c[0]) == s) for s in ("small", "medium", "long")},
      {l: sum(1 for c in CASES if c[1] == l) for l in (S, W)})
