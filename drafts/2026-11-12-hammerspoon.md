---
title: From thought to screen in a few keystrokes with Hammerspoon
description: How I replaced launchers, bookmarks and scrolling with Hammerspoon menus, with the manual way shown beside it
tags: productivity, hammerspoon
include_plotly: false
image: /images/prod-post-imgs/hammerspoon-logo.png
ai_assistance: |
  <p>This post used AI to improve its grammar and readability. I used some custom
     skills to record some of the GIFs and then censor them.</p>
---

This is how I used to open the DynamoDB console of one of our production AWS
accounts. Count the clicks and the scrolling:

<img src="/images/prod-post-imgs/aws-dynamodb-prod-playbackwl-manual.gif" class="article-photo" alt="Opening the DynamoDB console by hand: a launcher, a bookmark, a long list of AWS accounts to scroll through, and a search">

<div class="note">
<p class="aside-header"><strong>Side note</strong> <span class="clickable">(Click!)</span></p>

<div class="note-content">
What are the grey boxes above? just censoring sensitive stuff.
</div>
</div>

And this is how I do it now:

<img src="/images/prod-post-imgs/aws-dynamodb-prod-playbackwl-fast.gif" class="article-photo" alt="Opening the same DynamoDB console with a few keystrokes in a sequence of Hammerspoon menus">

Both recordings end on the same page. The second one takes about a third of the
time, and most of that is waiting for pages to load. I also don't have to scroll
or click anything on the way.

## Enter Hammerspoon

