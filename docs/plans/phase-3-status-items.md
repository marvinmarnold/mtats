# Phase 3, item 3: the status items

Draft of 2026-12-26, amended after a first review. The compiled line count and the results of the experiments are still open.

Item 3 of `docs/plans/phase-3.md` rebuilds the status items. This page settles the design before anybody codes it: which items there are, the one panel and what closes it, the files and their lines, the tests, and what must be tried on a hosted Mac first. The phase page's decisions stand. The four places where this page differs from it are listed under "Changes to the phase page".

## Terms
- As on the phase 3 page. A press: the mouse button going down on an item. The action: what macOS calls in the app for it. A saved place: the key `NSStatusItem Preferred Position <item name>` in the app's preferences, where macOS keeps where a person dragged an item.
- The sketch: the code of this page written out in full, to count its lines. It was counted and never compiled. The stand-in app: the small app with five items that found the quit order (pull request 45).

## What we know, and how
- **When an item acts.** Under posted clicks the action runs at the press on macOS 27 and after the release on macOS 26 (hosted look). `NSControl` has `sendAction(on:)`, which names the events that send it.
- **What closes a panel.** On macOS 26 a press on our own item closes the open panel through the popover's transient behaviour, before the action runs. Our click-away monitor does not see that press. Who closes it on macOS 27 was not looked at. `NSPopover.h` says that the exact interactions that close a transient popover "are not specified".
- **Why a second click opened the panel again.** `isShown` stays true until the closing animation ends: about 0.5 s, or under 2 ms with Reduce Motion on. Today's guard of 0.5 s covers short clicks. A press of 0.8 s still opens the panel again.
- **Monitors.** `NSEvent.h`: a global monitor gets copies of events sent to other apps, delivered asynchronously, and none sent to our own. So its order against the action is not promised.
- **The quit on macOS 27.** An app that quits with items on the bar is often started again. The cure is an order: remove the items, wait 0.3 s, put the saved keys back, exit.
- **Saved places.** Removing an item or setting `isVisible = false` deletes its saved place. So compact layout, and switching a widget off, lose a person's order today. An item that nobody ever dragged has no saved place at all (read in the preferences of one macOS 26 install).
- **The notch.** `NSScreen.safeAreaInsets.top` is above 0 only on a display with a notch, and only built-in displays have one.

## The design

```swift
enum BarLayout { static func isCompact(asked: Bool?, notches: [Bool]) -> Bool
                 static func groups(_ ids: [String], compact: Bool) -> [(name: String, ids: [String])] }
final class BarItem: NSHostingView<AnyView> { let item: NSStatusItem; private(set) var ids: [String]
                 init(name: String, panel: Panel); func show(_ widgets: [WidgetState]) }
enum PanelPress { case open, close, nothing
                 static func answer(isOpen: Bool, closedAt: TimeInterval?, now: TimeInterval) -> PanelPress }
final class Panel: NSObject, NSPopoverDelegate { init(content: @escaping () -> AnyView, onChange: @escaping (Bool) -> Void)
                 @objc func press(_ button: NSStatusBarButton); func close() }
// StatusBarController: items: [String: BarItem], present, applyEnabledState, layOut, keepingPlaces, leaveMenuBar, openSettings
```

### One list
The store's widgets, in the order the loader found them, less those switched off. The items, the panel and Settings all read it. In 0.3.0 the one switch sets both "in the bar" and "in the panel"; phase 4 splits them where the list is filtered, in one place.
- In the one item for all, and in the panel, the order reads from the left and from the top.
- Separate items are made in the same order as today, so they read from the right, as today. Making them last first would read better, but it would turn the bar around for everybody who never dragged an item, because those have no saved place.

