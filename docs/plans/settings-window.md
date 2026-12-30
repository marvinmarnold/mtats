# The Settings window

Status: designed, not built. The code below was checked against the sources and the SDK but never compiled. Branch: `settings-fun`.

**Goal.** A functional, utilitarian Settings window: dense, clear, native controls, system accent only. Polish comes from alignment, spacing and sizing. What a person changes is seen at once in a preview at true size.

**Out of scope.** The panel, the menu bar items, any new setting, a store for third-party plugins, `/Applications/mtats.app`, a pull request.

## What was wrong
- One colour for each widget, a gradient behind the preview, tinted cards, bouncing icons: decoration that says nothing.
- A grid of cards for what is a list. Cards of widgets without a load are half empty, and the last row is ragged.
- Three look tiles 45 points wide with drawings nobody can read, and two chevrons in the corners of every card.
- Four kinds of alignment on one page, a paragraph across the foot, and a preview scaled by 1.25, so not what the bar shows.

## The design
One window, 500 points wide, two pages chosen by a segmented control at the top. No sidebar: there are five general settings, too few to navigate. No welcome flow: a first launch adds one sentence.

```
              [ Menu Bar | General ]
  Preview                      cpu 23%  mem 61%  gpu 12%
 +------------------------------------------------------+
 | =  icon  CPU               [Text | Bar | Graph]  (o) |
 | =  icon  Network                                 (o) |
 | =  icon  Disk                                    ( ) |
 +------------------------------------------------------+
 | Layout                                   Automatic v |
 | Refresh every                      [1 s | 2 s | 5 s] |
 +------------------------------------------------------+
 Plugins
 | icon  Agents                                   [Add] |
 +------------------------------------------------------+
 | Nothing in the menu bar?   [Open Menu Bar Settings…] |
```

General: Launch at login, Look up public IP; then the two update switches and the version with "Check for Updates…"; then "Quit mtats".

| Part | Rule |
|---|---|
| Container | `Form` with `.formStyle(.grouped)`: the system draws cards, row heights, separators and both appearances |
| Spacing | 4 inside a label, 8 between things in a row, 12 above the page control and the preview, 20 at the window's sides |
| Type | 13 regular for rows, the form's own section header, 11 secondary for the few captions. Nothing larger |
| Columns | handle 12, icon 20, name, then the look and the switch flush right. A widget with no load has no look; its switch stays in line |
| Colour | `.primary`, `.secondary`, and the accent the system puts on switches. Icon and name are secondary when off |
| Preview | the real `WidgetLabel` at scale 1 on a band 28 high (`.quaternary`, radius 6), flush right as in the real bar, spaced as the layout in force. Not enough room: cut at the left |
| Look | a native segmented control with words. The preview beside it shows what each means |
| Focus, hover | the system's. The handle takes focus; up and down arrows move the row |
| Motion | none of our own. No haptics |
| Agents | "Add" puts its row in the list right above, switched on. Its switch only hides it; "Remove" takes it out of the list |

## Facts the build must respect
- `look-places.sh` clicks the first element that reads `GPU` in Settings and expects the widget to switch. So the preview is one element with a label of its own, and the row's icon and name are hidden from accessibility: only the switch reads `GPU`.
- `menubar.swift` looks for a pop-up button with the value `Automatic`, `One item for each` or `One item for all`, and `look.sh` for a button `Open Menu Bar Settings…`. Both stay on the first page, word for word.
- `look.py` knows Settings by the text `Launch at login`, which moves to the second page. It must look for `Open Menu Bar Settings…` instead; the stand-in in `test-look.sh` holds both texts already.
- `AgentsSection` and two tests know the window by its title, `mtats Settings`. Keep it.
- `widget.agents.enabled` means both "added" and "switched on" today: switching Agents off would drop its row and leave the terminal bar set up with no way to undo it. Step 1 separates the two.
- A modifier on a `Group` goes to each child, so the alert and the notices of `AgentsSection` hang on its first row.

## Steps

**1. `Sources/mtats/SettingsStore.swift`: added is not the same as switched on.** `keepAgents` stays as it is.

```swift
/// Agents is in the list only once it was added; switching it off leaves it there.
func isAdded(_ id: String) -> Bool { id != "agents" || defaults.object(forKey: "agentsAdded") as? Bool ?? isEnabled(widgetID: id) }

func setAdded(_ added: Bool) {
    defaults.set(added, forKey: "agentsAdded")
    setEnabled(added, widgetID: "agents")
}
```
In `setEnabled`, before the write: `if widgetID == "agents", isAdded(widgetID) { defaults.set(true, forKey: "agentsAdded") }`. `setAdded(false)` writes `agentsAdded` first, so this does not turn it back on.
Check: a new test in `SettingsStoreTests`: new install, not added; `setAdded(true)`, added and on; `setEnabled(false)`, added and off; `setAdded(false)`, neither; an old install after `keepAgents(isNewInstall: false)`, then switched off, still added.

