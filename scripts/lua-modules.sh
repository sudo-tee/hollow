#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
cd "$SCRIPT_DIR"

{
  find src/lua/hollow -type f -name '*.lua'

  if [[ -d plugins ]]; then
    while IFS= read -r -d '' plugin; do
      for module_root in "$plugin/lua" "$plugin/hollow_plugin"; do
        [[ -d "$module_root" ]] || continue
        find "$module_root" -type f -name '*.lua'
      done
    done < <(find plugins -mindepth 1 -maxdepth 1 -type d -print0)
  fi
} | LC_ALL=C sort