### Which items: `BarLayout`, pure
- `isCompact(asked: Bool?, notches: [Bool]) -> Bool` is `asked ?? (notches == [true])`. `notches` has one entry for each display. That is the whole of "Automatic": one item for all when the only display has a notch.
- `groups(_ ids:, compact:)` gives each item's name and the widgets it holds: `mtats.compact` with all of them, or `mtats.widget.<id>` with one each. The names do not change. With every widget off there is no group and no item; opening the app again shows Settings.
- **The setting** is a picker with three choices: "Automatic", "One item for each", "One item for all". It keeps the key `compactMenuBar`: no value, false, true. A stored true stays compact. A stored false can only come from a person who switched compact off again, so it stays separate. Without the second choice a person with a notch could never get separate items back. An install that ran a candidate of 0.1.1 may hold the old key `combineMenuBarItems`, which is read when the new one is absent. Any choice removes the old key; otherwise "Automatic", which is no value, would read the old true again.
- The rule is asked again when a setting changes and when macOS says that the displays changed. A change that names no display at all is ignored: it is a moment between two states. There is no timer and no wait.

### An item: `BarItem`
- One `NSHostingView` that owns its `NSStatusItem` and draws the labels of the widgets it holds, 3 points apart, with 2 points at each end. Both layouts are the same code with one widget or with several. The offsets, the moving of labels between items and the second layout path go.
- It is made once, when its layout first needs it, and then only shown or hidden. A hidden item holds no widget, so nothing in it is drawn.
- **Order of a change.** First every item that has no group is hidden. Then the groups are gone through in list order, and each item is made if it is missing, and shown. Never in the order of the dictionary `items`, which is another one at each launch. Items that nobody dragged have no saved place, so the order of showing is all that places them, at every dock and undock.
- All of this, the making too, happens inside `keepingPlaces`, after the places were read: a new item with a stored "hidden" may lose its place as soon as it gets its name.
- One widget switched on again, never dragged, comes back at the left end until the next start, as today.

```swift
let wanted = Dictionary(uniqueKeysWithValues: groups.map { ($0.name, $0.ids) })
guard items.filter({ !$1.ids.isEmpty }).mapValues(\.ids) != wanted else { return }
panel.close()
keepingPlaces {
    for (name, item) in items where wanted[name] == nil { item.show([]) }
    for group in groups {
        let item = items[group.name] ?? BarItem(name: group.name, panel: panel)
        items[group.name] = item
        if item.ids != group.ids { item.show(shown.filter { group.ids.contains($0.widget.id) }) }
    }
}
```
- `GrowOnly`, a small SwiftUI layout, keeps each label as wide as it has ever been, so a label that grows moves its neighbours once and not at every figure.
- Length, frame and visibility are written only when they differ. A tick that changes one label redraws that label alone.

### The panel: `Panel` and `PanelPress`
- One `Panel` object is the target of every item. It owns the popover, the click-away monitor and the time of the last closing. Nothing else opens or closes a panel.
- **Every item acts at the press**, on both systems: `sendAction(on: .leftMouseDown)`. Then the time between the closing and the action is that of one event's way through the system, however long the button is held.
- **The rule**, `PanelPress.answer(isOpen:closedAt:now:)`: open → close it. Closed less than 0.25 s ago → nothing, because this press has just closed it. Otherwise → open it. It holds whether the closing or the action comes first. Its price: a second press within 0.25 s of a closing is ignored. So a double click on a closed panel opens and closes it, and on an open one closes it. Both are intended.
- **A popover for each opening.** The panel counts as closed from `popoverWillClose`, and the next press gets a new popover. So a press that arrives while the old one still fades is answered like any other, and no animation decides anything. The content is freed at each closing, which row 3 of `docs/budgets.md` asks for. The old popover is held until `popoverDidClose`.
- **Any item closes it.** With the panel open, a press on another item closes it and does not move it: the content would be the same, and "the same press closed it" could not be told apart from "another item was pressed".
- **What closes it**: a press on any item; a press anywhere else (transient behaviour inside our own app, the global monitor in others, as today); its own update row and footer buttons, before they act; a change of the items; a quit. Escape closes it when the panel has the keyboard, through the transient behaviour, as today; an accessory app that is not in front does not get the key, and nothing is added for that.
- It hangs below the item that was pressed, at its middle. In the one item for all that is the middle of the item. No place of a click is read.
- `show` does nothing for an item that is out of sight. Then the panel is marked closed at once; otherwise the next press would try to close something that is not there.
- **What it shows**: the "Update available" row when an update waits; for each widget its icon, name and rows, as phase 2 draws them; the footer. All four can be taller than a small display, so the rows scroll above a height of the lowest display less 80 points. The update row and the footer never scroll away.
- **The footer**: "Settings…", "Check for Updates…" (absent in a build without an updater), "Quit".
- **The store**: `panel(isOpen:)` for all in place of `panel(_:isOpen:)` for one. An opening shows the rows held, then calls each switched-on widget once with the reason `panelOpened`. So any item's panel shows the address and may fetch it, with the lookup on and at most once in five minutes: Network's own rule does not change. The notes of 0.2.0 promise a lookup "only when you open the Network panel", so this is said in two places: in the notes of 0.3.0, and beside the switch (see Settings). A closed panel's rows are not written.

