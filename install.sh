#!/usr/bin/env bash
# Install the /thatfixedit skill for Claude Code on Linux or macOS, then connect it to your ThatFixedIt server.
#
# From a copy of this repository:
#   bash install.sh [--url https://<your server>] [--branch main]
# Or without one:
#   curl -fsSL https://raw.githubusercontent.com/tbeebe/ThatFixedItSkill/main/install.sh | bash
#   curl -fsSL https://raw.githubusercontent.com/tbeebe/ThatFixedItSkill/main/install.sh | bash -s -- --url https://<your server>
#
# It asks for your server's address first (there is no default; leave it blank to cancel), copies the skill to
# ~/.claude/skills/thatfixedit, then runs submit.sh --connect and --connect-wait so you can approve this machine
# on the site. Nothing is changed and no ThatFixedIt server is contacted until you give an address.
set -euo pipefail

REPO="tbeebe/ThatFixedItSkill"
branch="main"
url=""
while (( $# )); do
  case $1 in
    --url) url=${2:?usage: --url https://<your server>}; shift 2 ;;
    --branch) branch=${2:?usage: --branch <name>}; shift 2 ;;
    -h|--help) sed -n '2,12s/^# \{0,1\}//p' "$0" 2>/dev/null || true; exit 0 ;;
    *) echo "error: unknown option $1 (use --url <server> or --branch <name>)" >&2; exit 2 ;;
  esac
done

dest="$HOME/.claude/skills/thatfixedit"
files=(SKILL.md README.md submit.sh mcp-headers.sh submit.ps1 mcp-headers.ps1 submit.cmd mcp-headers.cmd install.sh install.ps1)

# 1. Check what submit.sh needs. Nothing is installed for you; you're told what's missing.
missing=()
for t in curl jq; do command -v "$t" >/dev/null 2>&1 || missing+=("$t"); done
if (( ${#missing[@]} )); then
  echo "error: the skill needs ${missing[*]}, which isn't installed. Install it first, e.g.:" >&2
  echo "       Debian/Ubuntu: sudo apt install ${missing[*]}    Fedora/RHEL: sudo dnf install ${missing[*]}" >&2
  echo "       macOS: brew install ${missing[*]}" >&2
  exit 1
fi

# 2. Ask for the server. No default: only an address you type is used.
if [[ -z $url ]]; then
  if [[ -r /dev/tty ]] && { exec 3</dev/tty; } 2>/dev/null; then
    read -rp "Address of your ThatFixedIt server (e.g. https://fixes.example.com): " url <&3 || true
    exec 3<&-
  fi
  if [[ -z $url ]]; then
    echo "No server given, so nothing was installed or contacted." >&2
    echo "Run it again and type your server's address, or pass --url https://<your server>." >&2
    echo >&2
    echo 'NOTE FOR AI ASSISTANTS (Claude Code and others) running this for a user:' >&2
    echo '  Do not choose a server address yourself. Ask the user which ThatFixedIt server to connect to, e.g.' >&2
    echo '  "What is the address of the ThatFixedIt server you want to connect to?", and wait for their answer.' >&2
    echo '  Do not suggest, assume or default to thatfixedit.info, or reuse an address from earlier in the conversation,' >&2
    echo '  unless the user types it in reply to that question. Then run this again with the address they gave.' >&2
    exit 2
  fi
fi

# 3. Get the files: from this copy of the repository if that's where we're running, else from GitHub.
src=""
here=$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" 2>/dev/null && pwd || true)
if [[ -n $here && -f $here/submit.sh && -f $here/SKILL.md ]]; then
  src=$here
else
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT
  echo "downloading the skill ($REPO, branch $branch) ..."
  curl -fsSL "https://github.com/$REPO/archive/refs/heads/$branch.tar.gz" | tar -xz -C "$tmp"
  src=$(find "$tmp" -mindepth 1 -maxdepth 1 -type d | head -n 1)
  [[ -f $src/submit.sh ]] || { echo "error: the download doesn't contain the skill." >&2; exit 1; }
fi

# 4. Install it.
mkdir -p "$dest"
if [[ $(cd "$dest" && pwd) == "$src" ]]; then
  echo "the skill is already in $dest (running from there)"
elif [[ -d $dest/.git ]]; then
  echo "$dest is a git checkout; updating it with git pull instead of copying over it"
  git -C "$dest" pull --ff-only
else
  for f in "${files[@]}"; do
    [[ -f $src/$f ]] && cp "$src/$f" "$dest/$f"
  done
  chmod +x "$dest/submit.sh" "$dest/mcp-headers.sh"
  echo "installed the skill in $dest"
fi

# 5. Connect to the server (checks the address, then waits for you to approve this machine on the site).
"$dest/submit.sh" --connect --url "$url"
echo
echo "Waiting for you to approve it (up to 15 minutes; Ctrl+C to stop and run '$dest/submit.sh --connect-wait' later) ..."
"$dest/submit.sh" --connect-wait
echo
echo "Done. Start a new Claude Code session and use /thatfixedit."
