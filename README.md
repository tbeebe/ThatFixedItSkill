# ThatFixedIt skill for Claude Code

A Claude Code skill that turns an issue solved in a session into a submission for a ThatFixedIt server
(your own install, or the public one at [thatfixedit.info](https://thatfixedit.info)), reviews it with you,
then submits it through the API.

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
"API submissions" setting on your Account page on the server.

## Install

The installer asks for your ThatFixedIt server's address first. There is no default, and leaving it blank cancels.
It then copies the skill to `~/.claude/skills/thatfixedit` and connects it to your account: it prints a link and a
code, you approve them on the site, and the key is saved without being shown or copied. Nothing is installed and
no server is contacted until you give an address.

### Linux and macOS

Needs `bash`, `curl` and `jq`; the installer tells you if one is missing.

```bash
curl -fsSL https://raw.githubusercontent.com/tbeebe/ThatFixedItSkill/main/install.sh | bash
```

Or from a copy of this repository: `bash install.sh`. Add `--url https://fixes.example.com` to skip the question.

### Windows

Needs only the PowerShell built into Windows: no git, jq or bash. In PowerShell:

```powershell
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/tbeebe/ThatFixedItSkill/main/install.ps1)))
```

Or from a copy of this repository: `powershell -NoProfile -ExecutionPolicy Bypass -File install.ps1`. Add
`-Url https://fixes.example.com` to skip the question.

On Windows the skill uses `submit.ps1` and `mcp-headers.ps1`, the PowerShell versions of the `.sh` scripts. They take
the same arguments and share the same settings and keys.

### By hand

```bash
git clone https://github.com/tbeebe/ThatFixedItSkill.git ~/.claude/skills/thatfixedit
~/.claude/skills/thatfixedit/submit.sh --connect --url https://fixes.example.com
~/.claude/skills/thatfixedit/submit.sh --connect-wait
```

On Windows, run `submit.ps1` the same way:
`powershell -NoProfile -ExecutionPolicy Bypass -File "$HOME\.claude\skills\thatfixedit\submit.ps1" --connect --url https://fixes.example.com`,
then the same with `--connect-wait`.

Connecting saves the key to `~/.config/thatfixedit/token-fixes.example.com` (readable only by you) and makes that
server this machine's default, so later commands don't need `--url`. If you skip connecting, the first
`/thatfixedit` asks for your server's address before doing anything else.

To use a key you created yourself on `https://fixes.example.com/account`, save it to that file and run
`submit.sh --site https://fixes.example.com` (or `submit.ps1 --site ...`). On Linux/macOS:

```bash
mkdir -p ~/.config/thatfixedit && (umask 077; read -rsp "API key: " k; echo "$k" > ~/.config/thatfixedit/token-fixes.example.com; echo)
```

Check that it works with `submit.sh --check` (or `submit.ps1 --check`).

### Choosing the server

- `submit.sh --site` shows which server is used, where that setting came from, and whether there's a key for it.
  `submit.sh --site <url>` switches the default.
- The server is picked in this order: `--url <url>` on the command, then the `THATFIXEDIT_URL` environment variable,
  then the saved default in `~/.config/thatfixedit/url`. If none of those is set, every command stops without
  contacting anything. The skill never connects to thatfixedit.info unless you give that address yourself.
- Each server has its own key file (`token-<host>`), so you can use several servers and a key is only ever sent to
  the server that issued it.
- Servers must use `https://`. `http://localhost`, `127.0.0.1` and `[::1]` are allowed for a server on the same
  machine. Any other plain-http server is refused unless you set `THATFIXEDIT_ALLOW_HTTP=1`, because the key would
  cross the network unencrypted. Put the server behind HTTPS instead if you can.

## Files

- `SKILL.md`: the instructions Claude follows.
- `submit.sh` (Linux/macOS: bash, curl, jq) and `submit.ps1` (Windows: built-in PowerShell): talk to the API. Run either
  with no arguments for every command, including `--search`, `--update`, `--list`, `--messages`, `--worked` and `--comment`.
- `mcp-headers.sh` / `mcp-headers.ps1`: give Claude Code the key for the server's MCP endpoint (see below).
- `install.sh` / `install.ps1`: the installers.

To correct something already submitted, ask Claude to update it (for example `/thatfixedit update fix 136, the SQL was cut short`). The skill updates the existing page instead of posting a duplicate.

## Using the server's MCP server too

ThatFixedIt servers also run an MCP server (search, read and submit fixes as tools). To connect Claude Code to it
without storing the key in Claude Code's config, give it its own key and let `mcp-headers.sh` supply the header.
Replace `fixes.example.com` with your server throughout:

```bash
THATFIXEDIT_TOKEN_FILE=~/.config/thatfixedit/mcp-token-fixes.example.com ~/.claude/skills/thatfixedit/submit.sh --connect --url https://fixes.example.com "Claude Code MCP"
```

```bash
THATFIXEDIT_TOKEN_FILE=~/.config/thatfixedit/mcp-token-fixes.example.com ~/.claude/skills/thatfixedit/submit.sh --connect-wait
```

```bash
claude mcp add-json --scope user thatfixedit '{"type":"http","url":"https://fixes.example.com/mcp","headersHelper":"~/.claude/skills/thatfixedit/mcp-headers.sh"}'
```

On Windows, in PowerShell, set the key file and connect with `submit.ps1`, then use the PowerShell helper with its full path:

```powershell
$env:THATFIXEDIT_TOKEN_FILE = "$HOME\.config\thatfixedit\mcp-token-fixes.example.com"
powershell -NoProfile -ExecutionPolicy Bypass -File "$HOME\.claude\skills\thatfixedit\submit.ps1" --connect --url https://fixes.example.com "Claude Code MCP"
powershell -NoProfile -ExecutionPolicy Bypass -File "$HOME\.claude\skills\thatfixedit\submit.ps1" --connect-wait
Remove-Item Env:THATFIXEDIT_TOKEN_FILE
```


```powershell
claude mcp add-json --scope user thatfixedit '{"type":"http","url":"https://fixes.example.com/mcp","headersHelper":"powershell -NoProfile -ExecutionPolicy Bypass -File C:/Users/<you>/.claude/skills/thatfixedit/mcp-headers.ps1"}'
```

`mcp-headers.sh` needs only bash (no `jq`); `mcp-headers.ps1` only PowerShell. Each time Claude Code connects, it works out the server (from the MCP
URL if Claude Code passes it, else the skill's saved default) and reads `mcp-token-<host>`, falling back to the
skill's `token-<host>`. To rotate the key, connect again; to cut it off, revoke "Claude Code MCP" on your Account page.
