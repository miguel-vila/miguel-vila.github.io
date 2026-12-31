# Distribution of the posts on other platforms

The result of the investigation that issue #23 asks for. Researched on 2026-12-30.

## Limits of this investigation

- **No test draft was made.** The method of the issue asks for an unpublished draft
  on each platform. That needs an account on each one, so it is a step for the
  author. Each platform below has a list of what a test draft must verify.
- **The facts come from documentation.** Each fact has its source and its kind:
  - *documented*: the platform's own documentation, API reference, terms or
    official source code, read in full.
  - *excerpt*: the platform's own page, read only through the excerpt that a
    search engine shows. The help centres of Substack and Medium refuse automated
    requests.
  - *secondary*: a third party.
  - *not documented*: no source answers the question.
- Prices and plan limits change often. Read the pricing page again before a decision.

## 1. Purpose

Three goals are possible, and each one needs a different amount of work:

| Goal | What it needs | Which features of the posts matter |
| --- | --- | --- |
| An email when a post is published, with the summary and a link | A list of subscribers and the feed | None |
| A full copy of each post in the email or on a platform | A rendition of the post that works without the site's CSS and scripts | All of them |
| Readers from the network of a platform | An account there, and posts that the platform accepts | The ones that the platform keeps |

What each kind of platform adds:

- **Email subscribers**: Buttondown, Kit, MailerLite, Ghost, Substack, LinkedIn
  newsletters (LinkedIn does not give the addresses to the author), Medium (no
  addresses for the author).
- **Readers from the platform's network**: Substack (Notes, recommendations, app),
  Medium, dev.to, Hashnode, LinkedIn.
- **Search traffic**: none that the site does not have. A copy that declares
  invariante.co as canonical gives its search value to the site. A copy without a
  canonical link competes with the site.

## 2. Platforms

### Summary

| | Path that CI can use | Canonical to the site | Images | Update after an edit | Two languages | Cost |
| --- | --- | --- | --- | --- | --- | --- |
| **Buttondown** | Yes: RSS-to-email, or the API | Yes, set from the feed item | Not documented for the feed | Not documented | One feed per language, each to one tag | Free to 100 subscribers without RSS; RSS and tags from $9 a month |
| **dev.to** | Yes: RSS import makes drafts; API | Yes, an option of the import | Loaded from the site, through a proxy | API only | `#spanish` tag; no reader filter | Free |
| **Substack** | No. One-off import, or the editor | Not documented | Not documented | No | Sections, one list each | Free |
| **Medium** | No. The API takes no new users. Import one URL at a time | Yes, the import sets it | Not documented for the import | No | No filter; only English is distributed | Free |
| **LinkedIn** | Only a link post. No API for an article | No field | Uploaded by hand | By hand | Up to five newsletters | Free |
| **Hashnode** | Only with the paid plan | Yes | Absolute addresses stay on the site | Yes, with the paid plan | Not documented | $5 a month for any write path |
| **Ghost** | Yes, from the Publisher plan | Yes | Stay on the site (secondary) | API, web copy only | One newsletter per language | From $15 a month; API and second newsletter from $29 |

### Buttondown

| Question | Finding | Source | Kind |
| --- | --- | --- | --- |
| Path | RSS-to-email is continuous: the feed is read about each hour, and an item becomes a draft or is sent. `item.content` is `content:encoded`, `item.description` is the summary. Items are known by `guid`. | https://docs.buttondown.com/rss-to-email | documented |
| Path | The API makes an email from Markdown or HTML, as a draft or to send. A CLI syncs Markdown files. | https://docs.buttondown.com/api-emails-create | documented |
| Excerpt or full | A choice in the template of the email: the description with a link, or the full content. | https://docs.buttondown.com/rss-to-email | documented |
| Canonical | Each email has a `canonical_url`. An email made from one feed item gets the address of the post. The public archive can be turned off, or hidden from search engines. | https://docs.buttondown.com/email-archives | documented |
| Images | Uploads are stored by Buttondown. What happens to an `<img>` inside feed HTML is not stated. | https://docs.buttondown.com/api-images-create | not documented |
| Edits | Nothing says that a changed feed item changes its email. | https://docs.buttondown.com/drafting-emails-via-the-api | not documented |
| Languages | A feed has tag filters that decide which subscribers get its emails, and an account can have several feeds. The subscribe form can set a tag. A second newsletter needs the Standard plan. | https://docs.buttondown.com/api-external-feed-create , https://docs.buttondown.com/tags | documented |
| Replies, comments | A reply reaches the author. Comments on the archive can be turned off. | https://docs.buttondown.com/replies , https://docs.buttondown.com/comments | documented |
| Subscribe form | A plain HTML form that posts to Buttondown. It needs no script. | https://docs.buttondown.com/building-your-subscriber-base | documented |
| Cost | Free to 100 subscribers: API, archive, own sending domain; no RSS, no tags. Basic ($9 a month, to 1,000 subscribers) adds RSS and tags. The Buttondown name stays in the footer below the Professional plan. Double opt-in by default. Subscribers can be exported. | https://buttondown.com/pricing , https://docs.buttondown.com/double-opt-in | documented |