**2. `Sources/mtats/SettingsView.swift`: replace all but `UpdateRow`.** Delete `MenuBarPreview`, `WidgetCard`, `accent`, `tap`. Keep `step`, `drop` and `ordered`.

```swift
    @State var general = false // last, after onMove

    public var body: some View {
        VStack(spacing: 0) {
            Picker("Page", selection: $general) {
                Text("Menu Bar").tag(false)
                Text("General").tag(true)
            }.pickerStyle(.segmented).labelsHidden().fixedSize().padding(.top, 12)
            if !general {
                if welcome { Text("mtats is in your menu bar. Choose what it shows.").padding(.top, 12) }
                preview.padding([.horizontal, .top], 20)
            }
            Form { if general { generalPage } else { menuBarPage } }.formStyle(.grouped).scrollBounceBehavior(.basedOnSize)
        }.frame(width: 500).fixedSize(horizontal: false, vertical: true)
    }

    /// The person's own items, as wide as they are in the bar.
    private var preview: some View {
        let on = ordered.filter { settings.isEnabled(widgetID: $0.widget.id) }
        let compact = BarLayout.isCompact(asked: settings.compactMenuBar, notches: NSScreen.screens.map { $0.safeAreaInsets.top > 0 })
        return HStack {
            Text("Preview").font(.subheadline).foregroundStyle(.secondary)
            HStack(spacing: compact ? 3 : 12) {
                ForEach(on, id: \.widget.id) { state in
                    Observed { WidgetLabel(icon: state.widget.icon, lines: state.label.lines, severity: state.label.severity,
                                           look: state.label.look, loads: state.label.loads) }.fixedSize()
                }
            }.frame(maxWidth: .infinity, alignment: .trailing).clipped()
        }
        .padding(.horizontal, 8).frame(height: 28)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview: " + (on.isEmpty ? "nothing" : on.map(\.widget.displayName).joined(separator: ", ")))
    }

    @ViewBuilder private var menuBarPage: some View {
        Section {
            ForEach(shown, id: \.widget.id) { state in
                let id = state.widget.id
                WidgetRow(state: state, store: store,
                          on: Binding(get: { settings.isEnabled(widgetID: id) }, set: { settings.setEnabled($0, widgetID: id); onToggle() }),
                          look: Binding(get: { settings.look(widgetID: id) }, set: { settings.setLook($0, widgetID: id); onToggle() }),
                          move: { step(id, $0) })
                    .dropDestination(for: String.self) { dropped, _ in drop(dropped.first, on: id) }
            }
        }
        // Section: Picker "Layout" with today's three choices and .help; Picker "Refresh every", segmented and .fixedSize().
        // Section("Plugins"): AgentsSection if the widget exists, then loader.diagnosticMessages as captions. No section without either.
        // Section: LabeledContent, title "Nothing in the menu bar?", caption
        //   "macOS may be hiding mtats, or the app that first started it, such as Terminal.", and the button as it is today.
    }

/// One widget: its place, its look and its switch.
private struct WidgetRow: View {
    let state: WidgetState
    let store: WidgetStore
    @Binding var on: Bool
    @Binding var look: BarLook
    let move: (Int) -> Void
    var body: some View {
        let name = state.widget.displayName
        HStack(spacing: 8) {
            Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary).frame(width: 12, height: 20).contentShape(Rectangle())
                .draggable(state.widget.id)
                .focusable()
                .onKeyPress(keys: [.upArrow, .downArrow]) { move($0.key == .upArrow ? -1 : 1); return .handled }
                .help("Drag, or press the up and down arrow keys")
                .accessibilityLabel("Order of \(name)")
                .accessibilityAdjustableAction { move($0 == .increment ? -1 : 1) }
            Group {
                WidgetIcon(name: state.widget.icon, side: 15).frame(width: 20)
                Text(name)
            }.foregroundStyle(on ? .primary : .secondary).accessibilityHidden(true) // the switch has the name
            Spacer()
            // A load comes with a reading, so the label is watched until there is one.
            if on, store.hasLoad(state.widget.id) || state.label.look != .text {
                Picker("\(name) in the menu bar", selection: $look) {
                    ForEach(BarLook.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            Toggle(name, isOn: $on).toggleStyle(.switch).labelsHidden()
        }.frame(minHeight: 24) // the same with and without the look
    }
}
```
- `shown` becomes `ordered.filter { settings.isAdded($0.widget.id) }`.
- `generalPage`: the two toggles of today with their `.help`; then `UpdatesSection` in a `Section`: both toggles, and a row with the version (`UpdateRow` under it) at the left and "Check for Updates…" at the right, still disabled by `canCheckForUpdates`; then a `Section` with "Quit mtats", flush right. With no `updateControls` the version row stays, without the button.
- Third-party diagnostics keep their exact text, and the comment that cites spec §4.2.

