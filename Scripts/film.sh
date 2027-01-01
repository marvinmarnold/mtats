#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Draws the storyboards of Scripts/film/ with FilmTests and joins the frames with ffmpeg.
# Usage: Scripts/film.sh [--skip-build] <out-dir> [storyboard ...]
# Pictures go to <out-dir>/pictures, clips and their contact sheets to <out-dir>/clips. With no storyboard named,
# every one without "later" is drawn. --skip-build uses the test build already there: a change to a storyboard needs no new one.
set -euo pipefail
cd "$(dirname "$0")/.."

skip=()
if [[ "${1:-}" == --skip-build ]]; then skip=(--skip-build); shift; fi
[[ $# -ge 1 ]] || { echo "usage: Scripts/film.sh [--skip-build] <out-dir> [storyboard ...]" >&2; exit 2; }
mkdir -p "$1/pictures" "$1/clips"
out="$(cd "$1" && pwd)"; shift
work="$(mktemp -d "${TMPDIR:-/tmp}/mtats-film.XXXXXX")"
trap 'rm -rf "$work"' EXIT

MTATS_FILM="$work" MTATS_FILM_BOARDS="$(IFS=,; echo "$*")" swift test ${skip[@]+"${skip[@]}"} --filter FilmTests

for picture in "$work"/*.png; do
  [[ -e "$picture" ]] && cp "$picture" "$out/pictures/"
done
for frames in "$work"/*/; do
  [[ -d "$frames" ]] || continue
  name="$(basename "$frames")"
  ffmpeg -v error -y -framerate 30 -i "$frames%04d.png" -an -c:v libx264 -preset slow -crf 18 -pix_fmt yuv420p -movflags +faststart "$out/clips/$name.mp4"
  # One frame of each half second, in a grid.
  ffmpeg -v error -y -i "$out/clips/$name.mp4" -vf "fps=2,scale=480:-1,tile=4x4:padding=8:color=white" -frames:v 1 -update 1 "$out/clips/$name-sheet.png"
  echo "$name: $(ffprobe -v error -select_streams v:0 -show_entries stream=width,height,codec_name,r_frame_rate:format=duration -of csv=p=0 "$out/clips/$name.mp4" | tr '\n' ' ')"
done
ls -l "$out/pictures"
