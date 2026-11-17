---
name: structure
description: Engineering principles for modular, loosely coupled, extensible code without premature abstraction. Use when designing or writing any change that adds, moves or generalizes code, such as a new type, file, feature, integration or refactor.
---

# Structure

Write code that stays easy to change: one owner per responsibility, dependencies pointing one way, and generality only where variation is real.

## Ownership

- Give each responsibility and each piece of state exactly one owner. If two places seem equally right, split the responsibility first.
- Extend an existing owner or seam before creating a second mechanism for the same job.
- One file, one job. Put a separate responsibility in a new file instead of growing a large one.
- Keep coordinating objects to wiring. New state gets its own narrow owner.
- UI renders state and sends intents. Decisions live where a test can reach them without the UI.

## Boundaries

- Core logic depends only on its own types. Code that talks to an external system depends on the core, never the reverse.
- Keep an external system's formats, names, configuration and errors in the one module that talks to it. Translate to your own types there.
- Name a thing for what it is in your domain, not for the tool that currently provides it. General utilities get neutral names.
- Pass typed values across a boundary, not raw payloads or dictionaries.
- Pass dependencies in. Do not reach for globals or a central object.

## Generality

- Build a seam where variation is real: an external system, something a test must fake, two variants that already exist, or a family that keeps gaining members.
- Give a growing family one registration point, so adding a member is one edit in one place.
- If you cannot name the second implementation, write the concrete thing.
- Extract duplication on the third occurrence, or when the copies must change together. Similarity alone is not a reason.
- Prefer flexibility that is nearly free: small types, typed values, data in tables, injected dependencies. Justify the expensive kinds: an interface with one implementation, generics, a new layer or module.
- Keep an interface as small as its caller needs. Grow it by adding a field, not another overload. Split it when implementers have to stub part of it.

## Scope

- Shape the change at hand. Do not restructure surrounding code in passing; recommend that separately, with its benefit.
- When the clean option costs more than the change justifies, say so and record the shortcut.
