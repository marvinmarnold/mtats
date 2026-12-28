#!/usr/bin/env python3
"""The "Done when" list of mtats term, run for real. See term-check.sh.

A second, private tmux plays the terminal window: it types, clicks, and renders what the person would see.
The sessions are made up (a `claude` of this script's own answers `agents --json` and `attach`), except for
one real Claude Code chat with the cheapest model, when MTATS_CHECK_REAL=1.
usage: term-check.py <mtats-agent> <tmux> <scratch folder> [sample file]
"""
import json, os, shutil, subprocess, sys, time

helper, tmux, root = [os.path.abspath(a) for a in sys.argv[1:4]]
sample = sys.argv[4] if len(sys.argv) > 4 else None
real = os.environ.get("MTATS_CHECK_REAL") == "1"
person = os.environ["HOME"]
run = os.path.join(root, "run-%d" % os.getpid())
home, bin_, state, work = [os.path.join(run, n) for n in ("home", "bin", "state", "work")]
for d in (home + "/.config/mtats", bin_, state, work):
    os.makedirs(d)
dev, outer = "mtats-dev", "mtats-dev-outer"
results, screens = [], []

listing = [dict(id=i, sessionId=i + "-0000", kind="background", name=n, cwd=work, startedAt=t, pid=1, **extra)
           for t, (i, n, extra) in enumerate([("aaaa1111", "checkout", {"status": "busy", "state": "working"}),
                                              ("bbbb2222", "docs", {"status": "idle", "state": "done"}),
                                              ("cccc3333", "api", {"status": "waiting", "state": "blocked"})], 1)]
json.dump(listing, open(run + "/agents.json", "w"))
real_claude = shutil.which("claude")
with open(bin_ + "/claude", "w") as f:
    f.write("""#!/bin/sh
case "$1" in
agents) cat '%s/agents.json' ;;
attach) printf '\\033[2J\\033[H FAKE CHAT %%s\\n\\n > ' "$2"; exec sleep 3600 ;;
*) HOME='%s' exec '%s' --model haiku -n mtats-dev-check ;;
esac
""" % (run, person, real_claude))
os.chmod(bin_ + "/claude", 0o755)

env = {"HOME": home, "PATH": bin_ + ":/usr/bin:/bin", "TERM": "xterm-256color", "LANG": "en_US.UTF-8",
       "SHELL": "/bin/sh", "USER": os.environ.get("USER", ""), "MTATS_AGENT_DIR": state, "MTATS_TMUX": tmux,
       "MTATS_TERM_SOCKET": dev}


def T(sock, *args):
    return subprocess.run([tmux, "-u", "-L", sock, "-f", "/dev/null", *args], env=env, capture_output=True, text=True).stdout


def screen():
    return T(outer, "capture-pane", "-p", "-t", "o").rstrip("\n").split("\n")


def strip(top=False):
    s = screen()
    return s[0] if top else s[-1]


def wait(predicate, seconds=60.0):
    end = time.time() + seconds
    while time.time() < end:
        if predicate():
            return True
        time.sleep(0.004)
    return False


def has(text):
    return lambda: any(text in line for line in screen())


def key(*keys):
    T(outer, "send-keys", "-t", "o", *keys)


def click(text, top=False):
    line = strip(top)
    column = line.index(text) + 2
    row = 1 if top else len(screen())
    for end in "Mm":
        key("-l", "\x1b[<0;%d;%d%s" % (column, row, end))


def timed(action, predicate):
    start = time.time()
    action()
    ok = wait(predicate)
    return ok, (time.time() - start) * 1000


def check(name, ok, detail=""):
    results.append((ok, name, detail))
    print(("PASS " if ok else "FAIL ") + name + (" (" + detail + ")" if detail else ""), flush=True)


def keep(title):
    screens.append((title, screen()))


def open_window(cols, rows):
    T(outer, "kill-session", "-t", "o")
    T(outer, "new-session", "-d", "-s", "o", "-x", str(cols), "-y", str(rows), helper, "term")
    T(outer, "set-option", "-g", "status", "off")


def number_of(name):
    return next(str(i["number"]) for i in json.load(open(state + "/term.json"))["items"] if i["name"] == name)


def shows(job):
    return has("FAKE CHAT " + job)


