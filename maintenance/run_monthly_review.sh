#!/usr/bin/env bash
# Monthly maintenance run of the flow notes: upstream review, re-audit of the projects, issue files, housekeeping.
# Started by cron (see maintenance/README.md); runs Claude Code headless from the workspace that holds flow_notes and
# the projects (the parent folder of flow_notes, or REVIEW_WORKSPACE), so the workspace's shared memory loads.
set -euo pipefail

NOTES="$(cd "$(dirname "$0")/.." && pwd)"
WORKSPACE="${REVIEW_WORKSPACE:-$(dirname "$NOTES")}"
MEMORY_DIR="${REVIEW_MEMORY_DIR:-$HOME/.claude/projects/$(tr '/' '-' <<< "$WORKSPACE")/memory}"
LOGDIR=$NOTES/maintenance/logs
mkdir -p "$LOGDIR"
LOG="$LOGDIR/$(date +%Y-%m-%d_%H%M).log"
exec 9>"$LOGDIR/.lock"
flock -n 9 || { echo "another review is running" >>"$LOG"; exit 0; }

export PATH="$HOME/bin:$HOME/.local/bin:/usr/local/bin:/usr/bin:/bin"
issue() {        # <body>: open a GitHub issue in the flow_notes repository (taken from its git remote)
  ( cd "$NOTES" && gh issue create --title "Monthly review $(date +%Y-%m) failed" --body "$1" ) >>"$LOG" 2>&1 || true
}
# The CLI ships inside the VS Code extension; take the newest installed version.
CLAUDE=$(ls -d "$HOME"/.vscode-server/extensions/anthropic.claude-code-*/resources/native-binary/claude 2>/dev/null \
         | sort -V | tail -1)
if [[ -z "$CLAUDE" ]]; then
  echo "claude CLI not found" >>"$LOG"
  issue "run_monthly_review.sh could not find the Claude Code CLI."
  exit 1
fi

# The local folder's name may differ from the repository's: tell the run where the repository is.
PROMPT="The \`flow_notes\` repository is the folder $NOTES on this machine; every \`flow_notes\` below means that folder.

$(cat "$NOTES/maintenance/monthly_review_prompt.md")"
cd "$WORKSPACE"
nice -n 19 "$CLAUDE" -p "$PROMPT" \
  --permission-mode auto \
  --add-dir "$MEMORY_DIR" \
  --disallowedTools "Bash(rm -rf:*)" "Bash(sudo:*)" "Bash(nix profile:*)" "Bash(pip install:*)" \
                    "Bash(volare:*)" "Bash(ciel:*)" "Bash(apt:*)" \
  >>"$LOG" 2>&1 || {
    echo "claude exited with $?" >>"$LOG"
    issue "The headless run ended with an error; see its log in maintenance/logs/ on the reference installation."
  }
