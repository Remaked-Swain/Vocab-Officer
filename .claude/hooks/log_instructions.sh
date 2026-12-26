#!/usr/bin/env bash
# InstructionsLoaded: record which rule file loaded and why, so the value of
# each rule can be measured instead of assumed. Local only (.git/claude-metrics).
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

input="$(cat)"
root="$(vocab_root)"
dir="$(vocab_shared_dir "$root" claude-metrics)"
mkdir -p "$dir"
# A worktree under .claude/worktrees/ holds the same files, so its paths are
# logged as the repository's own and count together.
jq -r --arg root "$root/" --arg ts "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '
  def relative: ltrimstr($root) | sub("^\\.claude/worktrees/[^/]+/"; "");
  [ $ts,
    (.session_id // "-"),
    ((.file_path // "-") | relative),
    (.load_reason // "-"),
    ((.trigger_file_path // "-") | relative) ] | @tsv' <<< "$input" >> "$dir/instructions.tsv"
