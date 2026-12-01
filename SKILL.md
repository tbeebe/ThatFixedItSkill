---
name: thatfixedit
description: Write up the issue solved in this session as a ThatFixedIt entry (a Q&A, a script or an article), review it with the user, then submit it through the API of the user's ThatFixedIt server (the one they set up).
disable-model-invocation: true
argument-hint: "<title of the fix>"
---

# Submit this session's fix to ThatFixedIt

Topic from the user: **$ARGUMENTS**

Script (run it with no arguments for the full list of commands):
- **Linux / macOS:** `~/.claude/skills/thatfixedit/submit.sh` (needs bash, curl and jq).
- **Windows:** `submit.ps1`, which needs only the PowerShell built into Windows. Run it as
  - from PowerShell: `powershell -NoProfile -ExecutionPolicy Bypass -File "$HOME\.claude\skills\thatfixedit\submit.ps1" <arguments>`
  - from Git Bash: `powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$(cygpath -w ~/.claude/skills/thatfixedit/submit.ps1)" <arguments>`

  Use `submit.ps1` on Windows even if bash is there, because `jq` usually isn't. Both scripts take the same arguments, print the same output and share the same settings and keys. **Wherever these instructions say `submit.sh`, on Windows run `submit.ps1` that way with the same arguments.**
Server: whatever `submit.sh --site` reports. It is usually the user's own ThatFixedIt install. There is no default server: if none is set, every command stops without contacting anything. Never pick a server yourself, never suggest or use thatfixedit.info unless the user types that themselves, and use the server's address when you mention its pages.
- `--connect` / `--connect-wait`: set up a key by approving it on the site (step 5)
- `--check`: the account, its draft/publish setting and unread messages
- `--search "<words>"` / `--show <id>`: look for an existing fix (step 1)
- `<draft.json>`: submit a new entry
- `--update <id> <draft.json>`: correct an entry that was already submitted (step 8)
- `--list [n]`: the user's most recently changed entries, with IDs
- `--messages [n]` / `--mark-read <id>`: admin decisions and comments, then mark them read once shown
- `--worked <id> [note]`, `--comment <id> <file.md>`: respond to someone else's fix (step 1)

Drafts live in `~/thatfixedit/drafts/`.

If the user is asking to correct or update something they already submitted, go to step 8 instead of creating a new entry.

## 1. Find the fix, then search the site

Look back through this conversation for the problem the topic refers to (if no topic was given, pick the main problem solved and tell the user which one).
Stop and tell the user instead of drafting if the conversation never reached a fix that was confirmed to work. Do not publish guesses.

Then run `submit.sh --search "<product, version and key words of the problem>"`. If an existing fix already covers it (use `--show <id>` to read it), tell the user before drafting and offer the choices:
- **It's the same fix and it worked:** mark it with `--worked <id> "<where it was tried, e.g. AIX 7.2 TL5>"` instead of posting a duplicate.
- **It's close, but something was different** (another version, an extra step, a gotcha): post a comment with `--comment <id> <file.md>` (Markdown, max 5,000 characters, redacted as in step 3).
- **Ours adds enough to stand on its own:** carry on with a new entry.

Both `--worked` and `--comment` appear publicly under the user's name: show the exact note or comment text and do them only after the user says yes. If a comment is refused for possible private information, fix it; only add `--ack-sensitive` if the user confirms the flagged items are safe.

## 2. Choose the kind and build the JSON

Pick the kind that fits, and tell the user which one you chose:
- **chat** (the default): a problem and its solution, as a condensed Q&A.
- **script**: the useful result is a standalone script or file the reader runs or adapts (like a test-data generator or a maintenance script). Include the conversation that produced it as `messages` when it explains how to use it.
- **article**: the user asks for a write-up, how-to, primer or runbook rather than one problem's answer.

Chat:
```json
{
  "title": "...",
  "summary": "...",
  "tags": ["..."],
  "ai_used": "Claude Opus 5.5",
  "messages": [
    {"role": "user", "content": "..."},
    {"role": "assistant", "content": "..."}
  ]
}
```
Script: the same plus `"kind": "script"` and `"script": {"code": "...", "filename": "load_test.sql", "language": "sql"}` (`messages` optional).
Article: `"kind": "article"` and `"article": "<Markdown>"` instead of `messages`.

