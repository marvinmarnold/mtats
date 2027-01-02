# Direction

Update this file in every change that alters it. It holds what mtats should be; a later decision replaces an earlier one. **(wanted)** = wanted, not built yet.

A small, plain system monitor for the Mac's menu bar that shows what every coding agent is doing, so the person only has to steer. Functional, polished, not flashy. Delight comes from live, true numbers, never decoration. Do housekeeping for the person; say each fact once; use generic words, not one person's setup. The terminal lines are a mod in `mods/`: **no release installs it (wanted)**. The status line helper that setup copied follows the app's updates by itself.

## The goal
- The person states one goal in one sentence (`/mtats goal`). It stands first in the agents panel and on the terminal's general line, with the next thing to do and one thread for each project; a project outside the goal is marked, so drift shows. No model guesses it. Setting it by a click in the panel is **(wanted)**.

## Menu bar
- The agents item is three numbers: agents, week's limit used, token score. The score should keep visibly climbing and reward using tokens well, not just a lot.
- One colour code with the terminal: red limit or danger, yellow waits for you, green at work, blue room to spare, gray normal **(wanted in the app)**.
- Colour the week's figure by pace, not a fixed percent: gray on pace, blue under, yellow over, glowing red far over. The panel's week bar has all four; the menu bar has the yellow, the rest there is **(wanted)**.
- Within one week the used percent never goes down: a resumed session repeats an old one. It goes down only when two sessions or more have said less for ten minutes (a correction), or the reset time has moved on.
- Little space inside and between items. Ours is only what keeps a number from moving its neighbours: a figure has the room of two digits ("100%" is set narrow), a dash only its own. macOS puts 8 pt on each side of every item, which no app can change.
- What iStat Menus has and what we take of it: `docs/ISTAT.md`.

## Panel
- Two looks (user, 2027-01-01). Scannable by default: agents under headings by state, the week coloured by pace and said in words, the token score rolling as it changes (not with Reduce Motion). "Hype mode" is a switch, off by default, that adds emojis, our own captions (no brands or known memes) and pulsing state marks.
- A click shows only what was clicked: agents do not bring CPU and the rest.
- A click on an agent opens its session. Same order and names as in the terminal **(wanted)**.
- Checkup: what people wonder about and common monitors do not show together, such as why a Mac is awake. It has no item and stands below CPU.
- Why the token score moves, and boards of your own sessions, projects and days, which can be copied to share (from the terminal so far), no server.
- The limits of other coding tools too, here rather than the terminal; their token use **(wanted)**.

## Settings
- Setting up should be enjoyable, not flat rows with helper text: minimal, well sized, no loud colours. A live preview shows the person's own bar.
- General ends in a plain row, the version and Quit, not a box of its own.

## Agents and names
- Agents other people use show too, as running: aider, amp, Copilot, Crush, Cursor's agent, Gemini, goose, opencode, Qwen, and any name the person writes in `~/.config/mtats/agents`, one a line. Only listed names, never a guess from what a process looks like (an editor or a pager must not show). No reporting and no fetched list.
- A stopped Codex session is not kept: Codex documents no file that says it waits.
- mAgents is installed by default, with its own Settings page.
- The extras of mAgents are free for the first month, then paid; when the month ends unpaid, only the extras stop. A developer option ends the trial after one minute. **(wanted, not released)**
- Better agent names are one of the paid extras. **(wanted, not released)**
- Its menu bar item keeps its three numbers (agents, share of the week's tokens, token score) and the coloured percent while a session waits: only a short yellow mark with the count, "● 1", goes in front. "1 needs you" is said in the panel, the tooltip and VoiceOver.
- One click goes to the most pressing agent, the first in the lists' own order: a press on that yellow mark in the menu bar (the rest of the item opens the panel), and a `● 2 need you` button in the terminal lines, not counting this session. Both show only while one needs you.
- The panel says what the last two weeks tell about cost by model, by helper role (worker, scout, etc.), and how many turns committing sessions took: each figure with how much it stands on and never a "you should". At list prices, from the mod's own day files, no network and no model call.
- When the week runs short at the current pace, the panel says when: "runs short Wed 3pm".
- The panel says "Safe to close" in place of "idle", with the terminal's verdict as the mod wrote it; the app works out none of its own, and a verdict older than 150 s is not shown.
- Names made from folder, project and task, in mtats only **(wanted)**. Choices at setup: on-device (Apple Intelligence; gets folder, session name, recent context) or your own key or model (gets only path and session name). A fallback where Apple's model is missing, as in a VM. Ask once, at setup, before spending someone's tokens.
- Never rename a terminal tab unasked. A discreet button renames it, in the common Mac terminals (few tried).

## Lines under the prompt
- Only mtats lines, without losing what the native rows showed. General first (model, effort, context, quota), then this session with folder and helpers, then other sessions, folded. Scrollable.
- Each session: model, kind, time, tokens. A click jumps to it. Quiet ones fold away; finished ones leave.
- Nothing that is over is in a list, in the app, the terminal or `top`: a finished session, or an idle one with no tab to go to (a background job, a detached tmux) and nothing running. A session that works stays without a tab. One that waits for you stays; without a process, until its question is three days untouched.
- The week reads "used / on track", no words; only the first is coloured.
- The dot before a session says by colour whether it can be closed; a new one can. Doubt is never green. A green verdict without extra tooling **(wanted)**.
- A phone over SSH is a use: narrow screens work; a `top`-like view **(wanted)**.

## Daily summary
- One notification each morning: which projects used the most tokens the day before. A switch turns it off. A day counts as sent only once macOS accepted it; where notifications are denied, Settings says what to do.

## Releases and testing
- Run on as many Macs as an 80/20 effort allows: Intel **(wanted)**; older than macOS 15, no.
- Spend download size freely, never CPU or memory.
- Release notes and site claim only what the stable download does.
- Before big changes, a test that clicks through like a person **(wanted)**. At most one test copy at a time, briefly, always quit.
- Keep the code small: the goal is half of the 17,800 lines of 2026-12-31, tests included, without losing a feature people use **(wanted)**.

## Site
- Show the real app live and moving, good for short demo clips. Present mtats and mAgents as one thing.

## Where wishes met
- Fun Settings and rising numbers vs a utilitarian look: both, through live data and polish.
- Hype vs utilitarian: plain unless the person turns Hype mode on.
- Colour above a fixed percent vs by pace: pace.
- Plugin added from a library vs installed by default: default.
- Remove idle sessions vs lose no information: fold those with a tab; drop finished ones and idle ones without a tab.
