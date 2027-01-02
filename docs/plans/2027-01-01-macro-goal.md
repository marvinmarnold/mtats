# Plan: one goal, and the threads under it

The person states one goal. Sessions are grouped by project into threads. The panel and the terminal say the goal, what to do next, and which threads drift from it. Local files only; no model call, no transcript, no new timer. One PR, on top of PR #151.

## Data
`goal.json` in the mtats agents folder, written by the mod only (atomic, mode 600), read by the mod and the app:

    {"goal": "Ship the beta", "projects": ["demo-app"], "lines": {"demo-app": "the sign-up flow"}}

- `goal`: cleaned, at most 120 characters. `projects`: folder names that serve the goal. Empty: all do. `lines`: per project, what that thread is toward.
- A new goal starts with `projects` = the folder it was set from, so drift shows at once. `lines` are kept.
- A missing or malformed file means no goal.

## Commands (mod)
- `/mtats goal <sentence>` set or change. `/mtats goal` shows goal and threads. `/mtats goal clear` removes the goal.
- `/mtats goal focus <project>…` replaces the projects (`focus all` empties the list).
- `/mtats goal here <sentence>` sets this folder's thread line.

## Rules (the same in Swift and TypeScript)
- Thread: the live sessions with one folder name. Its line: the person's, else the title of its most pressing session.
- Belongs: `projects` is empty or holds the folder.
- Next: the first session that needs you and belongs; else the first that needs you, marked "off goal"; else none.
- Order of threads: belonging first, then those with someone waiting, then by name. At most 6.

## What is seen
Panel (agents widget rows only, no host change), with made-up names:

    Goal        Ship the beta
    Next        checkout-fix in demo-app needs you
    demo-app    the sign-up flow · 1 waits · 2 working
    blog        off goal · New post draft · 1 idle
    3 agents · 1 needs you          (the rest as today)

No goal set: one row after the head, "Goal: none. In Claude Code: /mtats goal <sentence>". No thread or Next rows.

Terminal: the status line starts with the goal (clipped to 40 characters). The opened session list starts with the goal, the Next line and the thread lines. No goal: both unchanged.

"Keep open" reasons say what to do: "answer its question", "leave it: still working", "leave it: 2 helpers at work", "leave it: waiting on <command>".

## Out
- Click-to-edit in the panel: it needs app code, and `Sources` is at its stable rung (3,635 of 3,636 lines).
- "Finished today" per thread unless the day file gives it in a few lines.

## Files
`Sources/AgentsCore/Goal.swift` (new: read, belongs, next, threads), `Plugins/AgentsWidget/AgentsWidget.swift` (rows), `mods/mtats/hooks/goal.ts` (new, same rules), `hooks/band.tsx`, `types/index.d.ts`, mod version, `README` of the mod, `docs/DIRECTION.md`, `CONTEXT.md`, line ceilings for agents and mod.

## Tests (run on GitHub)
Swift: no goal; bad JSON; belongs with empty and set list; next prefers the goal; off-goal next; thread order and cap; rows with and without a goal; control characters removed. Mod: the same rule cases, command set, show, clear, focus, here; status line with and without a goal.