- **title**: the question someone would type into a search engine, at most 200 characters, with product and version. Base it on the topic, e.g. "Print Queue Driver Change in AIX 7.2" → "How do I change the driver used for an AIX 7.2 print queue?" For scripts and articles, say what it does or covers ("Generate 100 rows of random test data in an Informix temp table").
- **summary**: Markdown, a few lines: the cause, the fix, how to verify it, and which versions it applies to. For a script: what it does, when to use it and how to run it. For an article: two to four sentences on what it covers.
- **tags**: 3–6, including the product, the area and the version (max 10).
- **ai_used**: the Claude model you are running as, by its display name, e.g. `"Claude Opus 5.5"` or `"Claude Sonnet 5.5"`. Use the model this session actually runs on, not the example. If you can't tell which model you are, use `"Claude"`. Use `"Human-written"` only for something the user wrote themselves.
- **messages**: a condensed, cleaned-up version of the conversation, not a raw transcript. Markdown is kept, so use code blocks for commands and output.
  - **Always tag code blocks with their language** (```` ```sh ````, ```` ```sql ````, ```` ```powershell ````, ```` ```yaml ````). Tagged script and config blocks get a Download button on the site; untagged ones don't. Use ```` ```text ```` for command output and logs.
  - **If a block is a file, put its name after the language**: ```` ```sql load_test.sql ````. The site shows the name and uses it for the download. Use the real filename (redacted if it reveals anything private).
  - First user message: the environment (OS, versions), what they were trying to do, the symptoms and the **exact** error text.
  - Assistant message: the cause, then the working fix as numbered steps with the exact commands, then how to confirm it worked.
  - Add a further user/assistant pair only when it helps a reader, e.g. an obvious approach that failed and why, or a follow-up question others will have.
  - Leave out tool-call noise, dead ends that teach nothing, and chit-chat.
- **Files: use the real file, not what the chat showed.** When the fix includes a file created or edited in this session (a script, SQL, config), the chat often shows only a shortened preview with `...` or "N more lines". Always read the final version from disk and include its full contents, either in a code block named after the file (```` ```sql load_test.sql ````) or as `script.code`.
  - Never put `...`, "etc." or "(N statements in total)" in place of real lines. If a file is genuinely too large (all messages together are limited to 2 MB, `script.code` and `article` to 1 MB each, the whole request to 3 MB), include the meaningful part and say clearly in the text that it is shortened and what was cut.
  - If the file no longer exists or was changed after the fix, tell the user and ask which version to use.
  - For anything longer than a few dozen lines, do not retype it into the JSON. Write the text to temporary files, then build the draft with `jq` so files go in byte for byte, e.g.:
    ```sh
    jq -n --rawfile q question.md --rawfile a answer.md --arg title "..." --arg summary "..." --arg ai "Claude Opus 5.5" \
      '{title:$title, summary:$summary, tags:["..."], ai_used:$ai,
        messages:[{role:"user",content:$q},{role:"assistant",content:$a}]}' > ~/thatfixedit/drafts/<file>.json
    # a script entry: ... --rawfile code load_test.sql '{kind:"script", ..., script:{code:$code, filename:"load_test.sql", language:"sql"}}'
    ```
    On Windows (no `jq`), write these lines to a temporary `.ps1` file and run it with `powershell -NoProfile -ExecutionPolicy Bypass -File <it>`, so nothing is mangled by quoting. Use full paths: .NET file calls don't follow PowerShell's current folder. Read and write with UTF-8 without a BOM, as here; PowerShell's own `Get-Content`/`Out-File`/`>` change the encoding.
    ```powershell
    $u8 = New-Object System.Text.UTF8Encoding $false
    $q = [IO.File]::ReadAllText("C:\full\path\question.md", $u8)
    $a = [IO.File]::ReadAllText("C:\full\path\answer.md", $u8)
    $draft = [ordered]@{ title = "..."; summary = "..."; tags = @("...", "..."); ai_used = "Claude Opus 5.5"
      messages = @([ordered]@{ role = "user"; content = $q }, [ordered]@{ role = "assistant"; content = $a }) }
    # a script entry: kind = "script"; script = [ordered]@{ code = [IO.File]::ReadAllText("C:\...\load_test.sql", $u8); filename = "load_test.sql"; language = "sql" }
    [IO.File]::WriteAllText("$HOME\thatfixedit\drafts\<file>.json", ($draft | ConvertTo-Json -Depth 10), $u8)
    ```
  - The private-details pass in step 3 applies to the full file contents too.
- Leave out `status` so the account setting decides, unless the user asked for a draft (`"draft"`) or to publish (`"published"`).
- Never set `ack_sensitive` unless the user explicitly says to after seeing the server's warnings.

## 3. Remove private details

Before saving, replace anything that identifies the user's systems or organisation, and keep a list of what you changed:

- **In commands and code the reader will adapt, use fill-in placeholders**: `{{hostname}}`, `{{user}}`, `{{queue}}`, `{{db_name}}` (letters, digits, `_`, `-`, `.`; start with a letter). The site shows a box for each name above the block and Copy fills the values in. Use the same name for the same value in every block.
- **Elsewhere** (prose, output, logs), use reserved example values the site's scan never flags:
  - Hostnames and FQDNs → `server01.example.com`, `printserver.example`, `db.test`. Queue and device names that contain a real hostname → generic ones (`prtq1`).
  - IP addresses → `192.0.2.10`, `198.51.100.x`, `203.0.113.x`, `2001:db8::10`. Never use private ranges such as `10.x` or `192.168.x` as placeholders: they look like real internal addresses and the site flags them.
  - Usernames, home directory paths, emails → `user`, `/home/user`, `user@example.com`.
