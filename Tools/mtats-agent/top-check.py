#!/usr/bin/env python3
"""`mtats top` in a pseudo terminal, run for real. See term-check.sh.

A private tmux plays the phone's terminal. The sessions are made up: a `claude` of this script's own answers
`agents --json` and `attach`, and `sleep` processes stand for the sessions' processes.
usage: top-check.py <mtats-agent> <tmux> <scratch folder> [folder for text screens]
"""
import json, os, shlex, subprocess, sys, time

helper, tmux, root = [os.path.abspath(a) for a in sys.argv[1:4]]
screens = os.path.abspath(sys.argv[4]) if len(sys.argv) > 4 else None
run = os.path.join(root, "top-%d" % os.getpid())
home, bin_, state, work, sockets = [os.path.join(run, n) for n in ("home", "bin", "state", "work", "sockets")]
for d in (home, bin_, state, work, sockets):
    os.makedirs(d)
os.chmod(sockets, 0o700)
outer, own = "mtats-top-outer", "default"  # the own one is the usual socket, under TMUX_TMPDIR
results = []

with open(bin_ + "/claude", "w") as f:
    f.write("""#!/bin/sh
case "$1" in
agents) case "$(cat '{run}/mode' 2>/dev/null)" in fail) exit 1 ;; hang) exec sleep 25 ;; esac; cat '{run}/agents.json' ;;
attach) printf '\\033[2J\\033[H FAKE CHAT %s\\n > ' "$2"; read line ;;
esac
""".format(run=run))
os.chmod(bin_ + "/claude", 0o755)
env = {"HOME": home, "PATH": bin_ + ":/usr/bin:/bin", "TERM": "xterm-256color", "LANG": "en_US.UTF-8", "SHELL": "/bin/sh",
       "MTATS_AGENT_DIR": state, "MTATS_TMUX": tmux, "MTATS_TERM_SOCKET": "mtats-top-none", "TMUX_TMPDIR": sockets}


def T(sock, *args):
    return subprocess.run([tmux, "-u", "-L", sock, "-f", "/dev/null", *args], env=env, capture_output=True, text=True).stdout


def screen():
    return T(outer, "capture-pane", "-p", "-t", "o").rstrip("\n").split("\n")


def has(text):
    return lambda: any(text in line for line in screen())


def wait(predicate, seconds=30.0):
    end = time.time() + seconds
    while time.time() < end:
        if predicate():
            return True
        time.sleep(0.05)
    return False


def key(*keys):
    T(outer, "send-keys", "-t", "o", *keys)


def check(name, ok, detail=""):
    results.append(ok)
    print(("PASS " if ok else "FAIL ") + name + (" (" + detail + ")" if detail and not ok else ""), flush=True)


def keep(name):
    if screens:
        with open(os.path.join(screens, name + ".txt"), "w") as f:
            f.write("\n".join(screen()) + "\n")


def start(cols, rows):
    T(outer, "kill-session", "-t", "o")
    try:
        os.unlink(state + "/agents.cache")
    except FileNotFoundError:
        pass
    # The shell stays, to show what the terminal looks like afterwards.
    T(outer, "new-session", "-d", "-s", "o", "-x", str(cols), "-y", str(rows), "/bin/sh")
    T(outer, "set-option", "-g", "status", "off")
    key("-l", "clear; echo BEFORE; %s top; echo ENDED $?; stty -a | grep -o -- '[- ]icanon'" % shlex.quote(helper))
    key("Enter")


def gone():
    return subprocess.run(["pgrep", "-f", helper + " top"], capture_output=True).returncode != 0