Check: it compiles; every setting in the table under "Nothing lost" is there.

**3. `Sources/AgentsSettings/AgentsSection.swift`: rows, not a card.** `body` is a `Group` of two rows. First: icon in the 20 column, "Agents" with "Your coding agents, in the menu bar." under it, and one plain button, "Add" or "Remove". No tint, circle, "Added" label or `.borderedProminent`. Second, when added: "Terminal bar and weekly limit", the words or the failure under it as a caption, then "Set up" and "Undo". "Set up" also stands there, disabled, while `offer` is nil, so nothing jumps. `act` starts with `guard !busy, AgentHelper.isRealApp`, so a test copy shows no error about a missing helper; the check around `Remove`'s undo then goes. `.alert`, `.onAppear` and `.onReceive` go on the first row. The alert's text does not change. In `SettingsView`: `AgentsSection(added: settings.isAdded("agents")) { settings.setAdded($0); onToggle() }`.
Check: `AgentOfferTests` pass unchanged.

**4. The window, `StatusBarController.openSettings`.** The top edge must stay where it is when the page or the rows change the height. `NSHostingView` may do that by itself. Test it: extend `test_theSettingsWindow_isAsHighAsItsRows` to add a widget row while the window is open and compare `frame.maxY`. If it moves, or the height does not follow, set `sizingOptions = []` on the hosting view and set the frame from its `fittingSize`, top edge kept, whenever that size changes.

**5. Tests and CI.** `Scripts/ci/look.py` line 74: `Launch at login` becomes `Open Menu Bar Settings…`. In `WidgetViewsTests` the help sentence becomes the new title and caption; add a tree test: with a fake widget named `GPU` the first element that reads `GPU` is the switch, and a look reads `Text`, `Bar`, `Graph`; add one for `SettingsView(…, general: true)` that finds "Launch at login", "Look up public IP" and "Quit mtats".
Check: `Scripts/tests/run.sh`, and `swift test --filter 'SettingsStoreTests|WidgetViewsTests|StatusBarControllerTests|AgentOfferTests'`, each through `~/.claude/tools/heavy run`.

**6. Pictures, looked at.** A throwaway test, never committed, puts `SettingsView` in a real titled window with temporary preferences and fixed readings: CPU as a graph, Memory as a bar, Network, GPU as text, Disk and Battery off. Draw with `cacheDisplay` on the window's frame view (`contentView.superview`); if switches or cards are missing there, use `screencapture -o -l <window number>`. Write `final-light`, `final-dark`, `final-general`, `final-added` and `final-first-launch` (`.png`) to the `shots` folder named in the brief, at 2x. Two rounds at least. Ship only when all of these hold:
- Switches share one right edge with the pop-up, the segmented controls and the buttons.
- The preview's side edges are those of the cards. If the form's own margin is not 20, change the preview's padding, not the form's.
- Rows with and without a look have the same height; no text is cut or wraps at 500.
- The only colours are the accent on switches, the network arrows and a severity.
- The first page with Agents added is at most 700 high with its title bar. If not, use `.controlSize(.small)` on the form.
- Labels, off rows and the handle can be read in light and dark.

**7. Lines and commit.** Set both ceiling files to the counts `Scripts/check-lines.sh` prints. Commit as the repository owner alone, no credit lines, then push `settings-fun`.

## Nothing lost
Widget on or off, look, order; layout; refresh; launch at login; public IP; check for updates, automatic checks, beta, update waiting, version; Open Menu Bar Settings; skipped plugins; Agents add, remove, set up, undo; quit.

## Lines
The app counts 3,615 here against 3,480 on `agent-bar`; a stable release is refused above 3,500. `SettingsView.swift` should fall from 231 to 180 or fewer and the agents plugin should not grow past 760. That still leaves the app some 65 lines over. Report the real number; do not squeeze this screen for it. The rest must come from elsewhere, or the rung must be raised, before the stable release.

## Risks and the way back
- **A grouped `Form` has no natural height in a hosting view** (it is a scroll view). Seen at once in step 4: the window opens too low or empty. Then measure the content with `onGeometryChange` and set the form's height from it. Do not go back to hand-drawn cards.
- **Dragging the handle fights with focus or the form.** Then drop `.focusable()` and `.onKeyPress`, and give the row a context menu, Move Up and Move Down, that VoiceOver and the keyboard also reach.
- **A change of widgets rebuilds the menu bar items** (0.3 s), as it does today. Not touched here.
- Way back: each step is its own commit; `git revert` them. `agentsAdded` is a new key that older versions ignore.

## What would show this is wrong
The owner still calls it amateurish with every check of step 6 met; or a new person does not find Agents; or two pages turn out to be one too many, which is likely if General holds under four rows after a later change.
