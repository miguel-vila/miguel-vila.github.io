# CLAUDE.md

Project notes for this blog (**invariante**, published at invariante.co). This is a
static site generated with **Hakyll** (Haskell) and built with **Stack**.

## Building the site

The generator is the `site` executable defined in `site.hs` and the modules next to
it (standard Hakyll `main`, so the usual subcommands are available):

```sh
stack build                 # compile the `site` generator (needed after editing site.hs)
stack exec site build       # generate the static site into _site/
stack exec site watch       # build + live-reload preview at http://localhost:8000
DRAFTS=1 stack exec site watch   # the same, with the drafts
stack exec site rebuild     # clean + build (use when caching gets stale)
stack exec site clean       # remove _cache/ and _site/
stack exec site previews    # collect the cards of the links, see "Link previews"
stack exec site -- newsletters --dry-run   # what a publish would send, see "Newsletters"
stack exec site -- translate drafts/<file> # the Spanish version of a post, see "Translations"
```

## CSS is hand-written

CSS is maintained **by hand as `.css` files**. There is no preprocessor. The template
(`templates/default.html`) loads these, in order:

1. `css/markdown.css`
2. `css/syntax.css`
3. `assets/style.css`
4. `css/style.css`  ← main stylesheet, most rules live here

- The text font is served from `fonts/`, declared in `assets/style.css` and preloaded
  by the template. No page loads a font from another host.
- Hakyll matches `css/*` and runs `compressCssCompiler`, copying/minifying into
  `_site/css/`. A `stack exec site build` (or `watch`) is required for CSS edits to show
  up in `_site/`.

## Content conventions

- Posts live in `posts/`, drafts in `drafts/`, filenames are `YYYY-MM-DD-slug.md`.
- A build leaves the drafts out unless it is run with `DRAFTS=1`. The site is
  published from a build without them, so a draft can show what is not fit to
  publish yet.
- `build-scripts/publish-draft.sh drafts/<file>` turns a draft into a post dated
  today, with its Spanish version, and pushes it. It refuses a draft that the
  build would refuse as a post.
- An image is published only when something in the build names its path: content,
  a template, a stylesheet, a script. So the images that only a draft uses are
  published when the draft becomes a post, and an image that nothing names stays in
  the repository.
- Front matter keys in use: `title`, `description`, `tags`, `image`, `include_plotly`,
  `include_mermaid`, `include_mathjax`, `og_fit`, `ai_assistance`, `lang`,
  `distribute`, `channel`.
- `channel:` says if a post is `technical` or `personal`. Every post and every
  draft must have it: without it, or with another value, the build fails. The
  page of a post ends with a form that invites to the newsletter of its channel,
  in the language of the post.
- `distribute:` sends a post to the other platforms, as an item of the feed of
  its channel: `distribution-technical.xml` or `distribution-personal.xml`. `full`
  gives the whole post, as `feed.xml` has it, between a box that links to the
  post and a box that invites to the newsletter, with a link in the place of
  each `<iframe>`. `summary` gives its description
  and a link to it, for a post that needs this site to be read as it was
  written. Without the key the post stays on the site only. Any other value
  fails the build. `docs/distribution-platforms.md` has the reasons.
- `noindex: true` asks search engines to leave the page out.
- `lang:` is the language of a post, as a BCP 47 tag. Without it the page declares
  English, so a post in Spanish sets `lang: es`.
- An `include_*` key takes `true`. Any other value, or no key, leaves the script out.
- `include_mathjax:` loads MathJax, which typesets display math (`$$ ... $$`). Pandoc
  renders inline math (`$ ... $`) as HTML by itself, so a post with only inline math
  does not need the key.
- `ai_assistance:` declares that a post was written with AI help. Its value is the
  explanation shown at the end of the post, inserted as raw HTML (front matter is not
  run through Pandoc), so write it as a YAML block scalar with `<p>`/`<ul>` tags. Omit
  the key and nothing renders.

## Translations

- Each personal post in English has a Spanish version at
  `/es/posts/<name>.html`, made from `posts/translations/<name>.md` (a draft:
  `drafts/translations/`). The file holds only `title`, `description`,
  `ai_assistance` and the body, translated. The page takes every other fact
  from the English post, and shares its comments. It is in no feed and no list,
  only in the sitemap. `Translation.hs` has the rules.
- The two pages link to each other under the title. The words around a post
  (date, comments, the heading of `ai_assistance`) follow its language.
- For a new post: `stack exec site -- translate drafts/<file>` writes the
  Spanish with the Claude API, from the post, `docs/translation-guide.md` and
  the newest personal posts in Spanish. Read it at `/es/drafts/<name>.html` and
  correct it, then `stack exec site -- translate --accept drafts/<file>`
  records the fingerprint of the English post in it. `--accept` is also the way
  to keep a translation after a change of the post that keeps its meaning.
- The build that is published fails for a post whose Spanish version is absent,
  not accepted, or accepted for another text of the post. The preview with the
  drafts only warns, so that a translation can be read before it is accepted.
  A draft never fails. `translate` with no file works on each published post
  whose Spanish version is absent or out of date.
