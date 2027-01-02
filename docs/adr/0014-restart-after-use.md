# The app starts itself anew after use

What the panel and Settings leave in memory goes only with the process: about 27 MB after use against 10 MB fresh (macOS 26.6, one run). So once after each use the app starts a new copy of itself and goes. It waits until there was no input for 60 s and the display is on, and no panel, window, question, link or update is open, under way or staged for the quit. A plugin that was declined stops restarts until the next launch, as a new copy would ask again.

The items are taken down and their places written back first, as at a quit. The old copy ends only when the new one has finished launching. If that takes over 10 s, the new one is ended, the old one stays and tries again after the next use. macOS 27 may itself start a second copy: one that no restart started, beside a running one, leaves at once, and a restart never opens Settings.

Only the graph points are handed over, in a file of mode 0600 in the user's temporary folder, read once. Items fill in as after a launch.

Lost: the public IP and its five-minute limit, the panel's last notice about a link, the limit on repeated links, caches, the first CPU and network differences, Settings' chosen page. The items are gone for about a second.

Off: `defaults write com.mtats.app restartAfterQuiet 0`. Rejected: `execv` in place, after which macOS 26 never drew the item again.