A test must verify: if the images of the feed are copied or loaded from the site;
what the full content of a post looks like in the email; if two feeds with tag
filters send each language only to its tag; if the free plan accepts sends by API.

Close alternatives: **Kit** has RSS only on a paid plan ($33 a month at 1,000
subscribers; https://kit.com/pricing). **MailerLite** has RSS from $12 a month, and
sends without a draft step (https://www.mailerlite.com/help/how-to-create-an-rss-campaign).
**listmonk** is free and self-hosted, has an API and no RSS-to-email, and needs a
server and a mail provider (https://listmonk.app/docs/apis/campaigns/). Mailchimp
and Beehiiv have RSS-to-email only on paid plans.

### dev.to

| Question | Finding | Source | Kind |
| --- | --- | --- | --- |
| Path | RSS import is continuous and always makes drafts. It reads `content:encoded` first and turns the HTML into Markdown. It reads the first 25 items of a feed of at most 2 MB. | https://github.com/forem/forem/blob/main/app/services/feeds/import.rb , https://dev.to/p/publishing_from_rss_guide | documented (source code) |
| Path | The API makes a draft or a post from Markdown, and updates a post. | https://dev.to/api/v1/openapi.json | documented |
| Canonical | The import sets it from the `<link>` of the item when its option is on. The API has `canonical_url`. | https://dev.to/p/publishing_from_rss_guide | documented |
| Images | Not copied. The addresses stay the ones of the site, served through a proxy. One user reports broken images after an import. | https://github.com/forem/forem/blob/main/app/services/images/optimizer.rb | documented (source code), secondary |
| Edits | The import never updates an item that it knows. The API can. | https://github.com/forem/forem/blob/main/app/services/feeds/import.rb | documented (source code) |
| Languages | `#spanish` is the official tag for posts in Spanish. A reader has no filter by language. | https://dev.to/t/spanish | documented |
| Topic | The terms ask for content that is on topic. DEV is about software and careers. Posts about travel or books are not clearly allowed. | https://dev.to/terms | documented |
| Comments | Native. A discussion can be locked, not removed. | https://dev.to/help/reacting-commenting-engaging | documented |
| Cost | Free. | | |

A test must verify: the Markdown that the import makes from a post (code, footnotes,
math, galleries, iframes); where the images point after publishing; the canonical
link of the published copy.

### Substack

| Question | Finding | Source | Kind |
| --- | --- | --- | --- |
| Path | The official API only reads public data. No endpoint makes a post or a draft. | https://substack.com/api-tos | documented |
| Path | "Import posts" takes a feed or the address of a site, usually the 15 newest posts, with no choice of posts. The imported posts are published at once. It runs once, not continuously. | https://support.substack.com/hc/en-us/articles/360037830351 | excerpt, secondary |
| Path | The editor takes no custom HTML. Unofficial clients use private endpoints; the terms forbid processes that run while the author is not logged in. | https://substack.com/tos | documented |
| Canonical | No setting is documented. One author says that an import keeps the canonical address of the source; this is not verified. | https://on.substack.com/p/substack-seo-guide | not documented, secondary |
| Images, edits | Not documented. | | not documented |
| Languages | A section is a separate list that a subscriber joins or leaves. | https://on.substack.com/p/a-guide-to-publication-sections | documented |
| Comments | Native. Can be set to no one, per post. | https://support.substack.com/hc/en-us/articles/360037832711 | excerpt |
| Excerpt posts | No rule was found. | | not documented |
| Cost | Free, with no limit of subscribers. The author owns the list and can export it. | https://substack.com/features | documented |

A test must verify: the canonical link of an imported post; if an import sends an
email to the subscribers; if the images are copied; what the import keeps of code,
footnotes, galleries and iframes.

### Medium

| Question | Finding | Source | Kind |
| --- | --- | --- | --- |
| Path | The API is not supported and gives no new tokens. "Import a story" takes one address at a time, by hand. There is no RSS import. | https://github.com/Medium/medium-api-docs , https://help.medium.com/hc/en-us/articles/214550207 | documented, excerpt |
| Canonical | The import sets it and keeps the date of the post. | https://help.medium.com/hc/en-us/articles/360033930293 | excerpt |
| Languages | No filter by language. Stories that are not in English do not get general distribution. | https://help.medium.com/hc/en-us/articles/360035241933 | excerpt |
| Excerpt posts | Prohibited: a story cut short to link to the rest on another site. A full copy from the author's blog is allowed. | https://help.medium.com/hc/en-us/articles/213477928 | excerpt |
| Features | No footnotes, no math, no iframes, no Instagram embed. | https://help.medium.com/hc/en-us/articles/215194537 , https://help.medium.com/hc/en-us/articles/214981378 | excerpt |

### LinkedIn

| Question | Finding | Source | Kind |
| --- | --- | --- | --- |
| Path | The official API makes feed posts, among them a link post with title, description and picture. No endpoint makes an article or a newsletter edition. An article is written in the web editor. | https://learn.microsoft.com/en-us/linkedin/consumer/integrations/self-serve/share-on-linkedin | documented |
| Canonical | An article has no canonical field. | https://www.linkedin.com/help/linkedin/answer/a6244140 | not documented, secondary |
| Languages | Up to five newsletters, each with its own subscribers. | https://www.linkedin.com/help/linkedin/answer/a6588862 | documented |
| Excerpt posts | A link post that sends readers to the site is a stated use of the API. | same as Path | documented |
| Terms | Bots and automated methods that are not authorised are forbidden, so only the official API can automate. | https://www.linkedin.com/legal/user-agreement | documented |

### Hashnode

| Question | Finding | Source | Kind |
| --- | --- | --- | --- |
| Path | Every write path (API, CLI, GitHub Action) needs the Pro plan since 2026-05-13. Without it, only the web editor. | https://hashnode.com/changelog/2026-05-13-graphql-api-paid-access | documented |
| RSS import | The guide that described it is removed. Its current state is not documented. | https://hashnode.com/pricing | not documented |
| Topic | The platform is for technical posts. On the free plan the moderation can remove posts that are off topic. "Automated or bulk posting" counts as spam. | https://hashnode.com/code-of-conduct | documented |
| Languages | No language field. A removed page said English only. | https://hashnode.com/code-of-conduct | not documented, secondary |
| Documentation | The help sites do not resolve any more. | | |

### Ghost

Ghost is a publishing system with members and email. It would be a second home for
the posts, not a channel for them.

| Question | Finding | Source | Kind |
| --- | --- | --- | --- |
| Path | The Admin API makes a post from HTML and can send it as an email. There is no RSS import. On Ghost(Pro), the API starts at the Publisher plan. | https://docs.ghost.org/admin-api/posts/creating-a-post , https://ghost.org/pricing/ | documented |
| Canonical | A post has `canonical_url`. | https://ghost.org/help/post-settings/ | documented |
| Languages | One newsletter per language. The Starter plan has one newsletter. | https://docs.ghost.org/faq/translation | documented |
| Subscribe form | A script that inserts an iframe. | https://ghost.org/help/embeddable-signup-forms/ | documented |
| Cost | No free plan. Starter about $15 a month, Publisher about $29. Self-hosting needs a server and Mailgun. | https://ghost.org/pricing/ , https://docs.ghost.org/hosting | documented |

## 3. Feature by feature

For a **full copy**. An excerpt with a link needs none of this.

Email is the hardest target: a mail client runs no script, shows no iframe, and
most show no video. An animated GIF plays in most clients
(https://www.caniemail.com/features/image-gif/ ,
https://www.caniemail.com/features/html-video/).

| Feature | Email (Buttondown) | dev.to | Substack | Medium | LinkedIn article |
| --- | --- | --- | --- | --- | --- |
| Gallery | Not documented. Fallback: the images one after the other | Native (`{% slides %}`), not from the import | Native, up to nine images, one caption for all | Native grid | Not documented |
| Quote | Native, with a pull quote | Native | Native, with a pull quote | Native, with a pull quote | Native |
| YouTube, Spotify, SoundCloud | A link or a picture with a link | Native tags, not from an `<iframe>` | Native from the address; a picture with a link in the email | YouTube and SoundCloud named; Spotify not named | Native |
| Instagram | A link | Native tag | Native | Not supported | Not listed |
| Other iframes (WNYC, NPR), asciinema | Not possible. A link | asciinema native; iframes not possible | Not possible. A link | Not possible. A card | Not possible. A link |
| Elm app, Plotly | Not possible | Not possible | Not possible | Not possible | Not possible |
| Video | Not hosted | Not documented for dev.to | Native upload | Not documented | Native upload |
| GIF | Supported | Supported, to 25 MB | Supported | Supported by the API | The help pages disagree |
| Code highlighting | In the web archive. Not stated for the email | Native | Native | Native | A code block; highlighting not documented |
| Math | Block only. Not stated for the email | `{% katex %}` only | Block only | No | Not documented |
| Footnotes | Supported. Not stated for the email | In the parser, not in the guide | Native | No | Not documented |
| Floated images | Not documented | Not possible | Not documented | Not documented | Not documented |

Sources: the tables of each platform above, and
https://docs.buttondown.com/using-markdown , https://docs.buttondown.com/designing-your-email ,
https://dev.to/p/editor_guide , https://github.com/forem/forem/blob/main/app/services/markdown_processor.rb ,
https://on.substack.com/p/how-to-use-the-substack-editor (2018) ,
https://support.substack.com/hc/en-us/articles/360037463152 (excerpt) ,
https://help.medium.com/hc/en-us/articles/214981378 (excerpt) ,
https://www.linkedin.com/help/learning/answer/a522472 .

No platform runs the Elm app or a Plotly chart. On every platform, an embed that
the editor makes from an address does not come from an `<iframe>` in imported HTML:
the import paths either drop the iframe or are not documented.

## 4. Design on the side of the site

The site already has one portable rendition of a post: the content of the feed
(`feedContent` in `site.hs`). It has the body of the post with complete addresses
and without scripts. It is the right place for the fallback of each feature,
because the feed readers, an RSS-to-email service and the import of dev.to all
read the same `content:encoded`.

What that rendition carries today:

| Feature | In the feed today | Fallback that is missing |
| --- | --- | --- |
| Gallery | The images one after the other, each one a link to its file | None |
| Quote | `<blockquote>` | None |
| `<iframe>` embed | The `<iframe>` | A link to the page of the embed, for the targets that drop iframes |
| Script embed | Nothing: the script is removed. Instagram keeps its quote and link | A link. Only drafts have asciinema and This American Life embeds today |
| Elm app | An empty element | A picture or a short video that links to the post |
| Plotly chart | A link to the post | A picture of the chart would be better than a link |
| GIF | The GIF | None. A large GIF is heavy in an email |
| `.race` | The two GIFs one after the other, without their labels | The labels as text. One video with both recordings needs a new build step |
| Note (`.note`) | Open, with the label "(Click!)" that does nothing | Remove the label |
| Floated image | An ordinary image | None |
| Code block | `<pre>` with the classes of the highlighter, without colours | None |
| Math | Inline: HTML. Display: the TeX source between `$$` | A picture, only if a target needs it |
| Link preview card | Not in the feed | None |
| `ai_assistance` | At the end of the content | None |

The feed has both renditions that the goals of section 1 need: the summary in
`<description>` for an excerpt, and the whole post in `<content:encoded>`.

Two things that the platforms need and the site does not have:

- **A feed per language.** Buttondown sends a feed to one tag, and a Substack
  section or a LinkedIn newsletter is one list. `lang` in the front matter already
  says which posts are in Spanish.
- **A feed of the technical posts**, for dev.to, which is not a place for the posts
  about travel or books. The tags of the posts can select them.

## Recommendation

1. **Email with the summary and a link, through Buttondown.** It is the only
   option that CI can run from the feed, that points each copy to the site by
   itself, and whose subscribe form needs no third-party script. An excerpt needs
   no fallback for any feature, and the site stays the only place where a post is
   read. The cost is $9 a month for RSS-to-email and tags. Below 100 subscribers
   the free plan can do the same with a call to the API from the publish script,
   without a tag per language.
2. **dev.to for the technical posts, as drafts from the feed.** It is free, the
   import is continuous, it sets the canonical link, and a draft is reviewed by
   hand before it is published. It needs the feed of the technical posts.
3. **LinkedIn: a link post for each new post**, by hand or with the official API.
   Not an article: an article has no canonical link and no import.
4. **Substack: do not decide before a test.** It is the only platform here that
   adds both a list that the author owns and readers from a network, and its
   editor has most of the features. But no path is automatic, an import publishes
   at once, and nothing documents a canonical link. A test import into an empty
   publication answers the open questions. If the copies have no canonical link to
   the site, use it only for excerpts with a link, written by hand. Substack and
   Buttondown are two lists for the same readers: choose one of them for email.
5. **Not Medium, Hashnode or Ghost.** Medium has no automatic path, forbids
   excerpts and does not distribute posts in Spanish. Hashnode asks for a paid
   plan for any automatic path, is for technical posts only, and its documentation
   is not reliable now. Ghost would be a second publishing system.

Decisions that are the author's: if an email list is wanted at all, the monthly
cost, and if the readers of Substack's network are worth a manual step for each
post.

## Follow-up work

Not filed as issues. Each one depends on a decision above.

- A feed per language, and a feed of the technical posts.
- A subscribe form on the site, and the Buttondown feed and template (recommendation 1).
- The missing fallbacks of section 4, in `feedContent`. They matter only for a full copy.
- A test import into Substack, and a test draft on dev.to, with the posts that the
  issue names.