- `translate` needs `ANTHROPIC_API_KEY` in the environment of this machine. The
  build and the workflow never call the model. A translation that changes an
  address, an image path or a code block is not written, and is not accepted.
- The distributed copy of a post with a Spanish version links to it.
- Tests: `stack test`.

## Open Graph social cards (auto-generated)

- Set `image:` to the **real photo** you want to represent the post — no manual
  cropping/resizing. At build time `site.hs` generates a 1200×630 (1.91:1) card named
  `<image>-og.jpg` (compressed JPEG, well under 1 MB) and the template's `og:image` /
  `twitter:image` point at it, with `og:image:width/height`. Applies to `posts/`,
  `drafts/`, `shared-drafts/`.
- The generated `-og.jpg` files are **build artifacts** — they live only in `_site/`,
  never commit them to the source `images/` dir.
- `og_fit:` controls how a non-1.91:1 source is fit (default `cover`):
  - `cover` — center-crop to fill (punchy; best for photos).
  - `contain` — scale the whole image to fit, padded with its average color (never
    crops; use for book-cover collages, diagrams, charts, memes).
- **Non-raster sources (e.g. SVG) are skipped** — the original `image:` is used as the
  `og:image` and no width/height is emitted. Image processing is pure Haskell
  (JuicyPixels + JuicyPixels-extra), so it needs no external tools and runs on CI.
- Editing `site.hs` requires `stack build` before the new cards appear.
- Images use raw HTML in the markdown, styled by `css/style.css`:
  - `.image__article` (float right), `.image__article--left`, `.image__article--full`
  - `.gallery` — a `<div class="gallery">` with 2+ `<img>` is turned into a swipeable
    slideshow by `scripts/main.js` (`initGalleries`).
- YouTube/embeds are bare `<iframe>` tags. Responsive iframe CSS in `css/style.css`
  (`.main__container iframe`) handles sizing — see gotcha below.
- An embed that keeps a width of its own on a phone (a JS widget, a third-party
  embed) goes in a `<div class="embed__fit">`. CSS keeps it inside the text
  column and `scripts/main.js` (`fitEmbedsToColumn`) scales it down to the
  column width, so the page never scrolls sideways.
- `feed.xml` has every post: its `description` as the summary, and its whole body
  as the content. The body goes out without its scripts, so what a script draws
  is not in the feed. A Plotly chart becomes a link to the post. It goes out
  without the stylesheets too, so highlighted code and notes state their own
  colours there (`selfStyled` in `site.hs`).
- Disqus serves the comments of a post. A page loads nothing of Disqus until the
  reader asks for the comments (`scripts/main.js`, `initComments`).
- A Plotly chart is the `<div class="plotly-graph-div">` and the `<script>` of a
  Plotly export, pasted as they are, in a post with `include_plotly: true`. In a
  narrow column `scripts/plotly-charts.js` gives it a layout that can be read
  there, without the labels that are pinned to a value of its x axis: the text
  must say what a chart needs them for.

## Responsive content images (auto-generated)

- Write `<img src="/images/foo.jpeg">` as before. At build time `site.hs` makes
  width-capped JPEG copies (`foo-480.jpg`, `foo-960.jpg`, …) of every image a post or
  page embeds and rewrites the rendered `<img>` with a `srcset`/`sizes` that lists
  them, the original last. A phone then downloads a fraction of a camera original
  instead of all of it.
- The copies are **build artifacts** — like the OG cards they live only in `_site/`,
  never in the source `images/` dir.
- Each rendered `<img>` also gets the `width` and `height` of its file, which
  reserve its place before it arrives, and every one after the first of a page gets
  `loading="lazy"`. An attribute that the post writes itself stands. The `<video>` of
  a GIF gets its size in the same way.
- Only images embedded in content are processed. The icons in
  `templates/default.html` are left alone: `sizes` describes the article column and
  would be wrong for them.
- Copies are JPEG whatever the source is, and transparency is flattened onto white.
  The site's dark mode inverts the whole page, so white reads correctly in both themes.
- An image only gets copies that are meaningfully narrower than it is, so small
  images are served as they are and get no `srcset`.
- Building the copies is the slow part of a cold build (minutes). `_cache` makes
  later builds fast, but it does not notice changes to `site.hs`: clear it when the
  generated markup does not change as expected.

## GIFs become videos (auto-generated)

- Write `<img src="/images/foo.gif">` as before. At build time `site.hs` encodes every
  GIF that a post or page embeds into `foo.mp4` (H.264) and `foo-poster.jpg` (its first
  frame), and replaces the rendered `<img>` with a `<video>` that plays by itself,
  loops, has no sound and has controls. The attributes of the `<img>` carry over, and
  `alt` becomes `aria-label`.
- A reader sees the first frame until the video plays, so start a recording on a
  frame that shows its subject.