I do this with [Hammerspoon](https://www.hammerspoon.org/), an automation tool
for macOS that uses Lua as its scripting language. A small Brave extension helps,
but it is not the subject of this post.

I started to use it because I wanted to speed up recurring tasks like the one
above, tasks that I do every day. For example:

- Logging into a certain AWS account, for a particular environment.
- Looking at my team's open PRs and opening one of them.
- Switching to an agent I was working with.
- Opening our Jira board, or my Google calendar, or a lot of other URLs I consult every day.
- Opening/focusing on my terminal.
- Opening WhatsApp to message a particular person, or focusing Slack on a
  certain channel or person.

There are ways to do some of these: **`cmd + tab`**, browser bookmarks, and
others. But I want to avoid typing even part of a name.

I've been paying attention to the tasks I keep doing that cost me typing and
intermediate context switches. I don't want to **`cmd + tab`** to the browser,
then focus on the address bar, and type a little bit until the URL I want is
suggested. Instead, I want the right URL opened in a few keystrokes, and
if it is already open, I want to **focus** on that tab instead of opening a new
one. Essentially, I want to minimize the steps between thinking that I need to
look at something and getting to it.

## Some basics

I started to grow my Hammerspoon setup with the help of Claude (and sometimes
Codex, not that it really matters for something as simple as this). For the most
part, I ask Claude/Codex what I want, I test it, and that's it.

The chord **`ctrl + alt + cmd`** is known as "meh", so that is how I write it
from here on. This chord is the entry point for most of my shortcuts.

## AWS

One of the first things I did was create a central menu for my job. I tap
**`meh + x`** and that opens the following menu:

<img src="/images/prod-post-imgs/company-shortcut-menu.png" class="article-photo" alt="A Hammerspoon menu">

This menu stays open for 2 seconds, and the next letter I tap decides what happens
next (e.g. **`g`** opens the GitHub Enterprise menu).

At work we have an AWS setup where we have separate accounts per environment and
workload. So if I want to open, say, DynamoDB, for a particular workload and a
particular environment, I first need to go to our login page, which looks like this:

<img src="/images/prod-post-imgs/aws-ui-console.png" class="article-photo" alt="An AWS login console for multiple accounts">

Each section is a different AWS account for one workload and environment. For
each account, you select a regular role or an elevated one. The details don't
matter much. What matters is that you must find the right entry on this page
each time.

The number of workloads is large, so finding the right entry and then the AWS
service I want takes time. I created a sequence of menus that does this, and a
Brave extension that clicks the right entry on the login page. The `[a]ws`
option opens a sequence of selections that takes me from "I need to check
something on DynamoDB on prod with the regular role" to the DynamoDB console in
just a few seconds. That is the second recording at the top of this post. Here
is a slower take that shows each option:

<img src="/images/prod-post-imgs/aws-dynamodb-playbackwl-prod.gif" class="article-photo" alt="A sequence of Hammerspoon menus that opens DynamoDB in an AWS account">

(`playback` and `playbackwl` are the workloads I currently work on, so the
menu I created is already a filtered-down list.)

## Opening or focusing URLs in one go

One of the easy tasks to speed up with Hammerspoon is opening/focusing on apps.
I already have shortcuts that open a terminal and other apps, and Hammerspoon
focuses an app if it is already open. But I wanted the same for browser tabs:
focus on the tab if it's already opened in the browser, otherwise open a new tab
with it.

For example, I set up **`meh + k`** to open my Google Calendar:

<img src="/images/prod-post-imgs/calendar-new-tab.gif" class="article-photo" alt="A shortcut that opens Google Calendar in a new browser tab">

Firefox didn't support inspecting the tabs to focus if already open, so I ended
up switching to Brave, and with the help of `osascript` I was able to get this
behavior. Here the calendar is already open in a tab, but I am looking at a
different tab and then hide the browser. The same shortcut brings the browser
back, focused on the calendar tab, and the list of tabs stays the same:

<img src="/images/prod-post-imgs/calendar-existing-tab.gif" class="article-photo" alt="The same shortcut focuses the browser tab where Google Calendar is already open">

Most of the shortcuts and menus that follow open their URLs this way.

## GitHub Enterprise

As part of my work, I also check several things on our GitHub Enterprise.
**`meh + x`**, then **`g`**, opens the following menu:

<img src="/images/prod-post-imgs/gh-selector.png" class="article-photo" alt="A Hammerspoon menu for GitHub Enterprise">

The most interesting ones here are the ones for PRs. Hammerspoon calls the
GitHub CLI, so I can search for PRs and sort them in particular orders.
For example, my team's open PRs:

<img src="/images/prod-post-imgs/ghe-team-pull-requests.gif" class="article-photo" alt="A Hammerspoon menu for my team's open PRs">

They are sorted by whether I am an assigned reviewer, whether I have commented,
age, etc.

And when I select one of them, the browser opens it, or focuses its tab if it
is already open.

## Chatting in a few keystrokes

For Slack I reserved **`meh + s`**. It opens a menu with the channels and
people I message most:

<img src="/images/prod-post-imgs/meh-s-slack-channel.gif" class="article-photo" alt="A Hammerspoon menu for Slack">

Selecting one focuses Slack on that channel or person.

Similarly, I reserved **`meh + ;`** for WhatsApp:

<img src="/images/prod-post-imgs/whatsapp-ma.gif" class="article-photo" alt="A Hammerspoon menu for WhatsApp">

## Agents

It wouldn't be a serious blog post in 2026 if I didn't talk about AI.
I'm using [Herdr](https://herdr.dev), an agent multiplexer for the terminal, to
organize my agent sessions. So I reserved **`meh + [`** to open a menu that
lists the active agents in Herdr, and displays info such as the harness and
whether each one is waiting for my input, working, idle, or has unread output. I
select one of them and it opens Herdr focused on it:

<img src="/images/prod-post-imgs/herdr-agent-chooser.gif" class="article-photo" alt="A Hammerspoon menu for Herdr">

## Conclusions

The whole point of this was to remove the intermediate steps that add friction
when I want to context switch quickly. I've been using this setup for more than
two months, refining and extending it. It connects my intentions to actions more
directly and quickly than **`cmd + tab`** and the pointer do. If you want to set
up something similar, it's very easy with the help of Claude or your favorite
assistant.