processes = []
try:
    names = [("aaaa1111", "checkout-refactor", "background", {"status": "waiting", "waitingFor": "permission prompt"}),
             ("bbbb2222", "api-docs-rewrite", "background", {"status": "busy"}),
             ("cccc3333", "in-a-window", "interactive", {"status": "waiting", "waitingFor": "your answer"}),
             ("dddd4444", "release-notes", "background", {"status": "idle"}),
             ("eeee5555", "in-own-tmux", "interactive", {"status": "busy"})]
    names += [("%08d" % n, "old-session-%d" % n, "background", {"status": "idle"}) for n in range(1, 13)]
    T(own, "new-session", "-d", "-s", "desk", "echo OWN PANE; exec sleep 600")
    listing = []
    for t, (i, name, kind, extra) in enumerate(names):
        if name == "in-own-tmux":
            pid = int(T(own, "list-panes", "-t", "desk", "-F", "#{pane_pid}").strip())
        else:
            processes.append(subprocess.Popen(["sleep", "600"], cwd=work))
            pid = processes[-1].pid
        entry = dict(sessionId=i + "-0000", kind=kind, name=name, cwd=work, startedAt=(time.time() - 7200 + t) * 1000, pid=pid, **extra)
        if kind == "background":
            entry["id"] = i
        listing.append(entry)
    json.dump(listing, open(run + "/agents.json", "w"))

    for cols, rows in ((45, 20), (45, 30), (55, 30), (100, 30), (100, 40)):
        start(cols, rows)
        ok = wait(has("checkout-refactor")) and wait(lambda: not any(".." == w for l in screen()[:4] for w in l.split()))
        s = screen()
        ok = ok and all(len(l) <= cols for l in s) and s[0].endswith("d") and any("q quit" in l for l in s) and any("need you" in l for l in s)
        check("%dx%d: readings, sessions and keys" % (cols, rows), ok, "\n".join(s))
        keep("fixture-%dx%d" % (cols, rows))
        if (cols, rows) in ((45, 30), (100, 30)):
            order = [next(l.split()[0] for l in s if n in l) for n in ("checkout-refactor", "in-a-window", "api-docs", "in-own-tmux")]
            check("waiting first, then working, numbered down the screen", order == ["1", "2", "3", "4"], str(order))
            key("1")
            check("%dx%d: 1 opens its session" % (cols, rows), wait(has("FAKE CHAT aaaa1111")), "\n".join(screen()))
            key("Enter")
            check("leaving it returns", wait(has("q quit")))
            time.sleep(0.5)
            key("Enter")
            check("Enter opens the next that waits", wait(lambda: has("FAKE CHAT")() or has("runs in a window")()), "\n".join(screen()))
            if has("FAKE CHAT")():
                key("Enter")
                wait(has("q quit"))
            key("2")
            check("a plain window gives the line", wait(has("runs in a window on the")), "\n".join(screen()))
            keep("fixture-%dx%d-window" % (cols, rows))
            key("4")
            check("a pane of the own tmux is attached", wait(has("OWN PANE")), "\n".join(screen()))
            T(own, "detach-client", "-s", "desk")
            check("detaching returns", wait(has("q quit")))
        key("q")
        ok = wait(has("ENDED 0")) and wait(has("icanon"))
        s = screen()
        # A program that was opened may have written on the screen before top's; the fake one does.
        check("q restores the screen", ok and ("BEFORE" in s or (cols, rows) in ((45, 30), (100, 30))) and not any("q quit" in l for l in s) and " icanon" in s, "\n".join(s))

    for mode in ("fail", "hang"):
        open(run + "/mode", "w").write(mode)
        start(45, 30)
        ok = wait(has("claude did not answer"), 40) and any("CPU" in l for l in screen())
        check("a claude that %ss: the Mac stays, the line says so" % mode, ok, "\n".join(screen()))
        keep("fixture-claude-" + mode)
        key("q")
        wait(gone)
    os.unlink(run + "/mode")

    start(45, 30)
    wait(has("checkout-refactor"))
    T(outer, "kill-session", "-t", "o")
    check("a closed connection ends it", wait(gone, 5))

    for name, extra in (("a pipe", {}), ("a dumb terminal", {"TERM": "dumb"})):
        out = subprocess.run([helper, "top"], env=dict(env, **extra), capture_output=True, stdin=subprocess.DEVNULL, timeout=30)
        check(name + " gets one plain snapshot", out.returncode == 0 and b"\x1b" not in out.stdout and out.stdout.isascii()
              and b"checkout-refactor" in out.stdout and out.stdout.count(b"old-session") == 12, out.stdout.decode(errors="replace"))
    if screens:
        open(os.path.join(screens, "fixture-plain.txt"), "wb").write(out.stdout)
finally:
    T(outer, "kill-server")
    T(own, "kill-server")
    for p in processes:
        p.kill()

print("%d passed, %d failed" % (sum(results), len(results) - sum(results)))
sys.exit(0 if all(results) else 1)
