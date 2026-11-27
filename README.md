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
- `submit.sh`: checks the key (`--check`) or submits a reviewed draft file. Needs `bash`, `curl` and `jq`.
