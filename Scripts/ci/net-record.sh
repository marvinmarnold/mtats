#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Usage: net-record.sh <samples> <out.csv>
# The system's per-process network counters, one sample a second until the number is reached: nettop. A process that
# has had a connection keeps its line after the connection has closed, so a short one cannot fall between two
# samples. Run it to its end: what it has not yet written is lost when it is killed. Judged by probe-check.py.
exec nettop -P -L "$1" -x -n -s 1 -J bytes_in,bytes_out >"$2"
