# A row may carry a link, and the host follows only its own

`Row` gains an optional `link`, a URL as text. A change to a public type of the kit is a new plugin API version (ADR-0006), so the version goes from 2 to 3 (ADR-0004).

- The Host draws a row with a link as a button and every other row as before. It follows only the `mtats` scheme: a widget, also a third-party one or one written as a file, cannot make a row that opens a web page or another app.
- The one link there is, `mtats://agent/<id>`, is also an URL type of the app, so that a terminal can print it. A web page can call a URL type too: the link carries an id and nothing else, the app looks that id up in its own fresh list of sessions, and opening one only focuses a terminal tab or attaches to a session. It never stops or types into one. Attaching to a stopped background job starts it again (`claude stop --help`: "resume it later with `claude attach <id>`"), so for a link from outside the app the app asks first.
- An agent of another tool is named by its process, `<pid>-<start>`, both of which must match the live process table. It is only ever focused: no tab is opened for it.
- To show a tab the app sends Apple events to the terminal, so the hardened runtime needs `com.apple.security.automation.apple-events` and the person is asked once for each terminal.
