# One notification a day, about tokens by project

mtats does not send alerts and reads no tokens (`CLAUDE.md`, Not building; "Reading tokens" there means sign-in tokens). The owner asked for one exception: once a day, a summary of which projects used the most Claude Code tokens the day before. This record allows that and nothing more.

- One notification a day at most, at 9:00 local time or when the Mac is next awake that day, none for a day with no use. A switch in Settings turns it off; the panel keeps the list either way. macOS asks for the permission when the first one is due, never at launch.
- The counts come from the Claude Code mod (`mods/mtats`), which gets them from Claude Code. It appends one line for each turn of a Claude model to a file of the day in the agents folder: time, session id, project folder name, model and four counts. The app reads no transcript and nothing leaves the Mac. Files older than 31 days (the token score's boards read 30) are deleted.
- A project's share goes by weight, not by raw tokens: input 1, output 5, cache write 1.25 (2 for one hour), cache read 0.1 or less by model family, times a factor for the family (`DailySummary.models`).
- No timer of its own: the check rides on the sampling tick of the agents widget, so it runs only while the widget is on (`docs/budgets.md`).
- Sessions without the mod, and other tools, are not counted.
