---
name: thatfixedit
description: Write up the issue solved in this session as a thatfixedit.info submission, review it with the user, then submit it through the API.
disable-model-invocation: true
argument-hint: "<title of the fix>"
---

# Submit this session's fix to thatfixedit.info

Topic from the user: **$ARGUMENTS**

Script: `~/.claude/skills/thatfixedit/submit.sh` (`--check` for the account, `<file>` to submit).
Drafts live in `~/thatfixedit/drafts/`.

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
  - First user message: the environment (OS, versions), what they were trying to do, the symptoms and the **exact** error text.
  - Assistant message: the cause, then the working fix as numbered steps with the exact commands, then how to confirm it worked.
  - Add a further user/assistant pair only when it helps a reader, e.g. an obvious approach that failed and why, or a follow-up question others will have.
  - Leave out tool-call noise, dead ends that teach nothing, and chit-chat.
- **Files: use the real file, not what the chat showed.** When the fix includes a file created or edited in this session (a script, SQL, config), the chat often shows only a shortened preview with `...` or "N more lines". Always read the final version from disk and include its full contents in a code block, with the filename above it.
  - Never put `...`, "etc." or "(N statements in total)" inside a code block in place of real lines. If a file is genuinely too large to include (over roughly 1.5 MB in total, the API limit is about 2 MB), include the meaningful part and say clearly in the text that it is shortened and what was cut.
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

- Hostnames, FQDNs, queue and device names that contain them → generic names (`printserver01`, `prtq1`, `example.com`).
- IP addresses → documentation addresses (`192.0.2.10`, `2001:db8::10`).
- Usernames, home directory paths, emails → `user`, `/home/user`, `user@example.com`.
- Company, customer, project names, serial numbers, licence keys → generic placeholders.
- Passwords, keys, tokens, cookies, connection strings → remove completely.

Keep the details someone needs to reproduce the fix: versions, commands, flags, file paths under system directories, error text.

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
- every warning, as a list.

Each submission creates a new entry. If it was saved as a draft because of warnings, do not resubmit with `ack_sensitive`; point the user to the edit URL to fix or publish it on the site, so no duplicate is created.
If the script fails, explain the error (401 bad or reissued key, 415 not JSON, 422 the listed validation errors, 429 wait 15 minutes), fix the draft if it was a 422, and ask before trying again.
