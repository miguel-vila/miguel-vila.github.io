---
name: review-draft
description: Reviews a blog draft in drafts/ before it is published. Suggests grammar and readability fixes that keep the meaning, and checks that the rendered page is legible on a desktop, a tablet and a phone. Use when the user asks to review, proofread or check a draft, or asks if a draft is ready to publish.
---

# Review a draft

Report findings. Edit the draft only for the suggestions that the user accepts.

## Text

Read the whole draft. Suggest fixes for grammar, spelling, punctuation and
sentences that are hard to read.

- A suggestion must keep the meaning, the claims, the tone and the voice of the
  author. When the fix depends on what the author meant, ask.
- Write each replacement in the language of the draft.
- Review `title` and `description` in the front matter. Leave code and quotes as
  they are.
- Skip matters of taste.
- Give each suggestion as: line, original text, replacement, reason in a few words.

## Layout

1. Get the draft at `http://localhost:8000/drafts/<file name>.html`. If the
   preview does not serve it, start the preview with the drafts (see `CLAUDE.md`).
2. Run the layout check, with an output directory in the scratchpad:

   ```sh
   .claude/skills/review-draft/layout.py <url> <output dir>
   ```

3. Each `FAULT` line is a finding.
4. Read every screenshot. Find what the check cannot measure: text that is too
   small, cut or on top of other content, an image or recording whose content
   cannot be read at that size, a code block or table that is cramped, a float
   that leaves the text a narrow column.
5. Report each finding with its device, its screenshot and the line of the draft
   that it comes from.

## After the review

`build-scripts/publish-draft.sh` publishes the draft. Run it only when the user
asks.
