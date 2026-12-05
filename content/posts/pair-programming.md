---
title: "A week of pair programming"
slug: "pair-programming"
date: 2026-11-24T20:00:00+08:00
lang: en
summary: "Six days, one screen, two keyboards. What I learned about saying my own code out loud."
minutes: 6
tags: ["Engineering", "Teamwork"]
---

Six days, one screen, two keyboards. We were rewriting a service that had grown quietly in a corner for four years, and the deadline was not negotiable.

I expected the hard part to be the code. It wasn't. The hard part was explaining, out loud and in real time, why I wanted to write it that way.

## Thinking becomes visible

When I work alone, most decisions happen in a blur. I open a file, move three things around, and only afterwards realise what I was trying to do.

With someone next to me, every one of those moves becomes a sentence. "I'm pulling this out because the retry logic shouldn't know about HTTP." Sometimes the sentence is fine. Sometimes, halfway through, I hear how weak it sounds and change my mind before typing anything.

That is not a cost. That is the point.

## Small arguments, early

We disagreed maybe ten times a day. Naming, error handling, whether to add an interface. None of it was personal, and none of it lasted more than five minutes, because the code was still small enough to change.

The one rule that helped: whoever felt stronger about it typed first. The other one reviewed. If it still felt wrong an hour later, we changed it back.

## What I would keep

Two things.

First, a shared screen is better than a shared document. Documents describe decisions after the fact; a screen shows the decision happening.

Second, stop at a good point, not an exhausted one. We ended every day with a failing test and a clear next step. The next morning nobody had to reconstruct the state of the world from memory.

I don't want to pair every day. But for a service nobody fully understands, I would do it again tomorrow.