- Company, customer, project names, serial numbers, licence keys → generic placeholders.
- Passwords, keys, tokens, cookies, connection strings → remove completely.

Keep the details someone needs to reproduce the fix: versions, commands, flags, file paths under system directories, error text.

Any warning the site returns points at something you missed (or a false positive such as a 4-part version number), so check each one.

## 4. Save the draft

Write it to `~/thatfixedit/drafts/<YYYY-MM-DD>-<slug>.json` (create the folder if needed; slug from the title, lowercase, hyphens).

## 5. Check the account

Run `~/.claude/skills/thatfixedit/submit.sh --check`.
- It returns `default_status`: tell the user whether this will be saved as a **draft** or **published live**.
- If it says no server is set, go straight to setting up a key below; nothing was contacted.
- Otherwise it starts by printing the server it used. If that isn't the server the user expects, stop and run `submit.sh --site` to show which server is set and where that setting came from.
- If there is no key (or it was revoked), set one up with the user's approval, without anyone copying a key:
  1. If no server is set yet (`--site` says "none set", or a command says "no ThatFixedIt server is set"), ask the user for their ThatFixedIt server's address and wait for their answer. Don't offer an example that is a real site, and don't suggest thatfixedit.info. The address isn't secret.
  2. Run `submit.sh --connect --url <server>` and give the user the link and code it prints. Ask them to open the link, check that the code matches and click **Approve**.
  3. Run `submit.sh --connect-wait` (allow it up to 15 minutes; run it in the background or with a long timeout). It saves the key to `~/.config/thatfixedit/token-<host>`, makes that server the default, and never prints the key.
  4. If the user prefers, they can instead create a key on `<server>/account`, save it to the file `--site` names, and run `submit.sh --site <server>`. Never ask the user to paste a key into the chat.
- A plain `http://` server other than localhost is refused, because the key would cross the network unencrypted. Tell the user to put the server behind HTTPS. Only if they explicitly accept the risk, run the command with `THATFIXEDIT_ALLOW_HTTP=1`.

## 6. Review with the user

Show the draft readably: kind, title, tags, summary, and the messages, script or article rendered as Markdown, followed by the list of replacements from step 3 and whether it will be a draft or live.
For a long included file, show its first and last few lines and confirm that the draft has the same number of lines as the file on disk (say both numbers), so the user can see nothing was cut.
Mention that published entries are shared under CC BY 4.0 (anyone may reuse them with credit). If the draft contains material the user may not have the right to share that way, such as text copied from vendor documentation or code belonging to an employer or customer, point it out.
Ask whether to submit. Do not submit until the user says yes in this conversation. If they want changes, edit the file and show it again.

## 7. Submit

Run `~/.claude/skills/thatfixedit/submit.sh <draft file>` and report:
- the status and the URL (and the edit URL for drafts), plus `draft_reason` if there is one;
- every warning, as a list;
- if it says **held for review**: an admin has to approve it before it can be published (the site's filter matched a word that is sometimes a slur, such as "tranny" for a transmission). The decision arrives in `--messages`; when you show messages to the user, mark them read afterwards with `--mark-read <highest id shown>`.

Never send the same draft twice as a new entry:
- If it was saved as a draft because of warnings, do not resubmit with `ack_sensitive`. Point the user to the edit URL, or fix the draft and use `--update` (step 8).
- If the request timed out or returned a 5xx error, re-run the **same, unchanged** draft file: it is sent with the same idempotency key, so it can't create a duplicate (if it was already saved, the original result comes back). If you change the draft first, run `--list` before resubmitting.
- If it failed with `blocked_content`, show the listed words and where they are, and do not retry until they have been removed. Repeated attempts are reported to the admins.

For other errors, explain them (401 missing or revoked key: set one up as in step 5; 415 not JSON; 422 the listed validation errors; 429 wait), fix the draft if it was a 422, and ask before trying again.

## 8. Correct an entry that was already submitted

Use this when the user wants to fix, improve or update an earlier submission (for example, a file was cut short). Do not post a new entry to replace it.

1. Find its ID: from the `id` in the earlier `*.response.json` next to the draft, or from `submit.sh --list`. If more than one could match, ask the user which.
2. Build a corrected draft as in steps 2–4 (same JSON shape; reuse and edit the earlier draft file if it exists). `--update` sends only the fields present in the draft (title, summary, tags, ai_used, messages, kind, script, article, superseded_by), and `messages` replaces the whole conversation.
3. Show the user what changes (step 6) and that the entry keeps its current draft/published status. The site keeps every earlier version in the entry's History.
4. After the user says yes, run `submit.sh --update <id> <draft file>` and report the result as in step 7.

If a newer, published entry replaces an old one, the old one can point to it: an update draft containing only `{"superseded_by": <new id>}` shows readers a "This has been replaced" banner (`null` removes it).

`--update` checks the entry's current version first, so a 409 error means it was edited on the site in the meantime. Tell the user, and ask whether to overwrite those edits before running it again.
Deleting is not supported by the skill; the user can delete an entry on the site.
