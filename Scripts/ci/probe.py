#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""What a set of processes costs, from kernel counters (steadier than `ps %cpu`). No third-party modules.

  probe.py record <seconds> <out.csv> <name>=<pid> ...   one row per process per second; root for other users' processes
  probe.py summary <window.csv> ...                      markdown table: each process in each window
  probe.py minus <base.csv> <window.csv>                 markdown table: window minus base, per process

The CSV holds running totals, so a rate is always (last - first) / time and never an average of averages.
"""
import csv, ctypes, os, sys, time

FIELDS = ["t", "process", "pid", "cpu_ms", "interrupt_wakeups", "idle_wakeups", "footprint_mb"]


class RUsageV0(ctypes.Structure):
    _fields_ = [("uuid", ctypes.c_uint8 * 16)] + [(f, ctypes.c_uint64) for f in (
        "user_time system_time pkg_idle_wkups interrupt_wkups pageins wired_size resident_size phys_footprint "
        "proc_start_abstime proc_exit_abstime").split()]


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
        return [round((usage.user_time + usage.system_time) * to_ms, 3), usage.interrupt_wkups,
                usage.pkg_idle_wkups, round(usage.phys_footprint / 1048576, 2)]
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


def thirds(rows, field):
    """The rate in each third of the window: how steady the figure is."""
    n = len(rows) - 1
    cuts = [rows[i * n // 3] for i in range(4)]
    return [rate([a, b], field) for a, b in zip(cuts, cuts[1:]) if b["t"] > a["t"]]


def title(path):
    return os.path.splitext(os.path.basename(path))[0]


def number(value):
    return "n/a" if value is None else "%.2f" % value


def summary(paths):
    lines = ["| Window | Process | CPU ms/s | lowest and highest third | interrupt wakeups/s | idle wakeups/s | footprint MB | seconds |",
             "|---|---|---|---|---|---|---|---|"]
    for path in paths:
        processes = load(path)
        longest = max((rows[-1]["t"] for rows in processes.values()), default=0)
        for name, rows in processes.items():
            parts = thirds(rows, "cpu_ms")
            spread = "%.2f to %.2f" % (min(parts), max(parts)) if parts else "n/a"
            seconds = "%.0f" % rows[-1]["t"]
            if rows[-1]["t"] < longest - 2:
                seconds += " (went away)"
            lines.append("| %s | %s | %s | %s | %s | %s | %.1f | %s |" % (
                title(path), name, number(rate(rows, "cpu_ms")), spread, number(rate(rows, "interrupt_wakeups")),
                number(rate(rows, "idle_wakeups")), rows[-1]["footprint_mb"], seconds))
    return "\n".join(lines)


def minus(base_path, path):
    base, window = load(base_path), load(path)
    lines = ["| %s minus %s | CPU ms/s | interrupt wakeups/s |" % (title(path), title(base_path)), "|---|---|---|"]
    for name, rows in window.items():
        if name not in base:
            continue
        cells = []
        for field in ("cpu_ms", "interrupt_wakeups"):
            a, b = rate(base[name], field), rate(rows, field)
            cells.append("n/a" if a is None or b is None else "%+.2f" % (b - a))
        lines.append("| %s | %s |" % (name, " | ".join(cells)))
    return "\n".join(lines)


def main(argv):
    if len(argv) >= 4 and argv[0] == "record":
        record(int(argv[1]), argv[2], [(name, int(pid)) for name, pid in (a.rsplit("=", 1) for a in argv[3:])])
    elif len(argv) >= 2 and argv[0] == "summary":
        print(summary(argv[1:]))
    elif len(argv) == 3 and argv[0] == "minus":
        print(minus(argv[1], argv[2]))
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main(sys.argv[1:])
