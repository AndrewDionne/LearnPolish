#!/usr/bin/env bash
# Fail OPEN to running research if the exact synchronize range cannot be
# established. No model check is waived based on an unavailable git diff.
set -euo pipefail
before="${BEFORE_SHA:-}"
head="${HEAD_SHA:-}"
run=true
if [[ "${EVENT_NAME:-}" == pull_request &&
      "${EVENT_ACTION:-}" == synchronize &&
      "$before" =~ ^[0-9a-f]{40}$ && "$head" =~ ^[0-9a-f]{40}$ &&
      "$#" -gt 0 ]] &&
      git cat-file -e "${before}^{commit}" 2>/dev/null &&
      git cat-file -e "${head}^{commit}" 2>/dev/null; then
  specs=()
  for path in "$@"; do specs+=(":(glob)$path"); done
  if git diff --quiet "$before" "$head" -- "${specs[@]}"; then
    run=false
  fi
fi
printf 'run=%s\n' "$run"
if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
  printf 'run=%s\n' "$run" >> "$GITHUB_OUTPUT"
fi
