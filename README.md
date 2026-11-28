# ThatFixedIt skill for Claude Code

A Claude Code skill that turns an issue solved in a session into a submission for
[thatfixedit.info](https://thatfixedit.info), reviews it with you, then submits it through the API.

```
/thatfixedit "Print Queue Driver Change in AIX 7.2"
```

## What it does

1. Finds the confirmed fix in the current conversation (it stops if nothing was confirmed to work).
2. Writes a searchable question-style title, a summary, tags and a condensed Q&A.
3. Replaces hostnames, IPs, usernames, emails and secrets with generic values and lists every change.
4. Saves the draft to `~/thatfixedit/drafts/` and shows it to you.
5. Submits only after you say yes, then reports the URL, status and any warnings from the site.

Whether a submission is saved as a draft or published is decided by the
"API submissions" setting on your thatfixedit.info Account page.

## Install

```bash
git clone https://github.com/tbeebe/ThatFixedItSkill.git ~/.claude/skills/thatfixedit
```

Create an API key at https://thatfixedit.info/account and store it where only you can read it:

```bash
mkdir -p ~/.config/thatfixedit && (umask 077; read -rsp "API key: " k; echo "$k" > ~/.config/thatfixedit/token; echo)
```

Or export `THATFIXEDIT_API_KEY` in your shell profile. Check that it works:

```bash
~/.claude/skills/thatfixedit/submit.sh --check
```

## Files

- `SKILL.md`: the instructions Claude follows.
- `submit.sh`: talks to the API. Needs `bash`, `curl` and `jq`.
  - `--check`: the account, its draft/publish setting and unread messages
  - `<draft.json>`: submit a new fix
  - `--update <id> <draft.json>`: correct an existing fix in place (keeps its status, won't overwrite edits made on the site)
  - `--list [n]`: your most recent fixes with their IDs
  - `--messages [n]`: review decisions and notes from the site's admins

To correct something already submitted, ask Claude to update it (for example `/thatfixedit update fix 136, the SQL was cut short`). The skill updates the existing page instead of posting a duplicate.
