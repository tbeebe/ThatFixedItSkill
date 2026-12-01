# ThatFixedIt skill for Claude Code

A Claude Code skill that turns an issue solved in a session into a submission for
[thatfixedit.info](https://thatfixedit.info), reviews it with you, then submits it through the API.

```
/thatfixedit "Print Queue Driver Change in AIX 7.2"
```

## What it does

1. Finds the confirmed fix in the current conversation (it stops if nothing was confirmed to work).
2. Searches the site first. If the fix is already there, it offers to mark it as working for you or add a comment instead of posting a duplicate.
3. Writes a chat (Q&A), script or article entry: a searchable title, a summary, tags, and full file contents rather than the shortened chat preview.
4. Replaces hostnames, IPs, usernames, emails and secrets with fill-in placeholders or reserved example values, and lists every change.
5. Saves the draft to `~/thatfixedit/drafts/` and shows it to you.
6. Submits only after you say yes, then reports the URL, status and any warnings. Retrying an unchanged draft can't create a duplicate.
7. Corrects earlier entries in place when you ask, instead of posting new ones.

Whether a submission is saved as a draft or published is decided by the
"API submissions" setting on your thatfixedit.info Account page.

## Install

```bash
git clone https://github.com/tbeebe/ThatFixedItSkill.git ~/.claude/skills/thatfixedit
```

Connect it to your account. This prints a link and a code; approve it on the site and the key is saved to
`~/.config/thatfixedit/token` (readable only by you) without being shown or copied:

```bash
~/.claude/skills/thatfixedit/submit.sh --connect
```

```bash
~/.claude/skills/thatfixedit/submit.sh --connect-wait
```

Or create a key yourself on https://thatfixedit.info/account and save it:

```bash
mkdir -p ~/.config/thatfixedit && (umask 077; read -rsp "API key: " k; echo "$k" > ~/.config/thatfixedit/token; echo)
```

Check that it works:

```bash
~/.claude/skills/thatfixedit/submit.sh --check
```

## Files

- `SKILL.md`: the instructions Claude follows.
- `submit.sh`: talks to the API. Needs `bash`, `curl` and `jq`. Run it with no arguments for every command, including
  `--search`, `--update`, `--list`, `--messages`, `--worked` and `--comment`.

To correct something already submitted, ask Claude to update it (for example `/thatfixedit update fix 136, the SQL was cut short`). The skill updates the existing page instead of posting a duplicate.
