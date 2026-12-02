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

## Install on Windows

Nothing else needs to be installed: no git, bash, curl or jq. Open PowerShell and run:

```powershell
irm https://raw.githubusercontent.com/tbeebe/ThatFixedItSkill/main/install.ps1 | iex
```

This downloads the skill to `%USERPROFILE%\.claude\skills\thatfixedit`. Run it again at any time to update.

Connect it to your account. This prints a link and a code; approve it on the site and the key is saved to
`%USERPROFILE%\.config\thatfixedit\token` (readable only by your Windows account) without being shown or copied:

```powershell
& "$HOME\.claude\skills\thatfixedit\submit.cmd" --connect
```

```powershell
& "$HOME\.claude\skills\thatfixedit\submit.cmd" --connect-wait
```

Or create a key yourself on https://thatfixedit.info/account and save it (the prompt hides what you type):

```powershell
& "$HOME\.claude\skills\thatfixedit\submit.cmd" --save-key
```

Check that it works:

```powershell
& "$HOME\.claude\skills\thatfixedit\submit.cmd" --check
```

`submit.cmd` runs `submit.ps1` for you, so it works even though Windows blocks PowerShell scripts by default.
If your organisation enforces signed scripts through Group Policy, ask your administrator to allow it.

## Install on Linux and macOS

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
- `submit.ps1`: the same for Windows, with the same commands. Needs only the Windows PowerShell 5.1 that comes with
  Windows 10 and 11. It adds `--build` (assemble a draft from files, in place of `jq`) and `--save-key`.
- `submit.cmd`, `mcp-headers.cmd`: run the `.ps1` of the same name without changing the script execution policy.
- `install.ps1`: the Windows installer and updater.

To correct something already submitted, ask Claude to update it (for example `/thatfixedit update fix 136, the SQL was cut short`). The skill updates the existing page instead of posting a duplicate.

## Using the site's MCP server too

thatfixedit.info also runs an MCP server (search, read and submit fixes as tools). To connect Claude Code to it
without storing the key in Claude Code's config, give it its own key and let `mcp-headers.sh` supply the header:

```bash
THATFIXEDIT_TOKEN_FILE=~/.config/thatfixedit/mcp-token ~/.claude/skills/thatfixedit/submit.sh --connect "Claude Code MCP"
```

```bash
THATFIXEDIT_TOKEN_FILE=~/.config/thatfixedit/mcp-token ~/.claude/skills/thatfixedit/submit.sh --connect-wait
```

```bash
claude mcp add-json --scope user thatfixedit '{"type":"http","url":"https://thatfixedit.info/mcp","headersHelper":"~/.claude/skills/thatfixedit/mcp-headers.sh"}'
```

`mcp-headers.sh` needs only bash (no `jq`). It reads `~/.config/thatfixedit/mcp-token` (falling back to the skill's `token`) each time Claude Code
connects. To rotate the key, connect again; to cut it off, revoke "Claude Code MCP" on your Account page.

On Windows, `mcp-headers.cmd` does the same job. In PowerShell:

```powershell
$env:THATFIXEDIT_TOKEN_FILE = "$HOME\.config\thatfixedit\mcp-token"
```

```powershell
& "$HOME\.claude\skills\thatfixedit\submit.cmd" --connect "Claude Code MCP"
```

```powershell
& "$HOME\.claude\skills\thatfixedit\submit.cmd" --connect-wait
```

```powershell
$helper = "$HOME\.claude\skills\thatfixedit\mcp-headers.cmd".Replace('\', '\\'); claude mcp add-json --scope user thatfixedit ('{"type":"http","url":"https://thatfixedit.info/mcp","headersHelper":"' + $helper + '"}').Replace('"', '\"')
```
