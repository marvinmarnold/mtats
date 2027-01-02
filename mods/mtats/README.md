# mtats: your agents under the prompt

A small addition to your coding agent's terminal, for the Mac. It draws a few lines under the prompt:

- this session: what would stop if you closed the tab (a turn, a question, a helper, a background task). With nothing running it says `Look before closing`, or `Safe to close` where nothing was asked in the session yet, unless a note in `notes.json` says more;
- its helpers: each one's name, kind, model and whether tokens are moving;
- which session this is: the line starts with its name. From the second prompt the mod puts the project's name in front of the title Claude Code wrote (`mtats: tab names`), so the terminal tab and every list start with it. A title you chose yourself is left as it is. In Ghostty, a name you gave the tab shows instead;
- a token score for today. `/mtats score`, or `score?` beside this session's line, opens a pane that explains it: sessions today, projects of the last 7 days, days of the last 30, and what cost the most;
- your goal: `/mtats goal <sentence>`. It stands first on the general line; the opened list and the app's panel show what to do next and one thread for each project, marking those outside the goal. `/mtats goal focus <project>…` says which projects serve it (`all` for every one), `/mtats goal here <sentence>` what this project is toward, `/mtats goal clear` removes it. No model is asked;
- `Copy card` in that pane puts the day's numbers on the clipboard, without any name of a session, project or folder.

It runs in Claude Code, version 2.1.333 or later, in the terminal on a Mac.

## Install

In Claude Code:

```
/plugin install mtats --marketplace marvinmarnold/mtats
```

It starts with the next session. `/plugin uninstall mtats@mtats` removes it.

## With and without the mtats app

The lines above need nothing else. The list of your other sessions on this Mac (`Show`, or `/mtats`), and a click that brings a session's terminal tab to the front, come from the mtats menu bar app (https://mtats.app). While one of them needs you, a `● 1 needs you` button beside `Show` brings the first one's tab to the front. The mod reads the list the app writes; without the app those rows are not there.

## What it changes on screen

The lines stand in place of the hint line under the prompt and cover the mode label at its left; the general line names the mode. The general line stands where the status line is. A status line of your own stays, with ours under it; one made of parts such as `context 33%` or `5h 20%`, separated by `|`, is redrawn as part of the general line. In the terminal the built-in rows of helpers are hidden, because the list says the same.

## What it reads

Everything stays on your Mac. The mod makes no network request.

- From Claude Code: the session's id, working folder and repository folder, the list of its helpers and their types, whether a `git commit` in a shell command succeeded (the command and its output are looked at, not kept), the optional `MTATS_AGENT_TYPE` variable, the status line, the hint line, the permission mode, the session's title (which it changes as said above), the kind of each piece of a reply as it arrives (not kept) and token counts. When you click the session's name to rename it, the prompt box, to see that it is empty.
- From disk: Claude Code's files on each session in `~/.claude/sessions`, its list of installed plugins and the mod's own manifest (to say when a newer version of itself is on disk), the files in `~/Library/Application Support/mtats/agents`, and `~/.config/mtats/agent.json` if you made one. The `HOME` variable, to find these, and `TERM_PROGRAM`, to tell Ghostty; on Linux also `XDG_DATA_HOME`, and `/proc/sys/kernel/ostype` is read to tell the two apart.
- In Ghostty on a Mac, the names of the open tabs (AppleScript, read only; macOS may ask you to allow it), to find this one's.
- The running processes (`/bin/ps`). Of a command line it keeps the program's name and, for a few tools, the subcommand; never the rest, which can hold secrets.

It does not open the record of your conversations and saves no prompt or answer.

## What it writes and deletes

All in `~/Library/Application Support/mtats/agents`, in files readable by your account alone (on Linux in `$XDG_DATA_HOME/mtats/agents`, by default `~/.local/share/mtats/agents`):

- `goal.json`: your goal, the names of its projects and the sentence for each thread. Written when you change them.
- `usage-<date>.jsonl`: one line for each turn of a Claude model (time, session id, the project folder's name, the model's name, token counts, and where known the helper's type and that the turn made a commit). A file dated more than 31 days back is removed the next time the mod, or the app, runs.
- `live/<session id>`: the token count of the running turn, when tokens last moved, and whether the session can be closed (the words of its line, without the reason, and since when). It is written again once a minute while the session runs. A file more than a day old is removed when a session next starts.

To remove everything, delete that folder; the app keeps its own files there too.

## What it runs

`/bin/ps` to read the processes, `/usr/bin/osascript` to read Ghostty's tab names, `/bin/sh` to write the two files above and remove old `live/` files, `/bin/rm` to remove old day files, and `/usr/bin/open` (on Linux `xdg-open`) when you click another session. When you click this session's name it fills `/rename` into an empty prompt. It never sends a prompt for you and approves nothing.

## Try it

1. Start a session and ask for anything: the line under the prompt shows the session at work, and the score rises when the turn ends.
2. Ask for a task that starts two helpers: each gets a row of its own.
3. Type `/mtats score`: the score pane opens. Type it again to close it.

## Licence and contact

MIT. Problems: https://github.com/marvinmarnold/mtats/issues. Security: see [SECURITY.md](https://github.com/marvinmarnold/mtats/blob/main/SECURITY.md).

mtats is independently developed and is not affiliated with, endorsed by or sponsored by the companies whose tools are named on this page.