### Saved places
- **The rebuild should cure the lost order, for about 10 lines**; the second experiment below decides. `keepingPlaces` reads the saved places, makes the change, and writes them back 0.3 s later. The quit needs these steps anyway, so a change of the items uses the same function.
- **Changes that overlap.** What was read and is not yet written back is kept in one pending set. A new change adds what it reads, a pending place winning over a newer reading, and starts the 0.3 s again; there is one timer. So a second change within 0.3 s, or a quit, does not lose the places that the first one deleted.
- A change of the items puts back only the places. The quit puts back every `NSStatusItem ` key, as was proven.
- The quit keeps its order and both its guards: `isLeaving` stops a second quit and any new item. `main.swift` keeps `applicationShouldTerminate`. The 0.3 s stays a `Timer` in the common modes: while AppKit waits for the reply, work on the main queue may not run.

### Settings
- Under "Look up public IP": "Asks an outside service when you open the panel, at most once in five minutes."
- One form, no tabs. A refused bundle's reason is a small line under the picker, and there is none when all is well.
- **The help row**, always there: "Nothing in the menu bar? macOS has a switch for each app under System Settings, Menu Bar. If mtats is missing there, look for the app that first started it, such as Terminal." Its button, "Open Menu Bar Settings…", opens `x-apple.systempreferences:com.apple.ControlCenter-Settings.extension`. On macOS 26.6 that is the identifier of the pane that holds "Allow in the Menu Bar", and it accepts such addresses.
- The window opens in the middle of the screen, once; after that it stays where the person put it. There is no gear to hang it under.
- "Quit mtats" stays here too: with no item in the bar there is no footer.

### The old item keys
The clean-up of `Item-N` keys goes. `show` compares each item's visibility with what is wanted and corrects it, so an old key should have no effect. The third experiment tries it.

### Where the macOS 27 delegate would go
`BarItem.init` would set `expandedInterfaceDelegate` in place of the target and action. The delegate's two calls are `Panel`'s own `show` and `close`, and the end of a panel calls `cancel()` on the session. All of it sits in `BarItem.swift` and `Panel.swift`, about 25 lines. There is no room for them; item 4's page asks for it.

## Files and lines

**Open: the "After" figures.** They are the first sketch's, never compiled, counted with `Scripts/check-lines.sh` on `main` at 03c8a58 (1,875 lines) and on the same tree with the sketch in it (1,595). They do not hold what the first review added: the pending set, the order of a change, and the line beside the lookup switch, by estimate 5 to 8 lines. The compiled sketch replaces them.

