# One panel, one path for both layouts, and nothing asks whether an item is seen

The Host has one panel, which every status item opens, and it holds every switched-on widget. One object owns the popover, the click-away monitor and the time of the last closing, and nothing else opens or closes it. Separate items and the one item for all are the same code with one widget or several. An item exists only while it stands in the bar: a change of the layout removes every item, waits 0.3 s, puts the saved places back and makes the items again. Nothing hides an item, and nothing asks macOS whether one is on screen.

Auto-collapse guessed from window frames that macOS had hidden an item, which needed a repeating timer, debouncing and a settling time after display changes, and was still wrong on a second display. Which layout to use now follows from the person's choice, or without one from the only display having a notch. When macOS hides the items the app cannot know it; Settings says where to look.

We rejected keeping items and only showing and hiding them: macOS deletes the saved place of a hidden item, so compact layout and switching a widget off lost a person's order. The price is that the bar stands without mtats' items for about a third of a second at each change.
