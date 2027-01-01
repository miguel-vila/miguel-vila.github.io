---
name: review-draft
description: Reviews a blog draft in drafts/ before it is published. Suggests grammar and readability fixes that keep the meaning, checks that the rendered page is legible on a desktop, a tablet and a phone, checks the email of a draft that is to be distributed, and reports the state of the Spanish version of a personal draft in English. Use when the user asks to review, proofread or check a draft, or asks if a draft is ready to publish.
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

## Email

Only for a draft with `distribute:` in its front matter: its newsletter sends
it as an email. The email has no stylesheet and no script of the site, so it
can fail where the page does not.

1. Write the email as a page, in the output directory:

   ```sh
   .claude/skills/review-draft/email-page.py drafts/<file name> <output dir>/email.html
   ```

   The page is the body of the email, as Buttondown makes it, in a frame that
   imitates what a reader sees around it: the title, the description and the
   bordered box of the body. The script reads the copy of the draft that the
   preview built, so the preview must have built the draft as it is now. It
   makes the email at Buttondown, reads it and deletes it: nothing is sent.
   It needs the keys of the newsletters in the environment. If it fails,
   report its message.
2. Run the layout check on it. The pictures of a draft are not published yet,
   so the preview answers for the site:

   ```sh
   .claude/skills/review-draft/layout.py file://<output dir>/email.html \
       <output dir>/email https://invariante.co=http://localhost:8000
   ```

3. Each `FAULT` line is a finding.
4. Read every screenshot. Find what did not carry over from the page: code
   without its colours or cut at the side, a note or a table that lost its
   shape, a picture that is too large or too small to read, a sentence that
   leads to something that is not there (a chart, a widget, an embed), TeX
   source in the place of an equation. Check the title and the description
   above the body, the box at the start, which links to the post, and the box
   at the end, which invites to the newsletter of the channel of the draft.
5. Report each finding with its device, its screenshot and the line of the
   draft that it comes from. When the email loses what the post needs, suggest
   `distribute: summary`.

Two things are as expected: the box at the start has the address of the draft,
which becomes the address of the post when it is published, and the frame is
an estimate: a copy by eye of an email that arrived, without its foot. `stack
exec site -- newsletters --preview drafts/<file name>` sends the real email to
the author alone. Run it only when the user asks.

## Translation

A personal draft in English has a Spanish version, and it can be published
only when the author has accepted that version for the draft as it is.

1. Run `stack exec site -- translate --check drafts/<file name>`. It says
   nothing when the draft is ready. Otherwise its message is a finding: it
   gives the state of the translation and the commands that make it ready.
2. When `drafts/translations/<file name>` exists, review its text as in
   "Text", and its page,
   `http://localhost:8000/es/drafts/<file name>.html`, as in "Layout".

`stack exec site -- translate drafts/<file name>` calls the Claude API and
writes the translation again. Run it only when the user asks.

## After the review

`build-scripts/publish-draft.sh` publishes the draft. Run it only when the user
asks.