| File | Now | After | What goes and what comes |
|---|---|---|---|
| `StatusBarController.swift` | 454 | 122 | Goes: `Slot`, both layout paths, the gear, `combinedClicked`, auto-collapse, the 3 s timer, the display wait, `PanelClicks`, `PopoverShower`, the second call of `present`. Stays: the quit, the Settings window. Comes: `layOut`, `keepingPlaces`, the panel's content |
| `MenuBarFit.swift` | 64 | 0 | Deleted, with `HiddenDebounce` and `SettingsPlacement`. The reason for the compact layout moves to `BarLayout` |
| `StatusItemIdentity.swift` | 44 | 0 | Deleted, with `DisplaySettle` and `StatusItemMigration`. The names and their reason move to `BarLayout` |
| `BarItem.swift` | 0 | 94 | `BarLayout` 17, `BarItem` 54, `GrowOnly` 14, `Observed` 5, the head 4 |
| `Panel.swift` | 0 | 66 | `PanelPress` 12, `Panel` 50, the head 4 |
| **Status item code** | **562** | **282** | **cap 287: the smaller of 290 and 1,600 less everything else** |
| `WidgetViews.swift` | 106 | 121 | The panel's frame with footer and scrolling; a section for each widget |
| `SettingsView.swift` | 107 | 93 | The tabs and `DiagnosticsView` go; the picker, the help row and the refused bundles come |
| `SettingsStore.swift` | 66 | 66 | `compactMenuBar` becomes `Bool?` |
| `WidgetStore.swift` | 115 | 115 | One `panel(isOpen:)` for all |
| `main.swift` | 97 | 96 | The call of the clean-up |
| All other product code | 822 | 822 | Untouched |
| **Everything else** | **1,313** | **1,313** | |
| **Product code** | **1,875** | **1,595** | **limit 1,600** |

- **By estimate the total is now 1,600 to 1,603**, at the limit or just over it. If the compiled figure is over, this page states the shortfall, and the limit rises by exactly that, by the phase page's rule and before item 3 starts.
- **What an experiment can add to that**: 16 lines if the old keys still hide an item (the clean-up stays); about 3 if the press needs its fallback (the local monitor); at most 3 for the place of a new compact item. About 10 come off if the places cannot be kept at all.
- Nothing is squeezed to stay inside: no comment that records a platform fact goes.

## First: four experiments
Each is a throwaway branch whose look job runs a script on both hosted images. The first, second and fourth fit into one run, with the stand-in app built in the job. **Open: no result is on this page yet.** None needs item 3's code. They run after stable 0.2.0 and before item 3 starts; the results go onto this page.
1. **The press.** The stand-in app with one item that sends its action on `.leftMouseDown`, a transient popover made at each opening, and the global monitor. It logs, on the uptime clock, each action, each `popoverWillClose` and each call of the monitor. Posted presses of 80 ms and 1 s, on a closed and on an open panel, ten of each, with Reduce Motion on and off; then ten presses through accessibility (`AXPress`).
   - Pass: the action comes within 0.1 s of the press on both images. A closing by the same press is less than 0.25 s from the action. The press that opens the panel does not close it again. `AXPress` opens it.
   - If macOS 26 still acts at the release: the popover's behaviour becomes `.applicationDefined`. On macOS 26 the press then closes nothing, and the action does. A press in our own Settings window then needs a local monitor, about 3 lines, and Escape stops closing the panel.
   - If `AXPress` does nothing with that mask, the mask is not used and the same fallback applies.
2. **The places.** Five items, with saved places written beforehand in an order that is not the default. The middle one is hidden for 2 s and shown again. Three variants: nothing put back; the places put back at once; put back 0.3 s later. The order is read after the showing, and again after a quit and a new start. Twenty rounds for each variant. The names of all `NSStatusItem ` keys are printed after each step. Four more rounds, twenty times each, with the 0.3 s variant:
   - **Never dragged.** No place is written. All five are hidden, a sixth (compact) is shown, then the five are shown again in list order. The order must be that of the first start.
   - **Over a start.** Compact on, quit, start, separate: the five are made in the running app, with their stored "hidden". Once with the places read before the items are made, once after.
   - **Overlap.** Two changes 0.1 s apart, and a change with a quit 0.1 s later.
   - **The compact item's place.** Just before the sixth item is first made, it is given the saved place of the rightmost of the five. Does it appear there?
   - Pass: with 0.3 s the order is right both times, and in the first three rounds. If only "at once" puts a shown item right, the places are also written back between the hiding and the showing. If it is right only after the new start, the cure stays, and the notes say "after the next start". If it is never right, the cure goes, about 10 lines come off, and the notes promise nothing.
3. **The old keys.** Stable 0.2.0, before its first start: `statusItemNamesMigrated` true, and both `NSStatusItem Visible Item-N` and `NSStatusItem VisibleCC Item-N` false for N from 0 to 5. The clean-up then does not run. Pass: every item is drawn, on both images.
4. **The address.** `open` with the address above, then the title of the front window of System Settings, through accessibility. Pass: it is the pane with the list of apps. If macOS 27 opens another page, the button keeps the address, and the look on macOS 27 checks that System Settings opens; the row's words name the way.