try:
    T(dev, "kill-server")
    installed = subprocess.run([helper, "setup", "--yes"], env=env, capture_output=True, text=True)
    copy = os.path.join(os.path.dirname(state), "bin", "mtats-agent")
    started = subprocess.run([copy, "setup"], env=env, capture_output=True, text=True) if installed.returncode == 0 and os.path.exists(copy) else None
    check("the copy setup installs starts", started is not None and started.returncode == 0,
          (started or installed).stderr[:200])
    open_window(80, 20)
    check("strip drawn, three sessions, one waits",
          wait(lambda: all(w in strip() for w in ("checkout", "docs", "api", "!", "+ new"))), strip())
    keep("80 columns: first start")

    ok, ms = timed(lambda: click("checkout"), shows("aaaa1111"))
    check("a click opens a background session with claude attach", ok, "%d ms, first time" % ms)
    wait(lambda: False, 0.5)  # two clicks closer together are a double-click to tmux
    click("docs")
    check("a second background session opens", wait(shows("bbbb2222"), 10), strip())
    wait(lambda: False, 0.5)
    ok, ms = timed(lambda: click("checkout"), shows("aaaa1111"))
    check("a click switches in under 100 ms", ok and ms < 100, "%d ms" % ms)
    two = number_of("docs")
    wait(lambda: False, 1.2)
    ok, ms = timed(lambda: key("M-" + two), shows("bbbb2222"))
    check("Option+%s switches in under 100 ms" % two, ok and ms < 100, "%d ms" % ms)
    ok, ms = timed(lambda: key("M-a"), shows("cccc3333"))
    check("Option+A lands on the waiting one", ok, "%d ms, first time" % ms)
    wait(lambda: False, 3)
    jobs = T(dev, "list-windows", "-F", "#{@job}").split()
    listed = [i["name"] for i in json.load(open(state + "/term.json"))["items"]]
    check("no session is opened or listed twice",
          len(jobs) == len(set(jobs)) and all(listed.count(n) == 1 for n in ("checkout", "docs", "api"))
          and strip().count("docs") == 1, "windows %s; strip %s" % (" ".join(jobs), strip().strip()))
    keep("80 columns: on the one that needs you")

    key("M-s")
    check("Option+S lists all with state and folder", wait(has("needs you  work  claude")))
    key("-l", "docs")
    key("Enter")
    check("typing filters the list and Enter goes", wait(shows("bbbb2222")))

    T(dev, "kill-window", "-t", "mtats:" + T(dev, "display-message", "-p", "#{window_index}").strip())
    check("a window that ends goes back to the previous one", wait(shows("cccc3333")))

    before = T(dev, "list-windows", "-F", "#{window_id} #{window_name} #{pane_pid}")
    order = [w for w in ("checkout", "docs", "api") if w in strip()]
    T(outer, "kill-session", "-t", "o")
    time.sleep(0.5)
    open_window(200, 24)
    ok = wait(shows("cccc3333")) and T(dev, "list-windows", "-F", "#{window_id} #{window_name} #{pane_pid}") == before
    check("window killed and reopened with nothing lost", ok)
    check("200 columns, in words and in start order",
          wait(lambda: "needs you" in strip()) and [w for w in ("checkout", "docs", "api") if w in strip()] == order
          and strip().index("checkout") < strip().index("docs") < strip().index("api"), strip().rstrip())
    keep("200 columns: reopened")

    with open(home + "/.config/mtats/agent.json", "w") as f:
        json.dump({"term": {"position": "top"}}, f)
    open_window(80, 20)
    check("top position", wait(lambda: "checkout" in strip(top=True)) and "+ new" not in screen()[-1], strip(top=True))

    if real:
        folder = os.environ["MTATS_CHECK_FOLDER"]  # one that Claude Code already trusts
        os.unlink(home + "/.config/mtats/agent.json")
        open_window(120, 36)
        wait(has("checkout"))
        key("M-n")
        wait(has("which tool"))
        key("-l", "claude")
        key("Enter")
        wait(has("Folder?"))
        key("-l", folder)
        key("Enter")
        drawn = wait(lambda: any(l.startswith("─") for l in screen()) and any("❯" in l for l in screen()), 30)
        time.sleep(2)
        key("-l", "Answer with the single word: pineapple")
        time.sleep(1)
        key("Enter")
        answered = wait(lambda: any(l.strip().lstrip("⏺● ").lower().startswith("pineapple") for l in screen()), 60)
        time.sleep(3)
        check("Claude Code's real chat screen under the strip", drawn and answered and "+ new" in strip(), strip().rstrip())
        keep("120 columns: the real Claude Code chat (haiku)")
        key("C-d")
        time.sleep(0.5)
        key("C-d")
finally:
    T(dev, "kill-server")
    T(outer, "kill-server")

failed = sum(not ok for ok, _, _ in results)
print("%d passed, %d failed" % (len(results) - failed, failed))
if sample:
    with open(sample, "w") as f:
        f.write("mtats term, term-check.sh, %s, load average %.0f\n\n" % (time.strftime("%Y-%m-%d %H:%M"), os.getloadavg()[0]))
        for ok, name, detail in results:
            f.write("%s %s%s\n" % ("PASS" if ok else "FAIL", name, " (%s)" % detail if detail else ""))
        f.write("%d passed, %d failed\n" % (len(results) - failed, failed))
        for title, lines in screens:
            f.write("\n--- %s ---\n%s\n" % (title, "\n".join(l.rstrip() for l in lines)))
sys.exit(1 if failed else 0)
