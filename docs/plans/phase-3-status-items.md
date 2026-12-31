# Phase 3, item 3: the status items

Draft of 2026-12-26, amended after a first review, the experiments on the hosted Macs and a compiled sketch. It needs 1,604 lines, 4 over the first limit of 1,600, so the limit is raised to 1,604 ("Files and lines"). One experiment and four questions for session A are open.

Item 3 of `docs/archive/phase-3.md` rebuilds the status items. This page settles the design before anybody codes it: which items there are, the one panel and what closes it, the files and their lines, the tests, and what must be tried on a hosted Mac first. The phase page's decisions stand. The places where this page differs from it are listed under "Changes to the phase page".

## Terms
- As on the phase 3 page. A press: the mouse button going down on an item. The action: what macOS calls in the app for it. A saved place: the key `NSStatusItem Preferred Position <item name>` in the app's preferences, where macOS keeps where a person dragged an item.
- The sketch: the code of this page, written out, compiled and tested on a throwaway branch. The stand-in app: a small app with five items, built in the job of a hosted look.

## What we know, and how
- **When an item acts.** With `sendAction(on: .leftMouseDown)` the action comes at the press on both systems: at most 7 ms after it on macOS 26, 78 ms on macOS 27 ([run 1](https://github.com/marvinmarnold/mtats/actions/runs/52006690143)). A press through accessibility (`AXPress`) works with that mask.
- **What closes a panel.** A press on our own item closes the open panel before the action runs. On macOS 26 the popover's transient behaviour does it; no action follows, and our click-away monitor does not see that press. On macOS 27 the monitor does see it and closes the panel, and the action follows, at most 21 ms after the closing. `NSPopover.h` says that the exact interactions that close a transient popover "are not specified".
- **Why a second click opened the panel again.** `isShown` stays true until the closing animation ends: about 0.5 s, or under 2 ms with Reduce Motion on. Today's guard of 0.5 s covers short clicks. A press of 0.8 s still opens the panel again.
- **The quit on macOS 27.** An app that quits with items on the bar is often started again. The cure is an order: remove the items, wait 0.3 s, put the saved keys back, exit.
- **Saved places.** Removing an item or setting `isVisible = false` deletes its saved place. So compact layout, and switching a widget off, lose a person's order today. An item that nobody ever dragged has no saved place at all.
- **"Hidden" is saved too.** An item made under a name that macOS holds as hidden loses its saved place as it gets the name, and a place written once the item is in sight moves nothing until the next start.
- **How to change the layout.** The ways were tried on both images, within one process ([run 3](https://github.com/marvinmarnold/mtats/actions/runs/52007902404)) and over a start ([run 4](https://github.com/marvinmarnold/mtats/actions/runs/52012513469)). Hiding and showing in one turn gave a wrong order. Hiding, waiting and showing lost the places over a start. Removing every item, waiting 0.3 s, writing the places back and making the items again was right in every round, dragged or not. After 15 changes in one process every item was still drawn and answered a press, so the old comment that this leaves stale state in macOS is not borne out.
- **The notch.** `NSScreen.safeAreaInsets.top` is above 0 only on a display with a notch, and only built-in displays have one.

## The design

```swift
enum BarLayout { static func isCompact(asked: Bool?, notches: [Bool]) -> Bool
                 static func groups(_ ids: [String], compact: Bool) -> [(name: String, ids: [String])] }
final class BarItem: NSHostingView<AnyView> { let item: NSStatusItem
                 init(name: String, widgets: [WidgetState], panel: Panel) }
enum PanelPress { case open, close, nothing
                 static func answer(isOpen: Bool, closedAt: TimeInterval?, now: TimeInterval) -> PanelPress }
final class Panel: NSObject, NSPopoverDelegate { init(content: @escaping () -> AnyView, onChange: @escaping (Bool) -> Void)
                 @objc func press(_ button: NSStatusBarButton); func close() }
// StatusBarController: items: [String: BarItem], present, applyEnabledState, layOut, makeItems, takeDown, leaveMenuBar, openSettings
```

### One list
The store's widgets, in the order the loader found them, less those switched off. The items, the panel and Settings all read it. In 0.3.0 the one switch sets both "in the bar" and "in the panel"; phase 4 splits them where the list is filtered, in one place.
- In the one item for all, and in the panel, the order reads from the left and from the top.
- Separate items are made in the same order as today, so they read from the right, as today. Making them last first would read better, but it would turn the bar around for everybody who never dragged an item, because those have no saved place.

### Which items: `BarLayout`, pure
- `isCompact(asked: Bool?, notches: [Bool]) -> Bool` is `asked ?? (notches == [true])`. `notches` has one entry for each display. That is the whole of "Automatic": one item for all when the only display has a notch.
- `groups(_ ids:, compact:)` gives each item's name and the widgets it holds: `mtats.compact` with all of them, or `mtats.widget.<id>` with one each. The names do not change. With every widget off there is no group and no item; opening the app again shows Settings.
- **The setting** is a picker with three choices: "Automatic", "One item for each", "One item for all". It keeps the key `compactMenuBar`: no value, false, true. A stored true stays compact. A stored false can only come from a person who switched compact off again, so it stays separate. Without the second choice a person with a notch could never get separate items back. An install that ran a candidate of 0.1.1 may hold the old key `combineMenuBarItems`, which is read when the new one is absent. Any choice removes the old key; otherwise "Automatic", which is no value, would read the old true again.
- The rule is asked again when a setting changes and when macOS says that the displays changed. A change that names no display at all is ignored: it is a moment between two states. Nothing polls.

### An item: `BarItem`
- One `NSHostingView` that owns its `NSStatusItem` and draws the labels of the widgets it holds, 3 points apart, with 2 points at each end. Both layouts are the same code with one widget or with several. The offsets, the moving of labels between items and the second layout path go.
- **An item exists only while it stands in the bar.** Nothing is ever hidden. `BarItem.init` sets `isVisible = true` once, because 0.2 hid items and macOS may still hold that under the name.
- **A change of the layout** is the quit's own way out, and then a new start:
  1. The groups wanted now are compared with those last asked for, not with the items on the bar, which are gone during the wait. The same: nothing happens.
  2. The panel closes. The saved places are read into the one pending set, and every item is removed.
  3. After 0.3 s the places are written back, the set is emptied, and the items are made in list order, under the same names, from the settings as they are then.
- With no item on the bar and no change under way, as at launch, the items are made at once.
- **Its price: for about a third of a second the bar stands without mtats' items**, also when one widget is switched on or off. Accepted: it happens only when a person changes a setting or the displays change.
- **A new compact item takes the rightmost place.** If it has no saved place of its own, it is given that of the rightmost separate item, the smallest number, just before it is made. It appeared there in 13 of 13 rounds on both images, and at the left end without it ([run 2](https://github.com/marvinmarnold/mtats/actions/runs/52006973772)). Without this, mtats could vanish behind the notch at the update to 0.3.0. If nobody ever dragged an item, there is no place to give.
- **What 0.2 stored must go first.** 0.2.0 hides the compact item while the items are separate, and macOS keeps that as `NSStatusItem VisibleCC mtats.compact` false on both images. An item named under it loses the place it was just given. So before the items are made, one line removes `NSStatusItem Visible mtats.compact` and `NSStatusItem VisibleCC mtats.compact`. `isVisible = true` comes too late: the place is deleted as the item gets its name ([run 5](https://github.com/marvinmarnold/mtats/actions/runs/52026503544)).
- `GrowOnly`, a small SwiftUI layout, keeps each label as wide as it has ever been, so a label that grows moves its neighbours once and not at every figure.
- Length and frame are written only when they differ. A tick that changes one label redraws that label alone.

### The panel: `Panel` and `PanelPress`
- One `Panel` object is the target of every item. It owns the popover, the click-away monitor and the time of the last closing. Nothing else opens or closes a panel.
- **Every item acts at the press**, on both systems: `sendAction(on: .leftMouseDown)`. Then the time between the closing and the action is that of one event's way through the system, however long the button is held.
- **The rule**, `PanelPress.answer(isOpen:closedAt:now:)`: open → close it. Closed less than 0.25 s ago → nothing, because this press has just closed it. Otherwise → open it. The 0.25 s are needed on macOS 27 only, and are more than ten times the longest gap seen. Their price: a second press within 0.25 s of a closing is ignored. So a double click on a closed panel opens and closes it, and on an open one closes it. Both are intended.
- **A popover for each opening.** The panel counts as closed from `popoverWillClose`, and the next press gets a new popover. So a press that arrives while the old one still fades is answered like any other, and no animation decides anything. The content is freed at each closing, which row 3 of `docs/budgets.md` asks for. The old popover is held until `popoverDidClose`.
- **Any item closes it.** With the panel open, a press on another item closes it and does not move it: the content would be the same, and "the same press closed it" could not be told apart from "another item was pressed".
- **What closes it**: a press on any item; a press anywhere else (transient behaviour inside our own app, the global monitor in others, as today); its own update row and footer buttons, before they act; a change of the items; a quit. Escape closes it when the panel has the keyboard, through the transient behaviour, as today; an accessory app that is not in front does not get the key, and nothing is added for that.
- It hangs below the item that was pressed, at its middle. In the one item for all that is the middle of the item. No place of a click is read.
- `show` does nothing for an item that is out of sight. Then the panel is marked closed at once; otherwise the next press would try to close something that is not there.
- **What it shows**: the "Update available" row when an update waits; for each widget its icon, name and rows, as phase 2 draws them; the footer. All four can be taller than a small display, so the rows scroll above a height of the lowest display less 80 points. The update row and the footer never scroll away.
- **The footer**: "Settings…", "Check for Updates…" (absent in a build without an updater), "Quit".
- **The store**: `panel(isOpen:)` for all in place of `panel(_:isOpen:)` for one. An opening shows the rows held, then calls each switched-on widget once with the reason `panelOpened`. So any item's panel shows the address and may fetch it, with the lookup on and at most once in five minutes: Network's own rule does not change. The notes of 0.2.0 promise a lookup "only when you open the Network panel", so this is said in two places: in the notes of 0.3.0, and beside the switch (see Settings). A closed panel's rows are not written.

### Saved places
- `takeDown` serves a change of the layout and the quit. It reads the saved places, removes the items, and 0.3 s later writes the places back and calls what comes next.
- **Changes that overlap.** What was read and is not yet written back is kept in one pending set. A second change, or a quit, within the 0.3 s adds what it reads, a pending place winning over a newer reading, and starts the one timer again. So neither loses the places that the first one deleted, and a quit brings no item back.
- A change of the layout puts back only the `NSStatusItem Preferred Position ` keys, so that no stored "hidden" returns. The quit puts back every `NSStatusItem ` key, as was proven.
- The quit keeps both its guards: `isLeaving` stops a second quit and any new item. `main.swift` keeps `applicationShouldTerminate`. The 0.3 s stays a `Timer` in the common modes: while AppKit waits for the reply, work on the main queue may not run.

### Settings
- Under "Look up public IP": "Asks an outside service when you open any mtats panel, at most once in five minutes, never in Low Power Mode."
- The form is as high as its rows (`.fixedSize` vertically), and the window takes that size before it is centred; otherwise rows are cut off.
- One form, no tabs. A refused bundle's reason is a small line under the picker, and there is none when all is well.
- **The help row**, always there: "Nothing in the menu bar? Look in System Settings, Menu Bar. macOS may be hiding mtats, or the app that first started it, such as Terminal." Its button, "Open Menu Bar Settings…", opens `x-apple.systempreferences:com.apple.ControlCenter-Settings.extension`. That opens the pane "Menu Bar" on both images ([run 1](https://github.com/marvinmarnold/mtats/actions/runs/52006690143)), but no list of apps was seen there. So no words, here or in the notes, promise a list or a switch until session A has seen one.
- The window opens in the middle of the screen, once; after that it stays where the person put it. There is no gear to hang it under.
- "Quit mtats" stays here too: with no item in the bar there is no footer.

### Where the macOS 27 delegate would go
`BarItem.init` would set `expandedInterfaceDelegate` in place of the target and action. The delegate's two calls are `Panel`'s own `show` and `close`, and the end of a panel calls `cancel()` on the session. All of it sits in `BarItem.swift` and `Panel.swift`, about 25 lines. There is no room for them; item 4's page asks for it.

## Files and lines

Compiled, and counted with `Scripts/check-lines.sh`, plus one line that is not in the sketch (the removal of the stored "hidden"). "Now" is `main` at 03c8a58.

| File | Now | After | What goes and what comes |
|---|---|---|---|
| `StatusBarController.swift` | 454 | 135 | Goes: `Slot`, both layout paths, the gear, `combinedClicked`, auto-collapse, the 3 s timer, the display wait, `PanelClicks`, `PopoverShower`, the second call of `present`. Stays: the quit, the Settings window. Comes: `layOut`, `makeItems`, `takeDown`, the panel's content |
| `MenuBarFit.swift` | 64 | 0 | Deleted, with `HiddenDebounce` and `SettingsPlacement`. The reason for the compact layout moves to `BarLayout` |
| `StatusItemIdentity.swift` | 44 | 0 | Deleted, with `DisplaySettle` and `StatusItemMigration`. The names and their reason move to `BarLayout` |
| `BarItem.swift` | 0 | 88 | `BarLayout` 17, `BarItem` 48, `GrowOnly` 14, `Observed` 5, the head 4 |
| `Panel.swift` | 0 | 66 | `PanelPress` 12, `Panel` 50, the head 4 |
| **Status item code** | **562** | **289** | **cap 289; it was 285, the smaller of 290 and 1,600 less everything else** |
| `WidgetViews.swift` | 106 | 121 | The panel's frame with footer and scrolling; a section for each widget |
| `SettingsView.swift` | 107 | 95 | The tabs and `DiagnosticsView` go; the picker, the help row, the words beside the lookup and the refused bundles come |
| `SettingsStore.swift` | 66 | 66 | `compactMenuBar` becomes `Bool?` |
| `WidgetStore.swift` | 115 | 115 | One `panel(isOpen:)` for all |
| `main.swift` | 97 | 96 | The call of the clean-up |
| All other product code | 822 | 822 | Untouched |
| **Everything else** | **1,313** | **1,315** | |
| **Product code** | **1,875** | **1,604** | **limit 1,604; 4 over the first 1,600** |

- **The shortfall is 4 lines, so the limit of 0.3.0 becomes 1,604** and the cap 289, by the rule of `docs/archive/phase-3.md`. The 4 lines give the new compact item its place; without them the total is 1,600. One of them, the removal of the stored "hidden", is not in the compiled sketch. They stay, because the alternative is an update after which mtats may be out of sight. Nothing is squeezed to stay inside: no comment that records a platform fact goes.
- **The pull request that carries this page raises it, before item 3 starts**, says so in its first line, and is agreed by someone other than this page's author. It changes every place that stated 1,600 as the limit:
  - `Scripts/check-lines.sh`: `RUNG=1600` for 0.3, which the preflight uses; and `Scripts/tests/test-check-lines.sh`: "rung for 0.3: 1600".
  - `CLAUDE.md`: the rungs under "Product code and its budget".
  - `docs/archive/phase-3.md`: the opening, "What goes, what stays, and the limit" (the limit and the cap), and "Done when".
  - Not `Scripts/line-ceiling.txt`: item 3's own pull request lowers that, to 1,604.
- **What could still add lines**: 16 if the old keys hide an item (the clean-up stays). Then this page states the new shortfall first.

## Still to be tried
The runs linked above were on hosted macOS 26.7.3 and 27.0.1, with one display, no notch, and posted presses instead of a hand.

**Before item 3 starts: the old keys**, on both hosted images. Stable 0.2.0, before its first start: `statusItemNamesMigrated` true, and both `NSStatusItem Visible Item-N` and `NSStatusItem VisibleCC Item-N` false for N from 0 to 5. The clean-up then does not run. Pass: every item is drawn, and the clean-up goes: each item has a name and is told to be visible when it is made. If not, it stays.

**Session A, on a real Mac.** For the notch and the picker the app is started without the `-compactMenuBar` launch argument:
- **The Menu Bar pane.** Does the button open it, and is there a list of apps with mtats in it? Only then may the help row name a switch.
- **A notch.** "Automatic" gives one item, in sight, at the first start and after a change of the picker.
- **A mirrored display**, if one is at hand: macOS then names one display, and which one decides "Automatic".
- **The upgrade from 0.2.0** (or `rc.1`, the same product code), with one widget switched off and compact on: the one item is there. Then "One item for each", and the widget on again: every item is there. This tries `isVisible = true` against what a real 0.2.0 stored.

If session A was run before the candidate that carries item 3, the last three are asked with the founder's look.

## Order of commits
0. Before item 3 starts: the old keys are tried, and the limit is raised. Neither this page's pull request nor the limit pull request merges before the tag `v0.2.0` exists: a stable release may differ from its newest candidate only under `Releases/`, so `Scripts/stable-guard.sh` would refuse the tag.
1. `BarLayout` and `PanelPress` with their tests; nothing uses them yet.
2. The store's `panel(isOpen:)`; `Panel`; the panel's frame, sections and footer. Both old layouts open the one panel. `PopoverShower` and `PanelClicks` go.
3. `BarItem` and `layOut`. The gear, auto-collapse and the two helper files go.
4. Settings: the picker, the help row, the refused bundles. The Diagnostics tab goes.
5. The look, its checker and the session script.
6. A new ADR: one panel, one path for both layouts, and nothing asks whether an item is seen. `CONTEXT.md` gains "Panel" and "Layout" and says that the host draws one panel. `CLAUDE.md`, "Not building", speaks of the deleted code in the past. `docs/budgets.md`: row 15 says "panel open" and not "Network panel open"; a probe run in normal layout has 4 items and not 5. The line ceiling goes down to 1,604.

Each commit builds and passes its tests; the ceiling moves with the last. After stable 0.3.0 the site changes: the menu bar picture with the gear and its words, the four dropdown pictures and the Settings picture, and all their alt texts.

## Tests
- **`BarLayout`.** No choice: compact for one display with a notch; separate for one without, for two displays of which one has a notch, and for none. Each of the two choices wins over every display. The names are compared with literal texts, since a changed name loses everybody's place. No widgets give no item, in both layouts.
- **`PanelPress`.** Nothing ever closed: open. Open: close. Closed 5 ms ago: nothing. Closed 0.25 s ago: open. Closed 0.3 s ago with the fading still running: open. The last case has a test on `Panel` too. It asserts that the first popover was shown, that it is still shown (`isShown`) at the second press, and that the second popover is another one and is shown. Where the first is already gone, with Reduce Motion on, the test is skipped and says so; it never passes. It puts a panel on the screen, so it runs only when asked, like the wiring test, and the look runs it as step 3. Before the item-3 pull request the build machine records one pass of it that did not skip, and that pull request's body records the pass. If none can be had, the pure `PanelPress` case and step 3 of the look are the proof.
- **The store.** `panel(isOpen:)` calls each switched-on widget once and no other; a closing calls none; no rows are written while it is closed. The fetch tests stay with the new call.
- **The items** (`ItemReuseTests.swift`, rewritten, since items are no longer kept). A start in compact makes one item at once. No item stands during the wait. In list order from the right: at the first showing, after compact and back, after two changes in one turn, after a change during the wait. A saved place deleted during a change is back after 0.3 s (the test plays macOS's part, as the quit test does), also when a second change or a quit comes 0.1 s after the first. A quit during the wait brings nothing back. A new compact item takes the smallest saved place, and later keeps its own.
- **The setting.** With the old key `combineMenuBarItems` true and no new one: compact. Then "Automatic" is chosen: no value, also in a new store on the same preferences.
- **`GrowOnly`.** A label that goes from a long text to a short one keeps its width.
- **The drawing.** The panel holds four sections in the list's order, the update row when an update waits, and the three footer buttons. With 70 rows it is no higher than its limit and still has its footer; with few rows it is as high as they are. Settings holds the help row, its button, a refused bundle's reason, the words beside the lookup switch, and no "Diagnostics"; its window is as high as its rows.
- **What goes**: `PanelClickTests.swift`; in `MenuBarFitTests.swift` all but the layout's order of names, which moves; the `StatusItemMigration`, `DisplaySettle` and `SettingsPlacement` tests. In `StatusBarControllerTests.swift` the selector test names `press`; the Settings test calls `openSettings()` directly.

## The look
`look.py` gains `check`, which fails the run on a miss. `menubar click` gains the time the button is held, and watches for 1.5 s after the release. `menubar items` reads 12 levels deep, since the rows now sit in a scroll view. `menubar` gains `press`, the accessibility press. The checker knows the panel by its content: the name and at least one row of every switched-on widget, and the footer's three buttons.

The steps, in both layouts and on both images:
1. Every item is drawn: four, or one. One run has compact as the machine's first launch, by an input of the workflow.
2. A click on each item opens the panel; in compact, one click 16 points from the left end and one 16 points from the right end.
3. A second click closes it, and it is still closed a second later. Held for 80 ms and for 1 s, with Reduce Motion on and off. The press that arrives while the panel fades is tried here too, 0.3 s after a click on the empty menu bar (not the desktop: after a click there macOS 27 delivers no press to the menu bar for about half a second), with Reduce Motion off: the panel must be open at the end. Where an image refuses to switch Reduce Motion, the results say so, and those two are run once on the build machine with a copy.
4. A click on another item closes it, and so does a click on the desktop. "Settings…" in the footer opens Settings, and the panel is gone. Escape is pressed once with a panel open: recorded beside what 0.2.0 does, and a miss only if 0.2.0 closes.
5. **The keyboard step is `AXPress` on the item.** Posted Control-F8 and arrows would first have to count their way through other apps' items. It is what VoiceOver does, not what Return does: so each look records "Return not proven", and session A's hand answers it.
6. Opening the app again shows Settings. The help row's button opens the pane "Menu Bar", known by the window's title.
7. The old keys, as in the open experiment, once. The twelve quits stay as they are.
8. **The upgrade from 0.2.0**, before session A meets it. Twice: with one widget off and compact on, and with compact switched on and off again. After the update, and after each choice of the picker, every item that should be there is drawn. The second case starts with a dragged order: places are written for mtats' items and, on both sides of them, for two marker items of a helper app. There 0.2.0 leaves the compact item stored as hidden. Pass, after "One item for all" is chosen: the compact item stands between the markers, right of the left one, and is there again after a quit and a start.
9. **The places, in the running app.** The app is started without the `-compactMenuBar` launch argument, which would override what the picker writes. An order is written before the start. The picker in the open Settings window is set through accessibility (`menubar choose`, new): "One item for all", then "One item for each". The order is read 1 s after each choice, then again after a quit and a start. Once more with no order written. Then over a start: "One item for all", quit, start, "One item for each", read. One widget off and on again, read.

A shell test shows the checker failing two recordings: a second click of 0.1.3, and a panel without one widget's rows.

The session script asks the new build: do you see mtats; one item or several; does a click open the panel; does a second click, a long one too, close it; does a click elsewhere; does Return open it. The questions about merging by itself and about which panel opened go. The questions under "Still to be tried" come in. The `look` mode has the phase page's four.

## Changes to the phase page
Made there in the pull request that carries this page.
- **Three choices, not two.** The phase page has compact by the rule or by request. A stored "no" now wins over the rule too.
- **The second grep.** `Timer\(` also finds the 0.3 s of the quit, which came after that page was written. It becomes `grep -rnE 'repeats: true|makeTimerSource' Sources Plugins`, one line, the store's clock.
- **The items are not kept.** "Items made once and then only shown or hidden" becomes "items made anew at each change of the layout". `ItemReuseTests.swift` is rewritten, so "still passes" becomes "passes".
- **The help row** promises neither a switch nor a list of apps until session A has seen them.
- **When it merges.** This page's pull request and the limit pull request wait for the tag `v0.2.0` (see "Order of commits", step 0).
- **The press during the closing.** The phase page asks a unit test for it. That test skips with Reduce Motion on, so the proof is one recorded run on the build machine that did not skip, or else the pure case and step 3 of the look (see "Tests").
- **The figures.** 0.2.0 ended at 1,875 lines (`main` at 03c8a58), 562 of them status item code. The limit is 1,604 and the cap 289.

## What can go wrong
- **Everybody with a notch and no choice stored sees their separate items become one** at the first start of 0.3.0. It is the phase's rule. The notes say it in their first lines, with the way back. The notes also say that the panel of any item now asks for the public IP.
- **With two displays the panel shows on the wrong one.** The hosted Macs have one. Session A has a second one; the panel's place follows the item's button, as today.
- **`GrowOnly` or the one hosting view draws a point differently**, or costs `WindowServer` more in compact layout, where four views become one. The pull request shows the label pictures of every golden case before and after, and the probe's comparison with the baseline decides. The way back is one hosting view for each label, about 15 lines, so then the limit's rule applies.
- **The compact item arrives at the left end after an update**, where a notch can hide it. A stand-in that stored a hidden item as 0.2.0 does, then changed to compact and gave it the rightmost place, put it left of everything in 10 of 10 rounds on each image. With the two stored keys removed just before the item was made, it stood between the markers in 10 of 10, also after the next start ([run 5](https://github.com/marvinmarnold/mtats/actions/runs/52026503544)). The line is in the design, and the second upgrade case of the look holds it.
- **Changes and quits close together** were tried: two changes 0.1 s apart, and a change followed by a quit 0.1 s later and then a start, from separate and from compact. Order right and all places kept, 10 of 10 each on both images (same run).
- **The 0.3 s wait is itself a risk**: if a Mac needs longer to let the items go, places are lost, and the way back is a longer wait.
- **A press on an item that is out of sight still starts the public IP lookup**, though no panel appears: the store hears of the opening before `show` finds nothing to hang it on.
- **The one compact item can still arrive out of sight**, behind the notch, for a person who never dragged an item: there is no place to give it. Then the notes' way back holds: open mtats again, which shows Settings, and choose "One item for each".
- **On macOS 27 the compact item appears at the far left for someone who had dragged.** A dragged position is kept in macOS's own store there, not in preferences, so after the update there is no place to give it, and the price paid for one works on macOS 26 only. The notes of 0.3.0 must say: if mtats cannot be seen, open it again and choose "One item for each".
- **Displays that change several times in a few seconds** switch the layout back and forth, and the items are gone until 0.3 s after the last change. The places are kept. If the look or the founder finds that disturbing, a wait before the change is added then, not before.
- **The 0.25 s are too short on a slow Mac**: the second click opens the panel again, as in 0.1.3. The constant then goes up, to at most 0.5 s.
- **This page is wrong** if the look's step 9 reads a wrong order, or an item is missing after a change: then item 3 stops, and the way to change the layout is decided again here.

## Not decided here
Phase 4: sections, history, a widget in the panel and not in the bar, the first-run window. Item 4: the delegate. Not taken: a panel that moves from item to item, a right click with a meaning of its own, a highlighted item while the panel is open, and a warning when the last widget is switched off.
