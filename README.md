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

> **AI assistants installing this for someone:** ask the user for the address of their ThatFixedIt server and wait
> for the answer before running the installer or `--connect`. Never pick one yourself: don't suggest, assume or
> default to thatfixedit.info, and don't reuse an address from earlier in the conversation unless the user confirms it
> in reply. Then pass their answer with `-Url` (Windows) or `--url` (Linux/macOS).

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

Needs only what comes with Windows: no git, bash, curl or jq. In PowerShell:

```powershell
irm https://raw.githubusercontent.com/tbeebe/ThatFixedItSkill/main/install.ps1 | iex
```

To skip the question, pass the address (this form also takes `-Branch <name>`):

```powershell
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/tbeebe/ThatFixedItSkill/main/install.ps1))) -Url https://fixes.example.com
```

Run it again at any time to update. On Windows the skill uses `submit.ps1` and `mcp-headers.ps1`, the PowerShell
versions of the `.sh` scripts, through `submit.cmd` and `mcp-headers.cmd`, which work whatever the script execution
policy is. They take the same arguments and share the same settings and keys. If your organisation enforces signed
scripts through Group Policy, ask your administrator to allow them.

### By hand

```bash
git clone https://github.com/tbeebe/ThatFixedItSkill.git ~/.claude/skills/thatfixedit
~/.claude/skills/thatfixedit/submit.sh --connect --url https://fixes.example.com
~/.claude/skills/thatfixedit/submit.sh --connect-wait
```

On Windows, run `& "$HOME\.claude\skills\thatfixedit\submit.cmd" --connect --url https://fixes.example.com`, then the
same with `--connect-wait`.

Connecting saves the key to `~/.config/thatfixedit/token-fixes.example.com` (readable only by you) and makes that
server this machine's default, so later commands don't need `--url`. If you skip connecting, the first
`/thatfixedit` asks for your server's address before doing anything else.

To use a key you created yourself on `https://fixes.example.com/account`, save it to that file and run
`submit.sh --site https://fixes.example.com`. On Windows, `submit.cmd --save-key --url https://fixes.example.com` asks
for the key with a hidden prompt and does both. On Linux/macOS:

```bash
mkdir -p ~/.config/thatfixedit && (umask 077; read -rsp "API key: " k; echo "$k" > ~/.config/thatfixedit/token-fixes.example.com; echo)
```

Check that it works with `submit.sh --check` (or `submit.cmd --check`).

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
- `submit.sh`: talks to the API. Needs `bash`, `curl` and `jq`. Run it with no arguments for every command, including
  `--search`, `--update`, `--list`, `--messages`, `--worked` and `--comment`.
- `submit.ps1`: the same for Windows, with the same commands and settings. Needs only the Windows PowerShell 5.1 that
  comes with Windows 10 and 11. It adds `--build` (assemble a draft from files, in place of `jq`) and `--save-key`.
- `submit.cmd`, `mcp-headers.cmd`: run the `.ps1` of the same name without changing the script execution policy.
- `mcp-headers.sh` / `mcp-headers.ps1`: give Claude Code the key for the server's MCP endpoint (see below).
- `install.sh` / `install.ps1`: the installers for Linux/macOS and Windows.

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

`mcp-headers.sh` needs only bash (no `jq`). Each time Claude Code connects, it works out the server (from the MCP
URL if Claude Code passes it, else the skill's saved default) and reads `mcp-token-<host>`, falling back to the
skill's `token-<host>`. To rotate the key, connect again; to cut it off, revoke "Claude Code MCP" on your Account page.

On Windows, `mcp-headers.cmd` does the same job. In PowerShell (replace `fixes.example.com` with your server):

```powershell
$env:THATFIXEDIT_TOKEN_FILE = "$HOME\.config\thatfixedit\mcp-token-fixes.example.com"
```

```powershell
& "$HOME\.claude\skills\thatfixedit\submit.cmd" --connect --url https://fixes.example.com "Claude Code MCP"
```

```powershell
& "$HOME\.claude\skills\thatfixedit\submit.cmd" --connect-wait
```

```powershell
$helper = "$HOME\.claude\skills\thatfixedit\mcp-headers.cmd".Replace('\', '\\'); claude mcp add-json --scope user thatfixedit ('{"type":"http","url":"https://fixes.example.com/mcp","headersHelper":"' + $helper + '"}').Replace('"', '\"')
```
