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

```bash
git clone https://github.com/tbeebe/ThatFixedItSkill.git ~/.claude/skills/thatfixedit
```

Connect it to your account on your server. There is no default server: the skill contacts nothing until you name
one, either with `--url` or by typing it when `--connect` asks. This prints a link and a code; approve it on the
site and the key is saved without being shown or copied:

```bash
~/.claude/skills/thatfixedit/submit.sh --connect --url https://fixes.example.com
```

```bash
~/.claude/skills/thatfixedit/submit.sh --connect-wait
```

That saves the key to `~/.config/thatfixedit/token-fixes.example.com` (readable only by you) and makes the server
this machine's default, so later commands don't need `--url`. If you skip this, the first `/thatfixedit` asks for
your server's address before doing anything else.

Or create a key yourself on `https://fixes.example.com/account` and save it:

```bash
mkdir -p ~/.config/thatfixedit && (umask 077; read -rsp "API key: " k; echo "$k" > ~/.config/thatfixedit/token-fixes.example.com; echo)
~/.claude/skills/thatfixedit/submit.sh --site https://fixes.example.com
```

Check that it works:

```bash
~/.claude/skills/thatfixedit/submit.sh --check
```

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