## Order of commits
0. Before item 3 starts: the sketch is written again from this page on a throwaway branch, compiled, and counted. The experiments run. The page gets both results.
1. `BarLayout` and `PanelPress` with their tests; nothing uses them yet.
2. The store's `panel(isOpen:)`; `Panel`; the panel's frame, sections and footer. Both old layouts open the one panel. `PopoverShower` and `PanelClicks` go.
3. `BarItem` and `layOut`. The gear, auto-collapse and the two helper files go.
4. Settings: the picker, the help row, the refused bundles. The Diagnostics tab goes.
5. The look, its checker and the session script.
6. A new ADR: one panel, one path for both layouts, and nothing asks whether an item is seen. `CONTEXT.md` gains "Panel" and "Layout" and says that the host draws one panel. `CLAUDE.md`, "Not building", speaks of the deleted code in the past. `docs/budgets.md`: row 15 says "panel open" and not "Network panel open"; a probe run in normal layout has 4 items and not 5. The line ceiling goes down to 1,600.

Each commit builds and passes its tests; the ceiling moves with the last. After stable 0.3.0 the site changes: the menu bar picture with the gear and its words, the four dropdown pictures and the Settings picture, and all their alt texts.

## Tests
- **`BarLayout`.** No choice: compact for one display with a notch; separate for one without, for two displays of which one has a notch, and for none. Each of the two choices wins over every display. The names are compared with literal texts, since a changed name loses everybody's place. No widgets give no item, in both layouts.
- **`PanelPress`.** Nothing ever closed: open. Open: close. Closed 5 ms ago: nothing. Closed 0.25 s ago: open. Closed 0.3 s ago with the fading still running: open. The last case has a test on `Panel` too. It asserts that the first popover was shown, that it is still shown (`isShown`) at the second press, and that the second popover is another one and is shown. Where the first is already gone, with Reduce Motion on, the test is skipped and says so; it never passes. It puts a panel on the screen, so it runs only when asked, like the wiring test, and the look runs it as step 3.
- **The store.** `panel(isOpen:)` calls each switched-on widget once and no other; a closing calls none; no rows are written while it is closed. The fetch tests stay with the new call.
- **The items.** `ItemReuseTests.swift` stays, with three edits: its first test chooses separate items, since "Automatic" would depend on the Mac that runs it; "compact item and gear" becomes one item, not two; the names are literals. New: a widget switched off and on again keeps its item; a saved place deleted during a change is back after 0.3 s (the test plays macOS's part, as the quit test does), also when a second change or a quit comes 0.1 s after the first; the items are made and shown in list order after a change to compact and back.
- **The setting.** With the old key `combineMenuBarItems` true and no new one: compact. Then "Automatic" is chosen: no value, also in a new store on the same preferences.
- **`GrowOnly`.** A label that goes from a long text to a short one keeps its width.
- **The drawing.** The panel holds four sections in the list's order, the update row when an update waits, and the three footer buttons. With 70 rows it is no higher than its limit and still has its footer; with few rows it is as high as they are. Settings holds the help row, its button, a refused bundle's reason, the words beside the lookup switch, and no "Diagnostics".
- **What goes**: `PanelClickTests.swift`; in `MenuBarFitTests.swift` all but the layout's order of names, which moves; the `StatusItemMigration`, `DisplaySettle` and `SettingsPlacement` tests. In `StatusBarControllerTests.swift` the selector test names `press`; the Settings test calls `openSettings()` directly.

## The look
`look.py` gains `check`, which fails the run on a miss. `menubar click` gains the time the button is held, and watches for 1.5 s after the release. `menubar items` reads 12 levels deep, since the rows now sit in a scroll view. `menubar` gains `press`, the accessibility press. The checker knows the panel by its content: the name and at least one row of every switched-on widget, and the footer's three buttons.

The steps, in both layouts and on both images:
1. Every item is drawn: four, or one. One run has compact as the machine's first launch, by an input of the workflow.
2. A click on each item opens the panel; in compact, one click 16 points from the left end and one 16 points from the right end.
3. A second click closes it, and it is still closed a second later. Held for 80 ms and for 1 s, with Reduce Motion on and off. The press that arrives while the panel fades is tried here too, 0.3 s after a click on the desktop, with Reduce Motion off: the panel must be open at the end. Where an image refuses to switch Reduce Motion, the results say so, and those two are run once on the build machine with a copy.
4. A click on another item closes it, and so does a click on the desktop. "Settings…" in the footer opens Settings, and the panel is gone. Escape is pressed once with a panel open: recorded beside what 0.2.0 does, and a miss only if 0.2.0 closes.
5. **The keyboard step is `AXPress` on the item.** Posted Control-F8 and arrows would first have to count their way through other apps' items. It is what VoiceOver does, not what Return does: so each look records "Return not proven", and session A's hand answers it.
6. Opening the app again shows Settings. The help row's button opens the page of the fourth experiment.
7. The old keys, as in the third experiment, once. The twelve quits stay as they are.
8. **The places, in the running app.** `defaults write` between two launches proves nothing here, because then no running app ever hides an item. An order is written before the start. The picker in the open Settings window is set through accessibility (`menubar choose`, new): "One item for all", then "One item for each". The order is read, then again after a quit and a start. Once more with no order written. Then over a start: "One item for all", quit, start, "One item for each", read.

A shell test shows the checker failing two recordings: a second click of 0.1.3, and a panel without one widget's rows.

The session script asks the new build: do you see mtats; one item or several; does a click open the panel; does a second click, a long one too, close it; does a click elsewhere; does Return open it. The questions about merging by itself and about which panel opened go. Session A also asks about a mirrored display, if one is at hand: macOS then names one display, and which one decides "Automatic". The `look` mode has the phase page's four.

## Changes to the phase page
Made there in the pull request that carries this page, once it is reviewed.
- **Three choices, not two.** The phase page has compact by the rule or by request. A stored "no" now wins over the rule too.
- **The second grep.** `Timer\(` also finds the 0.3 s of the quit, which came after that page was written. It becomes `grep -rnE 'repeats: true|makeTimerSource' Sources Plugins`, one line, the store's clock.
- **`ItemReuseTests.swift` still passes** with the three edits named above.
- **The figures.** 0.2.0 ended at 1,875 lines, 562 of them status item code, so the cap is 287.

## What can go wrong
- **Everybody with a notch and no choice stored sees their separate items become one** at the first start of 0.3.0. It is the phase's rule. The notes say it in their first lines, with the way back. The notes also say that the panel of any item now asks for the public IP.
- **With two displays the panel shows on the wrong one.** The hosted Macs have one. Session A has a second one; the panel's place follows the item's button, as today.
- **`GrowOnly` or the one hosting view draws a point differently**, or costs `WindowServer` more in compact layout, where four views become one. The pull request shows the label pictures of every golden case before and after, and the probe's comparison with the baseline decides. The way back is one hosting view for each label, about 15 lines, so then the limit's rule applies.
- **The one compact item can arrive out of sight**, behind the notch, for a person with a notch who had dragged the separate items to the right end: it is new and has no saved place. Then nothing of mtats is in the bar. The notes say what to do: open mtats again, which shows Settings, and choose "One item for each". Giving the new item the place of the rightmost separate one would take about 3 lines. Nothing shows yet that macOS follows it, so it is not in the design; experiment 2 tries it, and it goes in only if it works in all twenty rounds on both images.
- **Displays that change several times in a few seconds** switch the layout back and forth. Each step ends in the right state, and the places are kept. If the look or the founder sees flicker, a wait is added then, not before.
- **The 0.25 s are too short on a slow Mac**: the second click opens the panel again, as in 0.1.3. The first experiment prints the longest time seen; the constant becomes at least three times that, and at most 0.5 s.

## Not decided here
Phase 4: sections, history, a widget in the panel and not in the bar, the first-run window. Item 4: the delegate. Not taken: a panel that moves from item to item, a right click with a meaning of its own, a highlighted item while the panel is open, and a warning when the last widget is switched off.