- The video and the poster are **build artifacts** — they live only in `_site/`.
- The GIF is still published, for the RSS feed: feed readers drop a `<video>`.
- This needs **`ffmpeg`** on the `PATH`. When content embeds a GIF and `ffmpeg` is
  missing, the build fails and says so. The CI workflow installs it.
- A GIF in a `.gallery` is not supported: the slideshow only cycles `<img>`.
- `.race` — a `<div class="race">` with 2+ GIFs of the same task shows them as
  recordings that start at the same moment (`scripts/main.js`, `initRaces`): stacked
  on a phone, side by side on a wide screen. On each `<img>`, `data-label` is the
  name shown on its video and `data-finish` is the second at which its task is done,
  where its clock stops. Without the script they are ordinary looping videos.

## Link previews

- A link shows a card of its page on hover. The cards and their pictures are
  committed: the build does not use the network.
- After adding links, run `stack exec site previews` and commit what it changes.
  When it reports that a site asked to wait, run it again later. `--retry` asks
  again the pages that gave no card.
- `[text](url){.no-preview}` gives a link no card.
- The pictures of the cards are published for the drafts too.

## Newsletters

- Each channel has a newsletter at Buttondown. After it publishes the site, the
  workflow runs `stack exec site newsletters`, which brings each newsletter up
  to date with the feed of its channel in `_site/`. `Newsletter.hs` has the
  rules and all that the site knows of Buttondown.
- A post that is new gets an email that is sent one hour later. Until then a
  publish updates the email with the post, and withdraws it when the post has
  no `distribute:` any more. An older post goes into the archive of the
  newsletter under its date, without an email to the subscribers.
- To stop an email that waits and keep the post distributed, set the email back
  to a draft at Buttondown: a draft is left alone.
- `--dry-run` says what a run would change and changes nothing. It reads the
  newsletters, so it needs the keys.
- `stack exec site -- newsletters --preview drafts/<file>` sends the email of one
  post or draft to the address of its newsletter only, to see it in a mail
  client before the subscribers do. It reads the copy that the last build
  made, so a draft needs `distribute:` and a build with `DRAFTS=1`. The
  copies of the drafts are in `distribution-<channel>-drafts.xml`, which the
  published build does not have.
- `--render` in the place of `--preview` writes the HTML of that email, as
  Buttondown sends it, and sends nothing. The `review-draft` skill takes its
  screenshots from it.
- The keys are `TECHNICAL_BUTTONDOWN_API_KEY` and `PERSONAL_BUTTONDOWN_API_KEY`:
  secrets of the repository for the workflow, variables of the environment on
  this machine. A key in the variable of the other channel stops the run.
- Tests: `stack test`.

## Draft review (changes of a source, on its page)

- `build-scripts/watch-drafts.sh` runs the preview with the drafts and, beside
  it, `build-scripts/draft-review/serve.py`. That serves `_site/` at
  http://localhost:8001 with a review layer on every page that has a Markdown
  source. The preview is what builds a page again after its file changes.
  Arguments of the script go to `site watch`.
- The Spanish version of a draft, at `/es/drafts/<name>.html`, is reviewed
  against its translation file.
- Each change of the file that is not staged is a note beside the text that it
  changed. Apply stages that change, Discard takes it out of the file, Edit
  rewords it. "Edit text" makes the words of the page editable in place and
  writes them to the Markdown.
- It writes to the file and to the git index, never a commit. It answers this
  machine only.
- A difference of white space alone is not a change. An edit in the page that
  would take formatting away is refused: make it in the file.
- Tests: `node --test build-scripts/draft-review/`.

## Deploy / branches

- Work happens on the **`hakyll`** branch (source). GitHub Actions
  (`.github/workflows/build-and-publish-on-commit.yml`) builds on `hakyll`, then commits
  and pushes the generated output. The build adds to the files that are already
  published. Only `images/` is emptied first, so a file anywhere else stays
  published after the build stops making it.
- **`_site/` is a git submodule** pointing at the same GitHub repo; the built site is
  published from there. `_site/`, `_cache/`, `.stack-work/` are gitignored in the parent.
- So: edit source on `hakyll`; the `master` branch is the published output.

## Gotchas learned

- **Testing responsive layout:** Playwright (Chromium) at device sizes is the reliable
  way to catch these. Measure `window.visualViewport.scale` (should be `1`; `<1` means
  shrink-to-fit is happening) and `documentElement.scrollWidth > innerWidth` (overflow).
  Use `waitUntil: 'domcontentloaded'` — a page with a YouTube embed never reaches
  `networkidle`.
- **`site watch` runs the generator it was started with.** After `stack build`,
  restart it. Until then it rebuilds every changed page with the old code, into the
  same `_cache/` and `_site/` that `site build` uses, so a new build looks as if it
  did nothing.
- **Dark mode** is a `dark` class on `<html>`, styled under `html.dark {...}` in
  `css/style.css`. The inline script in `templates/default.html` sets its first
  value before the first paint, and `scripts/main.js` owns the toggle (persisted in
  `localStorage`).
