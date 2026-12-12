---
title: Speeding up things with Hammerspoon
description: Some things I've been doing with Hammerspoon to optimize my flow
tags: productivity, hammerspoon,
include_plotly: false
image: /images/prod-post-imgs/hammerspoon-logo.png
---

Lately, I have found myself feeling wanting to speed up some recurring tasks
that I do every day. For example:

- Looking at the open PRs my team has and open one of them.
- Switching to certain agent I was working with.
- Opening our Jira board, or my Google calendar, or a lot of other URLs I consult everyday.
- Logging into a certain AWS account, for a particular environment.
- Opening/focusing on my terminal.
- Opening WhatApp and message this particular person, or I want to focus
  Slack on a certain channel or on certain person.

And there are ways to do some of these; **`cmd + tab`**, having bookmarks in your
browser and others. But I want to avoid even having to partially type some of it.

I've been paying attention to those tasks I keep doing, that cost me typing and
intermediate context switches: I don't want **`cmd+tab`** to the browser, then focus
on the address bar, and type a little bit until I see the URL I want being
suggested. Instead, I want to immediately focus on the browser and have the
right URL opened in a few keystrokes. I even want to **focus** on that URL if it
was already open instead of opening a new one. Similarly, I want to send a WhatsApp message to
someone in particular, so instead of **`cmd + tab`**bing to the WhatsApp client, and
then searching for that person, either through **`cmd + f`** or some other way, I
want to do it in a few keystrokes. Essentially, I want to minimize the steps that
I need to do from when I think I need to do or look at something, and then getting to
it in the least number of keystrokes.

So I've been looking heavily into Hammerspoon and customizing my flow with it.

## Some basics

With the help of Claude (and sometimes Codex, not that it really matters for
something as simple as this), I started to grow a [Hammerspoon](https://www.hammerspoon.org/) setup. Hammerspoon
is an automation tool for macOS, that uses Lua as a scripting engine. So, for
the most part, I ask Claude/Codex what I want, I test it, and that's it.

So one of the first things I did was create a central menu for my job. I tap
**`ctrl+alt+cmd`** (the "meh" chord) **`+ x`** and that opens the following menu:

<img src="/images/prod-post-imgs/company-shortcut-menu.png" class="article-photo" alt="A Hammerspoon menu">

this menu stays open for 2 seconds, and the next letter I tap decides what happens
next (e.g. **`g`** opens the Enterprise Github menu)

<!-- ## Opening or focusing URLs in one go

One thing I wanted to do is to not open a new tab if there was already one with
that URL already opened. Firefox couldn't do this, so I ended up switching to
Brave, and with the help of osascript I was able to get this behavior.

TODO: add a gif with an example. -->

## AWS

At work we have a AWS setup where we have separate accounts per environment and
workload. So if I want to open, say, DynamoDB, for a particular workload and a
particular environment I first need to go to our login page which looks like this:

<img src="/images/prod-post-imgs/aws-ui-console.png" class="article-photo" alt="A AWS login console for multiple accounts">

Each section is a different AWS account, that could belong to a different
workload or environment. And then for each one, you select a
different role between a regular role and an elevated one. These details don't
matter much, what matters is that selecting the account goes through this kind
of process.

So instead of going over this page (and the number of workloads is large) to
find the right one, and then, select the AWS service I want, I created a sequence
of menus to do this (and a Brave plugin to click the right item in the previous
menu). The `[a]ws` option opens a sequence of selections which allow me to go
from "I need to check something on DynamoDB on prod with the elevated role" to
that in just a few seconds:

<img src="/images/prod-post-imgs/aws-dynamodb-playbackwl-dev.gif" class="article-photo">

(`playback` and `playbackwl` are the current workloads I'm working at, so the
menu I created is already filtered down).

## Enterprise Github

Also, as part of my work I need to check different things on our Enterprise
Github. The **`ctrl + opt + cmd + x -> g`** option opens the following menu:

<img src="/images/prod-post-imgs/gh-selector.png" class="article-photo" alt="A Hammerspoon menu for Enterprise Github">

the most interesting ones here are the ones for PRs. Making Hammerspoon use the
Github CLI, I can make searches for my PRs and sort them in particular orders.
E.g. my team open PRs:

<img src="/images/prod-post-imgs/ghe-team-pull-requests.gif" class="article-photo" alt="A Hammerspoon menu for my team's open PRs">

each one sorted according to whether I was assigned as a reviewer, whether I
commented or not, age, etc...

And, once again, when I select one of them, the browser opens or focuses it,
according to whether I had already opened it before.

TODO: show a gif opening the same PR that was open on a different tab?

## Chatting in a few keystrokes

For Slack I reserved **`ctrl+alt+cmd+s`**, it opens a menu with common channels
and contacts I DM to:

<img src="/images/prod-post-imgs/meh-s-slack-channel.gif" class="article-photo" alt="A Hammerspoon menu for Slack">

this focuses Slack on that channel / person.

Similarly, I reserved **`ctrl+alt+cmd+;`** for WhatsApp:

<img src="/images/prod-post-imgs/whatsapp-ma.gif" class="article-photo" alt="A Hammerspoon menu for WhatsApp">

## Agents

It wouldn't be a serious blog post in 2026 if I didn't talk about AI.
I'm using Herdr to organize my agents sessions. So I reserved **`ctrl+alt+cmd+[`**
to open a menu that lists the active agents in Herdr, and displays info such as
the harness, whether its waiting for my input, working, idle or they have unread
output. I select one of them and it opens Herdr focused on it:

<img src="/images/prod-post-imgs/herdr-agent-chooser.gif" class="article-photo" alt="A Hammerspoon menu for WhatsApp">

## Conclusions

The whole point of this was minimizing those intermediate steps that add friction
when I want to context switch quickly. I've been using this setup for more than
twom months, refining and extending it. It has connected my intentions with the
commands more directly and quickly, instead of using **`alt + tab`** and the
pointer. If you want to set up something similar, its very easy with the help
of Claude or your favorite assistant.
