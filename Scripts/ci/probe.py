#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""What a set of processes costs, from kernel counters (steadier than `ps %cpu`). No third-party modules.

  probe.py record <seconds> <out.csv> <name>=<pid> ...   one row per process per second; root for other users' processes
  probe.py check <window.csv> <seconds> <ms>             CPU ms/s of the one process recorded; fails above <ms>, or
                                                         unless the recording holds all of its <seconds>
  probe.py summary <window.csv> ...                      markdown table: each process in each window
  probe.py compare <off.csv> <off.csv> <window.csv> ...  markdown table: each window minus the two taken without the app

The CSV holds running totals, so a rate is always (last - first) / time and never an average of averages.
"""
import csv, ctypes, os, statistics, sys, time

FIELDS = ["t", "process", "pid", "cpu_ms", "interrupt_wakeups", "idle_wakeups", "footprint_mb", "threads"]


class RUsageV0(ctypes.Structure):
    _fields_ = [("uuid", ctypes.c_uint8 * 16)] + [(f, ctypes.c_uint64) for f in (
        "user_time system_time pkg_idle_wkups interrupt_wkups pageins wired_size resident_size phys_footprint "
        "proc_start_abstime proc_exit_abstime").split()]


class TaskInfo(ctypes.Structure):
    _fields_ = [(f, ctypes.c_uint64) for f in "virtual_size resident_size total_user total_system threads_user threads_system".split()] + [
        (f, ctypes.c_int32) for f in ("policy faults pageins cow_faults messages_sent messages_received syscalls_mach "
                                      "syscalls_unix csw threadnum numrunning priority").split()]


class Timebase(ctypes.Structure):
    _fields_ = [("numer", ctypes.c_uint32), ("denom", ctypes.c_uint32)]


def reader():
    libc, libproc = ctypes.CDLL("/usr/lib/libSystem.dylib"), ctypes.CDLL("/usr/lib/libproc.dylib")
    base = Timebase()
    libc.mach_timebase_info(ctypes.byref(base))
    to_ms = base.numer / base.denom / 1e6

    def read(pid):
        usage = RUsageV0()
        if libproc.proc_pid_rusage(pid, 0, ctypes.byref(usage)) != 0:
            return None
        task, size = TaskInfo(), ctypes.sizeof(TaskInfo)
        if libproc.proc_pidinfo(pid, 4, ctypes.c_uint64(0), ctypes.byref(task), size) != size:  # PROC_PIDTASKINFO
            return None
        return [round((usage.user_time + usage.system_time) * to_ms, 3), usage.interrupt_wkups,
                usage.pkg_idle_wkups, round(usage.phys_footprint / 1048576, 2), task.threadnum]
    return read


def record(seconds, out, processes):
    read = reader()
    with open(out, "w", newline="") as fh:
        rows = csv.writer(fh)
        rows.writerow(FIELDS)
        start = time.monotonic()
        for tick in range(seconds + 1):
            time.sleep(max(0, start + tick - time.monotonic()))
            for name, pid in processes:
                values = read(pid)
                if values is not None:
                    rows.writerow([round(time.monotonic() - start, 3), name, pid] + values)
                elif tick == 0:
                    sys.exit("probe: cannot read %s (pid %d): not running, or not root" % (name, pid))


def load(path):
    """{process: [row, ...]} in file order; numbers as floats."""
    out = {}
    with open(path, newline="") as fh:
        for row in csv.DictReader(fh):
            out.setdefault(row["process"], []).append({k: v if k == "process" else float(v) for k, v in row.items()})
    return out


def rate(rows, field):
    seconds = rows[-1]["t"] - rows[0]["t"]
    return (rows[-1][field] - rows[0][field]) / seconds if seconds > 0 else None


def median_second(rows, field):
    """The middle one of the per-second rates: what a usual second costs, when a few busy ones lift the mean."""
    seconds = [rate([a, b], field) for a, b in zip(rows, rows[1:]) if b["t"] > a["t"]]
    return statistics.median(seconds) if seconds else None


def check(path, seconds, limit):
    """The CPU ms/s of a recording, as text. Exits with a message for anything but a whole one within the limit."""
    try:
        processes = load(path)
        rows = list(processes.values())[0] if len(processes) == 1 else []
        covered = rows[-1]["t"] - rows[0]["t"] if rows else 0
        value = rate(rows, "cpu_ms") if covered > 0 else None
    except (OSError, ValueError, TypeError, KeyError) as error:
        sys.exit("no CPU reading: %s" % error)
    if not rows:
        sys.exit("no CPU reading: the recording holds no one process")
    # A row for each second and one for the start. A loaded machine may read the first one late, which shortens the
    # time covered without cutting anything: half a second of that is let through.
    if len(rows) != seconds + 1 or covered < seconds - 0.5:
        sys.exit("the CPU recording was cut short: %d readings over %.1f s, not %d over %d s" % (
            len(rows), covered, seconds + 1, seconds))
    if not 0 <= value <= limit:
        sys.exit("CPU %.2f ms/s exceeds the budget of %g ms/s" % (value, limit))
    return "%.2f" % value


def title(path):
    return os.path.splitext(os.path.basename(path))[0]


def number(value):
    return "n/a" if value is None else "%.2f" % value


def summary(paths):
    lines = ["| Window | Process | CPU ms/s | median second | interrupt wakeups/s | idle wakeups/s | footprint MB | seconds |",
             "|---|---|---|---|---|---|---|---|"]
    for path in paths:
        processes = load(path)
        longest = max((rows[-1]["t"] for rows in processes.values()), default=0)
        for name, rows in processes.items():
            seconds = "%.0f" % rows[-1]["t"]
            if rows[-1]["t"] < longest - 2:
                seconds += " (went away)"
            lines.append("| %s | %s | %s | %s | %s | %s | %.1f | %s |" % (
                title(path), name, number(rate(rows, "cpu_ms")), number(median_second(rows, "cpu_ms")),
                number(rate(rows, "interrupt_wakeups")), number(rate(rows, "idle_wakeups")), rows[-1]["footprint_mb"], seconds))
    return "\n".join(lines)


def compare(off_paths, paths):
    """CPU ms/s. Two readings without the app, before and after, because a fresh machine is busy with itself."""
    offs = [load(p) for p in off_paths]
    lines = ["| CPU ms/s | %s |" % " | ".join([title(p) for p in off_paths] + ["%s (minus each)" % title(p) for p in paths]),
             "|---|" + "---|" * (len(off_paths) + len(paths))]
    windows = [load(p) for p in paths]
    for name in offs[0]:
        base = [rate(off[name], "cpu_ms") if name in off else None for off in offs]
        cells = [number(b) for b in base]
        for window in windows:
            value = rate(window[name], "cpu_ms") if name in window else None
            cells.append("n/a" if value is None else "%.2f (%s)" % (
                value, ", ".join("n/a" if b is None else "%+.2f" % (value - b) for b in base)))
        lines.append("| %s | %s |" % (name, " | ".join(cells)))
    return "\n".join(lines)


def main(argv):
    if len(argv) >= 4 and argv[0] == "record":
        record(int(argv[1]), argv[2], [(name, int(pid)) for name, pid in (a.rsplit("=", 1) for a in argv[3:])])
    elif len(argv) == 4 and argv[0] == "check":
        print(check(argv[1], int(argv[2]), float(argv[3])))
    elif len(argv) >= 2 and argv[0] == "summary":
        print(summary(argv[1:]))
    elif len(argv) >= 4 and argv[0] == "compare":
        print(compare(argv[1:3], argv[3:]))
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main(sys.argv[1:])
