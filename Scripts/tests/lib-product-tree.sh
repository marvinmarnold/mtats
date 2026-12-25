# SPDX-License-Identifier: MIT
# shellcheck shell=bash
# Sourced by tests. product_tree <lines>: product code of exactly that many lines in the current folder,
# in the 18 files that check-lines.sh wants to see at least 15 of.
product_tree() {
  local i dir
  for i in 1 2 3 4; do
    mkdir -p "Sources/Core$i" "Plugins/W$i"
    for dir in "Sources/Core$i/A.swift" "Sources/Core$i/B.swift" "Plugins/W$i/PluginMain.swift" "Plugins/W$i/Info.plist"; do echo line >"$dir"; done
  done
  echo line >Package.swift
  seq "$(($1 - 17))" >"Sources/Core1/Big file.swift"
}
