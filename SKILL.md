---
name: thatfixedit
description: Write up the issue solved in this session as a thatfixedit.info submission, review it with the user, then submit it through the API.
disable-model-invocation: true
argument-hint: "<title of the fix>"
---

# Submit this session's fix to thatfixedit.info

Topic from the user: **$ARGUMENTS**

Script: `~/.claude/skills/thatfixedit/submit.sh`
- `--check`: the account, its draft/publish setting and unread admin messages
- `<draft.json>`: submit a new fix
- `--update <id> <draft.json>`: correct a fix that was already submitted (see step 8)
- `--list [n]`: the user's most recently changed fixes, with IDs
- `--messages [n]`: messages from the site's admins (review decisions), each with its `#id`
- `--mark-read <id>`: mark messages up to that id as read, after you've shown them to the user

Drafts live in `~/thatfixedit/drafts/`.

If the user is asking to correct or update something they already submitted, go to step 8 instead of creating a new fix.

## 1. Find the fix

Look back through this conversation for the problem the topic refers to (if no topic was given, pick the main problem solved and tell the user which one).
Stop and tell the user instead of drafting if the conversation never reached a fix that was confirmed to work. Do not publish guesses.

## 2. Build the JSON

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

- **title**: the question someone would type into a search engine, at most 200 characters, with product and version. Base it on the topic, e.g. "Print Queue Driver Change in AIX 7.2" → "How do I change the driver used for an AIX 7.2 print queue?"
- **summary**: Markdown, a few lines: the cause, the fix, how to verify it, and which versions it applies to.
- **tags**: 3–6, including the product, the area and the version (max 10).
- **ai_used**: the Claude model you are running as, by its display name, e.g. `"Claude Opus 5.5"` or `"Claude Sonnet 5.5"`. Use the model this session actually runs on, not the example. If you can't tell which model you are, use `"Claude"`.
- **messages**: a condensed, cleaned-up version of the conversation, not a raw transcript. Markdown is kept, so use code blocks for commands and output.
  - **Always tag code blocks with their language** (```` ```sh ````, ```` ```sql ````, ```` ```powershell ````, ```` ```yaml ````). Tagged script and config blocks get a Download button on the site; untagged ones don't. Use ```` ```text ```` for command output and logs.
  - **If a block is a file, put its name after the language**: ```` ```sql load_test.sql ````. The site shows the name and uses it for the download. Use the real filename (redacted if it reveals anything private).
  - First user message: the environment (OS, versions), what they were trying to do, the symptoms and the **exact** error text.
  - Assistant message: the cause, then the working fix as numbered steps with the exact commands, then how to confirm it worked.
  - Add a further user/assistant pair only when it helps a reader, e.g. an obvious approach that failed and why, or a follow-up question others will have.
  - Leave out tool-call noise, dead ends that teach nothing, and chit-chat.
- **Files: use the real file, not what the chat showed.** When the fix includes a file created or edited in this session (a script, SQL, config), the chat often shows only a shortened preview with `...` or "N more lines". Always read the final version from disk and include its full contents in a code block named after the file (```` ```sql load_test.sql ````).
  - Never put `...`, "etc." or "(N statements in total)" inside a code block in place of real lines. If a file is genuinely too large to include (all messages together are limited to 2 MB, the whole request to 3 MB), include the meaningful part and say clearly in the text that it is shortened and what was cut.
  - If the file no longer exists or was changed after the fix, tell the user and ask which version to use.
  - For anything longer than a few dozen lines, do not retype it into the JSON. Write the message text to a temporary Markdown file, then build the draft with `jq` so the file goes in byte for byte, e.g.:
    ```sh
    jq -n --rawfile q question.md --rawfile a answer.md --arg title "..." --arg summary "..." --arg ai "Claude Opus 5.5" \
      '{title:$title, summary:$summary, tags:["..."], ai_used:$ai,
        messages:[{role:"user",content:$q},{role:"assistant",content:$a}]}' > ~/thatfixedit/drafts/<file>.json
    ```
  - The private-details pass in step 3 applies to the full file contents too.
- Leave out `status` so the account setting decides, unless the user asked for a draft (`"draft"`) or to publish (`"published"`).
- Never set `ack_sensitive` unless the user explicitly says to after seeing the server's warnings.

