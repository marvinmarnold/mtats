#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Judges one recording of probe-app.sh. It reads files only, so it runs anywhere.

  probe-check.py <with-app.csv> <facts.txt> <budgets.md> [<after-quit.csv>]
  probe-check.py --quiet <facts.txt> <net.csv>

The recording of connections, net.csv of net-record.sh, is read from beside the facts file. --quiet judges that
recording alone, for lookup-quiet.sh's ten minutes.

Prints a markdown table of what was measured, then one FAIL line for each rule that is broken, and ends 1 if there
is one. What is only recorded (CPU, footprint, threads, the system's processes) is never a reason to fail, and is
also added to the facts file as "result <name> <value>" lines. Missing input is a failure, never a pass.
"""
import os, re, sys

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import probe  # noqa: E402  (the recorder: its CSV is read the way it writes it)

APP = "mtats"
WIDGETS = ("AgentsWidget", "BatteryWidget", "CPUWidget", "CheckupWidget", "DiskWidget", "GPUWidget", "NetworkWidget", "RAMWidget")
NETWORK = ("IPv4", "IPv6", "NPOLICY", "CHAN")  # what app.sh's network_lines keeps
MENU_BAR = ("MenuBarAgent", "ControlCenter")  # macOS 27, then macOS 26
TICK_SHARE = 0.8
LOOKS = 7  # listings during the window, besides the one at its end
QUIET_SECONDS = 600
QUIET_INTERVAL = 2  # seconds between samples with no stored speed
WAITS = {"launch_items_ms": "ms from process start to menu bar items",
         "first_cpu_figure_ms": "ms from process start to the first CPU figure",
         "panel_open_ms": "ms from click to panel with content"}


class Unusable(Exception):
    pass


def read_facts(path):
    """{key: [the rest of each line that starts with key]}"""
    facts = {}
    with open(path) as fh:
        for line in fh:
            key, _, value = line.rstrip("\n").partition(" ")
            facts.setdefault(key, []).append(value)
    return facts


def one(facts, key):
    values = facts.get(key, [])
    if len(values) != 1 or not values[0]:
        raise Unusable("the facts file must say %s once" % key)
    return values[0]


def whole(facts, key):
    value = one(facts, key)
    if not value.isdigit() or int(value) < 1:
        raise Unusable("%s in the facts file must be a whole number above 0, not %s" % (key, value))
    return int(value)


def ceiling(path, interval):
    """The ceiling for the speed of the recording; without a line for 2 s, the one for 1 s."""
    with open(path) as fh:
        text = fh.read()

    def find(head):
        found = re.findall(r"^%s: (\d+(?:\.\d+)?) interrupt wakeups a second\b" % head, text, re.M)
        if len(found) > 1:
            raise Unusable("%s has more than one line '%s: ...'" % (os.path.basename(path), head))
        return float(found[0]) if found else None

    value = find("CI ceiling at 2 s") if interval == 2 else None
    if value is None:
        value = find("CI ceiling")
    if value is None:
        raise Unusable("%s has no line 'CI ceiling: <n> interrupt wakeups a second'" % os.path.basename(path))
    return value


def app_rows(csv_path, pid, seconds):
    rows = probe.load(csv_path).get(APP, [])
    if len(rows) < 0.9 * seconds or rows[-1]["t"] - rows[0]["t"] < seconds - 2:
        covered = rows[-1]["t"] - rows[0]["t"] if rows else 0
        raise Unusable("the recording holds %d readings of the app over %.0f s, not the whole window of %d s"
                       % (len(rows), covered, seconds))
    if {int(r["pid"]) for r in rows} != {pid}:
        raise Unusable("the recording is not of the app's process %d" % pid)
    return rows


def ticks(seen, expected):
    """The rule about ticks."""
    if seen < TICK_SHARE * expected:
        return "the app did not sample: %.0f ticks seen, under %d%% of the %.0f expected" % (seen, TICK_SHARE * 100, expected)
    return None


def cpu(path, names):
    """CPU ms/s of the first of these processes that the file holds, or None."""
    if path is None or not os.path.exists(path):
        return None
    processes = probe.load(path)
    for name in names:
        if name in processes:
            return probe.rate(processes[name], "cpu_ms")
    return None


def connections(path, facts):
    """The failures that the recording of connections gives. nettop has a line for a process only once it has had one."""
    seconds, pid, helper = (whole(facts, k) for k in ("record_seconds", "pid", "helper_pid"))
    with open(path) as fh:
        text = fh.read()
    samples = len(re.findall(r"^,bytes_in,bytes_out,$", text, re.M))

    def lines(process):
        return re.findall(r"^[^,\n]*\.%d,.*$" % process, text, re.M)

    failures = []
    if samples < 0.9 * seconds:
        failures.append("the recording of connections holds %d samples, not the %d of the whole window" % (samples, seconds))
    if not lines(helper):
        failures.append("the recording of connections does not show the helper's request, so it says nothing of the app")
    if lines(pid):
        failures.append("the app made a connection: %s" % lines(pid)[-1])
    return failures


def quiet(facts_path, net_path):
    facts = read_facts(facts_path)
    alive = whole(facts, "alive_seconds")
    if alive < QUIET_SECONDS:
        raise Unusable("the app was watched for %d s, not %d" % (alive, QUIET_SECONDS))
    if whole(facts, "record_seconds") < alive:
        raise Unusable("the recording is shorter than the time the app was watched")
    table = [("version", one(facts, "version")), ("seconds watched, the lookup on and no panel opened", str(alive))]
    failures = connections(net_path, facts)  # first: it is what the job is about
    counted = facts.get("ticks_reported", [])
    if len(counted) != 1 or not counted[0].isdigit():
        failures.append("the recording holds no tick count of the app")
    else:
        table.append(("ticks seen / expected", "%s / %d" % (counted[0], alive / QUIET_INTERVAL)))
        failures += [problem for problem in [ticks(int(counted[0]), alive / QUIET_INTERVAL)] if problem]
    if not any("/NetworkWidget.bundle/" in loaded for loaded in facts.get("bundle", [])):
        failures.append("Network's widget was not loaded")
    return table, [], failures


def check(csv_path, facts_path, budgets_path, after_path=None):
    """(rows of the table, results to record, failures)"""
    table, results, failures = [], [], []
    facts = read_facts(facts_path)
    interval, timers, seconds, pid = (whole(facts, k) for k in ("interval", "timers", "window_seconds", "pid"))
    if seconds < 60:
        raise Unusable("the window is %d s, not the 60 s a reading takes" % seconds)
    app = one(facts, "app")
    for key in ("version", "image", "layout"):
        table.append((key, one(facts, key)))
    table.append(("seconds between samples", str(interval)))

    def record(label, name, value):
        table.append((label, probe.number(value)))
        results.append((name, probe.number(value)))

    rows = app_rows(csv_path, pid, seconds)
    wakeups = probe.rate(rows, "interrupt_wakeups")
    record("interrupt wakeups a second", "interrupt_wakeups_per_s", wakeups)
    try:
        limit = ceiling(budgets_path, interval)
    except Unusable as problem:
        failures.append(str(problem))
    else:
        table.append(("ceiling", "%g" % limit))
        if wakeups > limit:
            failures.append("%.2f interrupt wakeups a second, above the ceiling of %g" % (wakeups, limit))

    source = one(facts, "ticks_from")
    if source != "app":
        raise Unusable("ticks_from in the facts file is app, not %s" % source)
    expected = timers * seconds / interval
    counted = facts.get("ticks_reported", [])
    # Not Unusable: the other figures of a build that prints no count are still worth recording.
    if len(counted) != 1 or not counted[0].isdigit():
        table.append(("ticks seen / expected", "none / %.0f" % expected))
        failures.append("the recording holds no tick count of the app")
    else:
        table.append(("ticks seen / expected", "%s / %.0f (from %s)" % (counted[0], expected, source)))
        problem = ticks(int(counted[0]), expected)
        if problem:
            failures.append(problem)

    shown = [v for v in facts.get("instrument", []) if v in NETWORK]
    table.append(("instrument saw, of a process that made a request", ", ".join(shown) or "nothing"))
    if not shown:
        failures.append("the instrument is blind: the listing of a process that made a request showed none of %s"
                        % ", ".join(NETWORK))
    looks = [re.match(r"(\S+) files (\d+)$", v) for v in facts.get("look", [])]
    good = [m.group(1) for m in looks if m and int(m.group(2)) > 0]
    if len(good) != len(looks) or "end" not in good or len(good) < LOOKS + 1:
        failures.append("the app was not listed throughout: %d of %d listings saw it, and %d with one at the end are needed"
                        % (len(good), len(looks), LOOKS + 1))
    network = facts.get("network", [])
    table.append(("network lines in %d listings" % len(looks), "; ".join(sorted(set(network))) or "none"))
    if network:
        failures.append("the app opened the network: %s" % "; ".join(sorted(set(network))))
    recorded = connections(os.path.join(os.path.dirname(os.path.abspath(facts_path)), "net.csv"), facts)
    table.append(("recording of connections", "the helper seen, none of the app" if not recorded else "see below"))
    failures += recorded

    loaded = sorted(facts.get("bundle", []))
    wanted = sorted("%s/Contents/Resources/Plugins/%s.bundle/Contents/MacOS/%s" % (app, w, w) for w in WIDGETS)
    inside = app + "/Contents/Resources/Plugins/"
    names = [os.path.basename(p) if p.startswith(inside) else p for p in loaded]
    table.append(("loaded plugin bundles", ", ".join(names) or "none"))
    if loaded != wanted:
        failures.append("the loaded bundles are not exactly %s from inside the app, but: %s"
                        % (", ".join(WIDGETS), ", ".join(names) or "none"))
    table.append(("menu bar items", one(facts, "menubar_items")))

    record("CPU ms a second", "cpu_ms_per_s", probe.rate(rows, "cpu_ms"))
    record("footprint MB", "footprint_mb", rows[-1]["footprint_mb"])
    record("threads", "threads", rows[-1].get("threads"))
    record("WindowServer CPU ms/s, with the app", "windowserver_with_app", cpu(csv_path, ("WindowServer",)))
    record("WindowServer CPU ms/s, after quit", "windowserver_after_quit", cpu(after_path, ("WindowServer",)))
    record("menu bar process CPU ms/s, with the app", "menubar_process_with_app", cpu(csv_path, MENU_BAR))
    record("menu bar process CPU ms/s, after quit", "menubar_process_after_quit", cpu(after_path, MENU_BAR))
    # What times.swift saw: recorded, never judged.
    for line in facts.get("time", []):
        name, _, value = line.partition(" ")
        table.append((WAITS.get(name, name), value))
        results.append((name, value))
    for line in facts.get("untimed", []):
        name, _, why = line.partition(" ")
        table.append((WAITS.get(name, name), "not measured: " + why))
    return table, results, failures


def main(argv):
    alone = argv[:1] == ["--quiet"]
    argv = argv[1:] if alone else argv
    if len(argv) not in ((2,) if alone else (3, 4)):
        sys.exit(__doc__)
    try:
        table, results, failures = (quiet if alone else check)(*argv)
    except (Unusable, OSError, ValueError, KeyError, TypeError) as problem:
        print("FAIL: %s" % problem)
        return 1
    print("| Measured | |\n|---|---|")
    for label, value in table:
        print("| %s | %s |" % (label, value))
    print("")
    for failure in failures:
        print("FAIL: %s" % failure)
    if not failures:
        print("PASS")
    with open(argv[0 if alone else 1], "a") as fh:
        for name, value in results:
            fh.write("result %s %s\n" % (name, value))
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
