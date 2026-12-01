#!/usr/bin/env bash
# headersHelper for the thatfixedit.info MCP server in Claude Code.
# Prints {"Authorization": "Bearer <key>"} from a key file, so the key never has to be
# stored in Claude Code's config. Claude Code runs it on every connection and on a 401.
#
#   claude mcp add-json --scope user thatfixedit \
#     '{"type":"http","url":"https://thatfixedit.info/mcp","headersHelper":"~/.claude/skills/thatfixedit/mcp-headers.sh"}'
#
# Key file: $THATFIXEDIT_TOKEN_FILE, else ~/.config/thatfixedit/mcp-token, else ~/.config/thatfixedit/token.
set -euo pipefail

dir="${XDG_CONFIG_HOME:-$HOME/.config}/thatfixedit"
for f in "${THATFIXEDIT_TOKEN_FILE:-}" "$dir/mcp-token" "$dir/token"; do
  if [[ -n $f && -r $f ]]; then
    key=$(tr -d '[:space:]' < "$f")
    if [[ -n $key ]]; then
      jq -cn --arg k "$key" '{Authorization: ("Bearer " + $k)}'
      exit 0
    fi
  fi
done

# No key: send no auth header, so read-only tools still work on a public site.
echo '{}'
echo "thatfixedit mcp-headers.sh: no key file found in $dir" >&2