## 3. Remove private details

Before saving, replace anything that identifies the user's systems or organisation, and keep a list of what you changed:

- Hostnames and FQDNs → reserved example names (`server01.example.com`, `printserver.example`, `db.test`). Queue and device names that contain a real hostname → generic ones (`prtq1`).
- IP addresses → reserved documentation addresses (`192.0.2.10`, `198.51.100.x`, `203.0.113.x`, `2001:db8::10`). Never use private ranges such as `10.x` or `192.168.x` as placeholders: they look like real internal addresses and the site flags them.
- Usernames, home directory paths, emails → `user`, `/home/user`, `user@example.com`.
- Company, customer, project names, serial numbers, licence keys → generic placeholders.
- Passwords, keys, tokens, cookies, connection strings → remove completely.

Keep the details someone needs to reproduce the fix: versions, commands, flags, file paths under system directories, error text.

The site runs its own scan for IPs, emails, hostnames and secrets and never flags the reserved placeholders above. Any warning it returns points at something you missed (or a false positive such as a 4-part version number), so check each one.

## 4. Save the draft

Write it to `~/thatfixedit/drafts/<YYYY-MM-DD>-<slug>.json` (create the folder if needed; slug from the title, lowercase, hyphens).

## 5. Check the account

Run `~/.claude/skills/thatfixedit/submit.sh --check`.
- It returns `default_status`: tell the user whether this will be saved as a **draft** or **published live**.
- If it says there is no key, tell the user how to set one up (key from https://thatfixedit.info/account, saved in `~/.config/thatfixedit/token` with `chmod 600` or exported as `THATFIXEDIT_API_KEY`), say where the draft is saved, and stop. Never ask the user to paste the key into the chat.

## 6. Review with the user

Show the draft readably: title, tags, summary, and the messages rendered as Markdown, followed by the list of replacements from step 3 and whether it will be a draft or live.
For a long included file, show its first and last few lines and confirm that the code block in the draft has the same number of lines as the file on disk (say both numbers), so the user can see nothing was cut.
Ask whether to submit. Do not submit until the user says yes in this conversation. If they want changes, edit the file and show it again.

## 7. Submit

Run `~/.claude/skills/thatfixedit/submit.sh <draft file>` and report:
- the status and the URL (and the edit URL for drafts), plus `draft_reason` if there is one;
- every warning, as a list;
- if it says **held for review**: an admin has to approve it before it can be published (the site's filter matched a word that is sometimes a slur, such as "tranny" for a transmission). The decision arrives in `--messages`; when you show messages to the user, mark them read afterwards with `--mark-read <highest id shown>`.

Each submission creates a new entry, so never send the same draft twice:
- If it was saved as a draft because of warnings, do not resubmit with `ack_sensitive`. Point the user to the edit URL, or fix the draft and use `--update` (step 8).
- If the request timed out or returned a 5xx error, re-run the **same, unchanged** draft file: it is sent with the same idempotency key, so it can't create a duplicate (if it was already saved, the original result comes back). If you change the draft first, run `--list` before resubmitting.
- If it failed with `blocked_content`, show the listed words and where they are, and do not retry until they have been removed. Repeated attempts are reported to the admins.

For other errors, explain them (401 bad or reissued key, 415 not JSON, 422 the listed validation errors, 429 wait 15 minutes), fix the draft if it was a 422, and ask before trying again.

## 8. Correct a fix that was already submitted

Use this when the user wants to fix, improve or update an earlier submission (for example, a file was cut short). Do not post a new fix to replace it.

1. Find its ID: from the `id` in the earlier `*.response.json` next to the draft, or from `submit.sh --list`. If more than one could match, ask the user which.
2. Build a corrected draft as in steps 2–4 (same JSON shape; reuse and edit the earlier draft file if it exists).
3. Show the user what changes (step 6) and say that it will replace the title, summary, tags, AI used and the whole conversation of fix `<id>`, keeping its current draft/published status.
4. After the user says yes, run `submit.sh --update <id> <draft file>` and report the result as in step 7.

`--update` checks the fix's current version first, so a 409 error means it was edited on the site in the meantime. Tell the user, and ask whether to overwrite those edits before running it again.
Deleting a fix is not supported by the skill; the user can delete it on the site.
