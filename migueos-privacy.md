---
title: Privacy Policy
description: The privacy policy of MigueOS, a personal app.
---

Effective date: 2026-12-27

This policy is for **MigueOS**, an app that Miguel Vilá González
runs on his own computer.

### Who can use the app

The app is for my personal use. It runs on my own computer. It has no hosted
backend and no user accounts.

### The data that the app reads and writes

- The app uses Google OAuth with the scope
  `https://www.googleapis.com/auth/calendar.events`.
- The app reads the events of my Google Calendar to show them in a calendar
  view.
- The app creates and updates the events that I link to tasks in the dashboard.

### Where the data goes

- The app stores the OAuth token and the calendar data only on my own computer.
- The app sends the calendar data to the Google Calendar API, and a small part
  of it to Claude, as the next section says. It sends the calendar data to no
  other place.
- The app does not send the data to a server that I operate.
- Apart from the data that the next section names, the app does not share or
  transfer the data that it receives from Google APIs to third parties.
- I do not sell the data, and I do not use it for advertising or to train AI
  models.

The use of data that the app receives from Google APIs adheres to the
[Google API Services User Data Policy](https://developers.google.com/terms/api-services-user-data-policy),
including the Limited Use requirements.

### The data that the app sends to Claude

The app has an MCP server that gives the data of the dashboard to
[Claude](https://claude.ai), the AI assistant of Anthropic, read-only. Claude
asks for the data when I ask it about my projects and my tasks. Each request
needs a token that only my Claude account has.

Of the data of Google Calendar, the MCP server sends only:

- The id of each event that I linked to a task, and its state: open, or closed
  with my answer to whether the work happened.
- The day and the project of each event that I confirmed.

It sends no title, no time and no description of an event.

### How to remove access and data

- You can revoke the access of the app at any time at
  [myaccount.google.com/permissions](https://myaccount.google.com/permissions).
- When I delete the local data of the app, all the stored data is removed.

### Contact

[miguelvilag@gmail.com](mailto:miguelvilag@gmail.com)
