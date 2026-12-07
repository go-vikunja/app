# Drafts for Vikunja's repositories

What the app needs from Vikunja's own projects, in one file: the texts of the pages on vikunja.io, which kolaente puts into [go-vikunja/website](https://github.com/go-vikunja/website), and the server changes that would close the gaps the decision log marks *Server:*, which go to the issues of [go-vikunja/vikunja](https://github.com/go-vikunja/vikunja/issues). The drafts follow in the order of their importance:

1. What blocks the release comes first: no build is distributed before the pages are published.
2. Then what signs users out or loses their changes: sessions, and writes that are duplicated, dropped or overwritten.
3. Then what shows stale or wrong data.
4. Then smaller errors and conveniences, and last what is optional.

Some gaps of the app can only be closed in Vikunja's server; the decision log marks them *Server:* in each topic's Limits, and the app works around them as far as a client can. Drafts 2 to 22 are written for Vikunja's maintainers; a gap that needs a private report to security@vikunja.io is not drafted here. Each names the decision-log topic it relates to, such as [Sessions](decisions.md#sessions). They are in the app's voice ("we" is the app's side) and cite the server's source at v2.8.0; line numbers refer to that tag unless a draft says otherwise. No draft has an upstream issue of its own; the related ones are linked in its text. Before a draft is sent, its claims are checked against the newest release and `main`, and a reproduction it contains is run against a fresh instance.

| # | Draft | Goes to | Why it ranks here |
|---|---|---|---|
| 1 | [The pages on vikunja.io](#the-pages-on-vikunjaio) | go-vikunja/website, through kolaente | The app and both store listings link them, and the release scripts refuse until they answer. |
| 2 | [Refresh token grace period](#refresh-token-grace-period) | a public issue | Mobile sessions end for good when one response is lost; also a 500 on SQLite. |
| 3 | [OAuth session lifetime](#oauth-session-lifetime) | a public issue | Users are signed out after a few days away, and the app cannot warn them. |
| 4 | [Idempotency keys](#idempotency-keys) | a public issue | A create whose answer was lost cannot be retried without a duplicate or a lost change. |
| 5 | [SQLite write locks](#sqlite-write-locks) | a public issue | Retryable lock errors arrive as plain 500s, even from a client that sends one request at a time. |
| 6 | [Conditional writes: #3392](#conditional-writes-3392) | a comment on the open issue | A queued edit overwrites a newer web edit. |
| 7 | [Comment writes and the export status](#comment-writes-and-the-export-status) | a public issue | A database error becomes 4015, so a queued comment edit is dropped without notice. |
| 8 | [Dangling cover attachment](#dangling-cover-attachment) | a public issue | A task becomes uneditable after its cover attachment is deleted. |
| 9 | [Kanban bucket delete and update](#kanban-bucket-delete-and-update) | a public issue | Deleting the leftmost bucket can strand its tasks; a bucket update resets omitted fields. |
| 10 | [Missing updated bumps](#missing-updated-bumps) | a public issue | The delta sync and the ETag miss several kinds of change. |
| 11 | [Removed tasks](#removed-tasks) | a public issue | A deleted task stays on the device until a project-by-project count finds it. |
| 12 | [Date filter bounds on SQLite](#date-filter-bounds-on-sqlite) | a public issue | Filters and the incremental sync lose a task whose date equals the bound. |
| 13 | [Push](#push) | a public issue | The phone learns of changes only at the next poll, 30 minutes or more later. |
| 14 | [WebSocket change events](#websocket-change-events) | a public issue | The socket carries no task or project changes. |
| 15 | [Follow state in task lists](#follow-state-in-task-lists) | a public issue | Reminders depend on the follow state, which only a single-task read carries. |
| 16 | [Unauthenticated rate limit](#unauthenticated-rate-limit) | a public issue | The socket and link-share sign-in share the 10-a-minute sign-in limit. |
| 17 | [Deleted link shares](#deleted-link-shares) | a public issue | A client cannot tell a deleted share from a failing proxy. |
| 18 | [Team admin role](#team-admin-role) | a public issue | The admin role can only be toggled; a team can lose its last admin. |
| 19 | [Filters that fail with 500](#filters-that-fail-with-500) | a public issue | A few filters pass validation and then answer 500. |
| 20 | [Trash and instance id in /info](#trash-and-instance-id-in-info) | a public issue | Small additions that replace guesses from the version string. |
| 21 | [Position thresholds in the docs](#position-thresholds-in-the-docs) | a public issue, optional | A docs request only. |
| 22 | [Bulk task updates: #4109](#bulk-task-updates-4109) | a note on a closed issue, optional | The fix has shipped; the note is for other client authors. |

[Partly reported](#partly-reported) lists the upstream reports that cover part of a gap, and [Not drafted](#not-drafted) what was left out on purpose.

## The pages on vikunja.io

The app's privacy policy, help page and legal notice belong on vikunja.io ([Releases](decisions.md#releases)). This part holds the drafts of their texts for kolaente; nothing here is prepared as a pull request for that repository. Until kolaente publishes them, the addresses that the app's About page and both store listings link lead to a policy without the app's section and to a missing help page, so no build is distributed before then ([store-listing.md](store-listing.md#the-website) lists the addresses).

The page drafts are in vikunja.io's voice: "we" is the Vikunja project, and the controller is the one vikunja.io's privacy policy names. They are English only, like vikunja.io, in US English and with the app's own labels as `app/lib/l10n/arb/app_en.arb` has them. They follow the former privacy policy and support page of the app, and the writing rules of the website's help pages (second person, short sentences, labels in bold, relative links).

| File in go-vikunja/website | Change | Linked by |
|---|---|---|
| `src/pages/privacy.md` | a new subsection "Mobile app" under "Individual processing activities / operations", after "Demo Version on try.vikunja.io"; the scope in "Controller"; the date in "Effective:" | the About page: `https://vikunja.io/privacy/#mobile-app`; the stores: `https://vikunja.io/privacy/` |
| `src/content/help/mobile.mdx` | a new help page, like `desktop.mdx` | the About page's "Help and bug reports", the stores' support and marketing URL: `https://vikunja.io/help/mobile`; Play's account deletion URL: `https://vikunja.io/help/mobile#delete-your-account` |
| `src/pages/imprint.md` | the scope sentence | the About page's "Legal notice": `https://vikunja.io/imprint/` |

The app and the stores link two anchors and a slug, so these keep their words: the heading "Mobile app", the heading "Delete your account" and the slug `mobile`.

### The privacy section

**Scope.** The "Controller" section names the websites the policy covers ("As operator of the websites https://vikunja.io, https://try.vikunja.io and https://community.vikunja.io …"). Add the downloads and the app there, for example:

```markdown
As operator of the websites https://vikunja.io, https://try.vikunja.io, https://dl.vikunja.io and https://community.vikunja.io, and as publisher of the Vikunja app for Android and iOS (see [Mobile app](#mobile-app)), …
```

**The subsection,** under `## Individual processing activities / operations`, after `### Demo Version on try.vikunja.io`:

```markdown
### Mobile app

This section covers the Vikunja app for Android, iPhone and iPad ("the app"), which we publish on Google Play and the App Store and as an APK file on GitHub and dl.vikunja.io. The rest of this privacy policy applies too, in particular [Controller](#controller) and [Rights of the data subject](#rights-of-the-data-subject).

In short:

- The app has no server of its own. Apart from the crash reports you allow (below), it sends your data only to the Vikunja servers you add, to a server named in a link to a shared project that you open in it, and to try.vikunja.io if you tap **Try the public demo**.
- The app contains no analytics, no advertising and no tracking. It sends us crash reports only if you allow it, and you can turn them off at any time.
- Apart from those crash reports, we receive nothing from the app about you or about how you use it. Your tasks reach us only if you use a server that we run: the public demo or Vikunja Cloud.
- Because of the app, we process personal data only when you download the APK from dl.vikunja.io, when the app stores give us statistics and crash reports, when you allow the app's crash reports, when you test a beta version, and when you contact us.

#### Your Vikunja server

Everything you see and enter in the app (tasks, projects, comments, attachments, your profile and your settings) comes from and goes to the Vikunja server you signed in to. Whoever runs that server is responsible for the data on it, and their privacy policy applies. If the server names one, the app shows it on the **Account** tab under **Server**.

- **The public demo:** if you tap **Try the public demo**, the app connects to try.vikunja.io, and [Demo Version on try.vikunja.io](#demo-version-on-tryvikunjaio) applies. Everyone shares the demo account, so don't enter personal data there.
- **Vikunja Cloud:** if your account is on Vikunja Cloud, we run your server, and the [terms of Vikunja Cloud](VIKUNJA-CLOUD-TERMS-URL) apply.

Like any app that connects to a server, the app sends your device's IP address with every request. It also tells the server the app's name, version and build, and the name and version of your device's operating system. The server can show these in your list of sessions.

The app uses encrypted connections (HTTPS). If a server can only be reached over unencrypted HTTP, the app reads only the server's public information until you allow the unencrypted connection. After that, anyone on that network can read what is sent, including the sign-in tokens. You can withdraw this permission in the server's connection settings.

Links in tasks and comments open in your browser or another app only when you tap them, and from then on that website's or app's privacy policy applies. The same goes for the app's own links to this privacy policy, the help page, the imprint, the source code on GitHub and the Vikunja documentation. The app sends those websites nothing. Images from other websites in descriptions and comments are never loaded.

#### Signing in

You sign in on your server's own sign-in page, which the app opens in your device's browser. The app never sees your password or your two-factor code. The server gives the app tokens for your session, which the app keeps in the device's secure storage (the Keychain on iOS, storage protected by the Android Keystore on Android). Creating an account, resetting or changing your password, changing your email address and deleting your account also happen on your server's web pages, which the app opens.

If you open a project that someone shared with you by link, the app signs you in as a guest and keeps the link and the guest's token in the secure storage. If the link has a password, the app asks for it. It keeps the password in the secure storage only if you check **Remember the password on this device**, and deletes it when you remove the guest access or when the server no longer accepts it.

#### Data on your device

So that the app works offline, it keeps the following in its own storage on your device:

- for each account, a copy of your projects, tasks and notifications, the attachments list, reactions and comments of tasks you opened, changes and uploads not sent yet, drafts of comments and descriptions, attachments you opened (cached for up to three days after their last use), and the images and profile pictures you saw (up to 100 MB, each kept for up to 30 days after its last use);
- the sign-in tokens, the shared links you opened as a guest with their tokens and the link passwords you chose to remember, and, if you set them up, your servers' access headers and client certificates, in the secure storage;
- the list of your accounts with server address, username and name, the connection settings, and your settings on this device.

The app sends none of this anywhere but to your server. It does not encrypt this data itself and relies on your device's encryption, so please use a screen lock. The app lock, if you turn it on, guards the screen, not the stored data.

When you sign out of an account or remove it, the app deletes that account's data, drafts, widget content, notifications and tokens from the device, and asks the server to end the session. Changes not sent yet are lost, and the app warns you first. A server's connection settings stay until you forget them, and the app offers to forget them when no other account uses that server. Deleting the app deletes its data. On iOS the system can keep the secure storage after the app is deleted, and the app clears it the first time it starts after being installed again. A session you never signed out of ends on the server once it has gone unused for the server's session lifetime, three days by default.

On Android, the app's data is excluded from backups and device transfers. On iOS, the copy of your tasks, the uploads not sent yet, your drafts and the widgets' content are excluded from backups, while your settings, the account list and the connection settings are part of the device's backup. The secure storage never moves to another device.

#### Notifications and widgets

The app creates reminders, due dates and activity from your server as notifications on your device, from its copy of your tasks. No push service is involved: nothing about your tasks passes through us, Google or Apple to reach your device. The home screen widgets, and on iOS the Lock Screen widgets, show what the app saved on your device after its last sync.

Notifications and widgets can show task titles on the lock screen and the home screen. You choose what they show on the **Account** tab under **App lock and privacy**.

#### Permissions

The app asks only for permissions that one of its features needs: network access; notifications; exact alarms (Android), so that reminders come on time; running after a restart and in the background, to plan reminders and sync; Face ID, fingerprint or screen lock, only for the app lock; the camera, for photos you attach or use as your avatar; the photos and files you pick in the system's picker or share to the app; adding to your photos (iOS), which the system asks for the first time you save an attachment there; and the local network (iOS), to reach a server at home or at work. The app has no location permission and never reads your device's location.

The app removes the location from photos and videos that you pick in the photo picker or take with the camera, from pictures that you pick as files, and on Android also from photos and videos that you share to the app, before it stores them for upload. If it finds a location that it cannot remove, it asks you before the upload and skips the file unless you choose to upload it anyway, for files you pick and files you share alike. Some locations the app does not find, and these stay in the file: on Android for example a location in a separate video track (action cameras, dashcams), the video of a motion photo, place names such as the city, a location in a camera maker's own metadata, and formats such as GIF, WebM or MKV. Other files that you pick as files, such as videos and documents, are uploaded unchanged.

#### Crash reports

If you allow it, the app sends a report to the Vikunja project's error tracking at Sentry (Functional Software, Inc.) when an error occurs or the app crashes, so that we can find and fix defects. The app asks you once after your first sign-in, and you can change your answer at any time on the **Account** tab under **App lock and privacy**. Until you allow it, the app sends no reports. When you turn them off, it stops at once and deletes the reports it has not sent yet. What you chose in the earlier Vikunja app is not carried over.

A report contains the error and where in the app it occurred, the app's warnings before it, the app's version, your device's model and the version of its operating system. Before a report leaves your device, the app removes server addresses, account details and anything else it recognizes as your data, such as IP addresses, file paths, tokens and email addresses, and it sends an error's own text only for kinds of errors whose text it can strip of your data. As the app recognizes your data by patterns, a rare error text may still carry a piece of it, such as part of a task's title. A report can contain the app's internal numbers of a task or a saved filter. Like every request, it reaches Sentry with your device's IP address, which Sentry does not store for us. Sentry processes the reports on our behalf, SENTRY-REGION, and we keep them for SENTRY-RETENTION days. The legal basis is your consent (Art. 6(1)(a) GDPR), which you can withdraw at any time with effect for the future by turning the crash reports off.

#### App stores, downloads and beta versions

Google Play and the App Store handle downloads, updates, ratings and diagnostics under their own responsibility (see the privacy policies of [Google](https://policies.google.com/privacy) and [Apple](https://www.apple.com/legal/privacy/)). Depending on your device's settings, they give us statistics and crash reports that do not tell us who you are. We use them to find and fix defects. The legal basis is Art. 6(1)(f) GDPR, and our legitimate interest is an app that works. They stay in the stores' consoles for as long as the stores keep them.

If you test a beta version through Google Play, Google does not tell us who you are; we see only the feedback you send through Google Play. If you test it through TestFlight on iPhone or iPad, we see what TestFlight shows us about you, such as your email address, and the feedback and crash reports you send. We use them only to run the beta (Art. 6(1)(b) GDPR) and remove you from the list of testers when the beta ends or you leave it.

If you download the APK file from GitHub, [GitHub's privacy statement](https://docs.github.com/en/site-policy/privacy-policies/github-general-privacy-statement) applies. If you download it from dl.vikunja.io, [Server log files](#server-log-files) applies.

#### Questions and bug reports

If you email us about the app, we use your address and message only to answer you, and delete them once your request is dealt with, unless the law requires us to keep them longer. The legal basis is Art. 6(1)(b) GDPR where your message concerns a contract with us, otherwise Art. 6(1)(f) GDPR, our legitimate interest being to answer messages sent to us. Issues in the app's repository on GitHub are public, and GitHub processes them under its own privacy statement. The app's **Support details** leave your device only if you share them yourself, and they never contain your tasks, names or passwords.

#### Your rights

You have the rights described under [Rights of the data subject](#rights-of-the-data-subject). To use them, write to [hello@vikunja.io](mailto:hello@vikunja.io).

We have no access to the data on your Vikunja server, unless it is a server we run, or to the data on your device. For the data on a server, contact whoever runs it. The data on your device you can delete yourself, by signing out, by forgetting a server's connection settings or by deleting the app.
```

Then the line `Effective:` gets the date the section is published.

Notes for kolaente:
- `VIKUNJA-CLOUD-TERMS-URL` is Vikunja Cloud's terms or data processing agreement; `vikunja.cloud/privacy` and `vikunja.io/terms` were 404 when this was drafted. Whether the app's texts name Vikunja Cloud as a server at all is yours to decide; without it, the Vikunja Cloud item and its mention in the short list go.
- The anchors `#controller`, `#rights-of-the-data-subject`, `#demo-version-on-tryvikunjaio` and `#server-log-files` are the headings of the policy as read when this was drafted. Whether "Server log files" covers dl.vikunja.io, and the legal bases and periods above, are yours to check. None of this is legal advice.
- **Crash reports** ([Diagnostics](decisions.md#diagnostics)): `SENTRY-REGION` is where Vikunja's Sentry organisation stores its data, for example "in the United States, under the EU Standard Contractual Clauses" or "in the EU", and `SENTRY-RETENTION` the project's retention. "Which Sentry does not store for us" holds once the project's "Prevent Storing of IP Addresses" is on ([beta.md](beta.md#what-kolaente-does)). Whether Sentry's data processing agreement covers the app, and whether the policy's existing Sentry section, written for try.vikunja.io, should name the app as well, are yours to check. A build without the project's key has no crash reports at all; the texts stay true for it.
- The earlier Vikunja app, which this app replaces on Google Play, also sends crash reports, traces, profiles and logs to Sentry if its user turned on **Enable Sentry** or said yes when it asked (off by default), and Play's Data safety declares them for it ([store-listing.md](store-listing.md#app-content)). Both apps send to the same Sentry project, and devices that never update keep sending the old app's reports, so either the section names them, for example "The earlier Vikunja app, which this app replaces, sends error reports to Sentry if you turned that on in its settings.", or you confirm that the policy's existing Sentry section covers them.
- The iOS parts assume that Vikunja's Apple account publishes the app: the scope sentence ("publisher of the Vikunja app for Android and iOS"), "which we publish on … the App Store", the App Store half of "give us statistics and crash reports" and the TestFlight sentences. Which Apple account publishes is still open ([Identity and scope](decisions.md#identity-and-scope), [Releases](decisions.md#releases)). If another account publishes, these sentences name that account as the App Store publisher and as the controller of the App Store statistics and the TestFlight testers' data. Until the account is decided, they can name Android only and leave out the App Store and TestFlight.
- The beta runs on Google Play's open testing track and TestFlight's public link. What App Store Connect shows of testers who join through a public link is to check before the first TestFlight beta.
- The help page's address and the beta's email address are in the app's other texts; if a maintainers' address for testers is set up, the section can name it beside hello@vikunja.io.

### The help page

`src/content/help/mobile.mdx`, which the website serves as `https://vikunja.io/help/mobile`:

```mdx
---
title: Mobile App
slug: mobile
description: >-
  Get the Vikunja app for Android and iOS, sign in to your server, work offline,
  get reminders and widgets, delete your account and report a bug.
---

The Vikunja app brings your tasks to your Android phone or tablet, iPhone and iPad. It keeps a copy of your projects and tasks on your device, so you can read and change them without a connection. Your changes go to your server as soon as it can be reached.

## Get the app

- **Android:** [Google Play](https://play.google.com/store/apps/details?id=io.vikunja.app). Without Google Play, install an APK from the [GitHub releases](https://github.com/go-vikunja/app/releases) or [dl.vikunja.io](https://dl.vikunja.io/app/): the one for your phone's processor, usually `arm64-v8a`, is much smaller than the one for every device. Each release lists the SHA-256 of every APK and that of the signing certificate. An APK installed this way gets no updates by itself, security fixes included.
- **iPhone and iPad:** APP-STORE-LINK

The app needs Android 7.0 or newer, or iOS 15 or newer, and a Vikunja server with version 2.3.0 or newer. It is free, without ads or in-app purchases.

To test new versions before they are released, join the beta on [Google Play](https://play.google.com/apps/testing/io.vikunja.app) or through TESTFLIGHT-LINK.

### Updating from the earlier Android app

The app replaces the earlier Vikunja app on Google Play and updates it. On its first start it fills in your server's address and tries to keep you signed in; if that does not work, sign in again. Your theme and language come along. Widgets you placed stay on your home screen: after you sign in, tap one to set it up again.

## Signing in

1. Open the app and enter your server's address, the one you open Vikunja with in your browser, for example `https://vikunja.example.com`.
2. Tap **Continue**. The app checks the server.
3. Tap **Continue to sign-in** and sign in on your server's page in the browser. Single sign-on works too. The app never sees your password.

If your server sits behind an access proxy that needs extra headers, uses its own certificate or asks for a client certificate, set that up under **Connection options** below the address field. Where your server allows it, **Create account** and **Forgot password?** open the server's own pages.

To open a project someone shared with you by link, without an account, paste the link into the address field or tap **Open a shared link**.

To add another account, on the same server or another one, tap **Add account** under **Accounts** on the **Account** tab.

### Try it without a server

Tap **Try the public demo** and sign in with username `demo` and password `demo`. Everyone shares this account, and the demo is reset regularly, so don't enter anything personal and don't delete the account.

## Working offline

After the first sync, lists, tables, timelines, filters, saved filters and search work offline. Checking off, creating and editing tasks, descriptions and their checklists, subtasks and relations, moving cards on a Kanban board, adding attachments and creating labels work offline too; they are sent when the server can be reached. A task you opened before shows its attachments, reactions and comments offline as they were then, with the time they were loaded, and the images you saw stay on your device for up to 30 days. Writing comments and reactions, deleting attachments, changing or deleting a label that is already on your server, managing projects, views and Kanban columns, teams and sharing need a connection.

While you are offline, a banner says so. On the **Account** tab, **Pending changes** shows how many changes are waiting, with **Send now**, and **Sync problems** lists the changes the server refused, which you can try again or discard. If you sign out while changes are waiting, they are lost; the app warns you first.

## Working through a list

Swipe a task to the right to check it off, or to the left to change its due date. With a screen reader, both are among the task's actions.

To change several tasks at once, touch and hold one of them, or choose **Select tasks** in the list's menu, then tap the others. The bar at the bottom checks them off, changes their due date or priority, moves them to another project or deletes them; each can be undone right after, a delete on Vikunja 2.8.0 and later. In a project sorted by hand, touching and holding a task moves it, so there use **Select tasks**.

**Reschedule** next to **Overdue** moves all overdue tasks at once: to today, tomorrow or next week, each keeping its time of day (moved to today, a time that has passed becomes the end of the day), or to one date and time you pick.

## Reminders and notifications

The app creates reminders on your device from its copy of your tasks, at each reminder and at the due time, so they come without a connection too. A task created on the web reaches your device with the next sync: about every 30 minutes on Android while the app is closed, and when iOS allows it on iPhone and iPad. Opening the app syncs at once.

On Vikunja 2.8.0 and later, reminders and due dates come for the tasks you follow: the ones you create or are assigned to, and those in projects you follow. To follow a task or stop its notifications, tap the bell at the top of the task (**Follow task** or **Unfollow task**), or choose **Follow project** in a project's menu; this needs a connection.

A reminder can be snoozed from the notification: for an hour or until tomorrow morning (at your default due time, else 9:00), on iPhone and iPad also for ten minutes.

The **Notifications** section of the **Account** tab sets, for each account, which notifications you get, and has **Send a test notification**.

## Widgets

On Android, add a Vikunja widget to your home screen; on iPhone and iPad with iOS 17 or newer, to the Home Screen or the Lock Screen. A list widget shows Today, the next days, Overdue, your favorites, a project, a label or a saved filter, and you can check tasks off right there. A second widget adds a new task. Widgets show what the app saved after its last sync.

To keep task titles off the lock screen, open **App lock and privacy** on the **Account** tab.

## Languages

The app uses your device's language when it has a translation, and English otherwise. To use another language for the app alone, tap **App language** under **Appearance** on the **Account** tab (on Android 13 or newer, and on iPhone and iPad), which opens your system's setting for it. The Vikunja community translates the app on [Crowdin](https://crowdin.com/project/vikunja); a language comes into the app once at least half of it is translated.

## Known limits

- The **Gantt** view is read-only. To change a task's dates, open the task.
- The app has no time tracking yet.
- Changing your password or email address, two-factor authentication, exporting your data and deleting your account happen on your server's web pages, which the app opens.
- There are no keyboard shortcuts yet.
- A yearly repeat is every 365 days, as Vikunja has no calendar year as a repeat, so it moves by a day after each 29 February.
- Vikunja sends no push notifications, so a reminder you add on the web reaches your device with the next sync.
- Comments, reactions and a task's attachments show offline only as they were when you last opened the task online; new ones load with a connection.
- A repeating task you check off while offline is hidden, and its reminders stay silent, until the app has synced with your server, which brings its next date.

## Troubleshooting

- **The app cannot reach your server:** open the address in your phone's browser. If the browser warns about the certificate, set up the server's certificate under **Connection options**. If the server answers only over unencrypted HTTP, the app asks before it uses it. If you typed the address without `https://` and the server answered only over HTTP, the app asks each time, as someone on the network may be blocking HTTPS; if your server really uses only HTTP, type the address with `http://`.
- **This server is too old:** the app needs Vikunja 2.3.0 or newer. Ask whoever runs the server to update Vikunja.
- **Reminders come late (Android):** allow exact alarms. The **Notifications** section of the **Account** tab shows **Reminders may be late** with **Allow exact alarms**.
- **No notifications:** if notifications are off for the app, the **Notifications** section says so, with **Turn on**. Then try **Send a test notification**.
- **A change does not show on the web:** look at **Pending changes** and **Sync problems** on the **Account** tab.
- **A widget shows old tasks:** open the app once; it updates the widgets after each sync.

### A server behind a sign-in proxy

If your Vikunja sits behind Authelia, Authentik, oauth2-proxy or another proxy that asks everyone to sign in first, the app's requests cannot pass it: they carry Vikunja's own token, not the proxy's cookie. Let the API through and keep the web pages behind the proxy. Vikunja checks every API request itself, and the app's sign-in runs through the web pages, where the proxy still asks first. Everything the app needs is under `/api/`.

- **Authelia:** a rule before your other rules for the domain, with `policy: bypass` and `resources: ['^/api/.*$']`.
- **Authentik** (proxy provider): add `^/api/.*` to **Unauthenticated Paths**.
- **oauth2-proxy:** `--skip-auth-route='^/api/'`.
- **Traefik with forwardAuth:** a second router for `Host(`tasks.example.com`) && PathPrefix(`/api/`)` with the same service and without the forwardAuth middleware.

The API also holds Vikunja's own password sign-in and, when it is open, registration: once `/api/` is let through, anyone who reaches your server can try a username and password there without passing the proxy. If the proxy was your only second factor, have everyone who signs in with a password turn on two-factor authentication in Vikunja's settings. If everyone signs in through OpenID Connect, you can turn off password sign-in (`auth.local.enabled: false`) and registration (`service.enableregistration: false`) in Vikunja's configuration.

A proxy that only checks a header, such as Cloudflare Access with a service token, works without this: add the header under **Connection options**.

## Delete your account

Your account lives on the Vikunja server you signed in to, not in the app. You delete it on that server, and the app takes you there:

1. On the **Account** tab, open **Account settings**.
2. At the bottom, tap **Delete account**. The app explains what happens; **Continue in the browser** opens your server's page, where you confirm. If your account has a password, the page asks for it.
3. Your server emails you a link to confirm. Three days after you confirm, the account is deleted. Until then the **Account** tab shows the date, with **Cancel deletion**.

On the web, do the same under [Delete account](/help/settings#delete-account) in the settings.

Vikunja deletes your account with all projects and tasks you own; what you shared with others passes to them. Whether the server keeps anything longer, for example in its backups, depends on whoever runs it. If the row reads **Not allowed by this server**, or no email arrives, ask whoever runs your server to delete the account. Please don't delete the shared account of the public demo.

### Removing an account only from your device

To keep the account on the server but remove it from the app, tap **Sign out** at the bottom of the **Account** tab, or **Remove…** beside an account under **Accounts**. As a guest of a shared link, tap **Remove guest access**. The app then deletes that account's data from your device. Changes not sent yet are lost, and the app warns you first.

Uninstalling the app deletes its data from your device, but not your account on the server. On iPhone and iPad the system can keep the secure storage (sign-in tokens, shared links with their tokens and remembered passwords, access headers and client certificates) after the app is deleted; the app clears it the first time it starts after being installed again.

## Report a bug

Open [a new issue](https://github.com/go-vikunja/app/issues/new/choose) on GitHub and pick the bug or the feature form. Questions are welcome in the [community forum](https://community.vikunja.io) and on [Matrix](https://matrix.to/#/#vikunja:matrix.org). Without a GitHub account, write to [hello@vikunja.io](mailto:hello@vikunja.io).

In the app, tap the version at the bottom of the **Account** tab to open **About the app**. **Support details** shows the versions and settings that help find a bug, and shares them when you tap **Share**, without your tasks, names or passwords.

Never send passwords or tokens. We will never ask for them.

## Report a security problem

Report it privately, by email to security@vikunja.io, never in a public issue. [Security](/security) has the PGP key, and the app's [security policy](https://github.com/go-vikunja/app/blob/main/SECURITY.md) has the details.

## Privacy and source code

The app has no server of its own and no ads or analytics, and it sends crash reports only if you allow them; whoever runs your server is responsible for the data on it. The [privacy policy](/privacy#mobile-app) has the details.

The app is open source under the MIT License, and its code is on [GitHub](https://github.com/go-vikunja/app). The name Vikunja and its logo are not covered by the license.
```

Notes for kolaente:
- `APP-STORE-LINK` and `TESTFLIGHT-LINK` wait for the Apple account that publishes the app; until then the iPhone and iPad line can say "Coming soon", and the beta line can name Google Play alone. The privacy section's iOS sentences wait for the same account (its notes above).
- The labels are the app's as of this draft. A later change of a label, of what works offline or of the supported versions changes this page too.
- Optional: a link to this page from `/install` or the features page, with the store badges.

### The imprint's scope sentence

In `src/pages/imprint.md`, the sentence that says which sites the imprint covers:

```markdown
This imprint is valid for vikunja.io, vikunja.cloud, console.vikunja.io and the Vikunja apps.
```

"The Vikunja apps" takes in the desktop app too; "and the Vikunja app for Android and iOS" covers only this one. This is kolaente's legal call.

## Refresh token grace period

**Where:** a public issue. **Decision log:** [Sessions](decisions.md#sessions), [Notifications and widgets](decisions.md#notifications-and-widgets).

**Title:** Refresh token rotation: short grace period for the previous token, and no 500 for a lost race on SQLite

````markdown
### Summary

Every refresh rotates the refresh token and commits before the response is sent, and the previous token stops working at once. If the response is lost after the commit, the client holds only a dead token and the session is gone. On SQLite, a refresh that loses a race against a concurrent refresh with the same token gets a 500 instead of a 401. Mobile clients are exposed to both. Proposal: accept the token that was just rotated away for a short window, answering with the same new token, and say so in `/info`. On SQLite, retry the refresh once on a busy error.

### Current behavior (v2.8.0, 6e788bf; same code path in 2.7.0 and on main)

- `RefreshSession` (`pkg/modules/auth/auth.go:414-489`) looks the session up by the token's hash (418-425). A miss becomes `ErrInvalidRefreshToken`, 401 code 16002. It then updates `last_active` (442), rotates (447-454) and commits (478). The handlers send the response only after that: `/user/token/refresh` (v1 `pkg/routes/api/v1/login.go:135-150`, v2 `pkg/routes/api/v2/auth_refresh.go:59-75`) and `/oauth/token` (`pkg/modules/auth/oauth2server/token.go:182-194`).
- `RotateRefreshToken` (`pkg/models/sessions.go:207-228`) swaps the hash with `UPDATE ... WHERE id = ? AND token_hash = <old>`. 0 rows becomes `ErrRefreshTokenAlreadyUsed`, 401 code 16004 (`auth.go:447-452`, `pkg/models/error.go:2919-2943`). Only the hash of the new random token is stored (`sessions.go:44, 79-86`), so the server cannot hand the same token out again.
- 16004 reaches only a loser whose lookup ran before the winner committed. A slower loser misses the lookup and gets 16002, the same answer as a dead token. The server's own test says so (`pkg/webtests/sessions_test.go:148-164`). `IsUnusableRefreshToken` (`auth.go:491-497`) already keeps the cookie in both cases, because the loser of a concurrent refresh must not clear the cookie the winner just set.
- On SQLite, `NewSession` opens a transaction (`pkg/db/db.go:610-620`). go-sqlite3 begins it as deferred, on a WAL database with `_busy_timeout=5000` (`db.go:456-459`). As far as we can tell from the source, the loser has read the row before the winner committed. Its first write (`UpdateSessionLastActive`, `auth.go:442`) then cannot upgrade that stale snapshot. SQLite reports `SQLITE_BUSY` ("database is locked"), which `busy_timeout` does not wait out, and the handler answers 500. A retry with the same token then gets 16002.
- On the official Docker images 2.3.0, 2.4.0 and 2.7.0 with SQLite, the previous token is refused right after a rotation. When several refreshes send the same token at once, the losers get 500 or 401 (16002 on 2.7.0, no code before), never 16004.

### Impact on clients

In a browser a lost refresh response is rare, and the web frontend now refreshes single-flight (f4bbe80). For an offline-first mobile app it is a normal event:

- The device switches networks (Wi-Fi to cellular, a tunnel, an elevator) between the server's commit and the response. The app still holds only the old token, and the next refresh gets 16002. The user has to sign in again in the browser, and changes made offline stay unsynced until then.
- iOS and Android give background work a fixed time budget, then suspend or kill the process. A refresh still in flight at that moment is committed on the server but never stored on the device, with the same result. So the app refreshes in the background only when plenty of time is left. It never refreshes from very short-lived contexts such as notification quick actions or home-screen widget updates, so those work only while the 10-minute access token is still valid.
- The app's foreground and background engines can refresh the same account at the same time, and they share no memory. Since 16002 means both "lost a race" and "dead token", the app has to keep re-reading its token storage for a while before it may decide the session has ended.
- On SQLite servers a 500 from the refresh endpoint has to be treated as a possible lost race, so a real server error and a race look the same.

The app already does what a client can: one refresh at a time, tokens stored before they are used, storage re-read after 16002 or 16004. None of that closes the gap between the server's commit and the response reaching the client. Only the server can close it.

### Proposal

1. **A grace period for the token that was just rotated away.** For a short window after a rotation (configurable, for example 30 s by default, 0 to turn it off), a refresh with the previous token succeeds. It returns *the same* refresh token that rotation issued, plus a fresh access token, without rotating again. The window ends early once the new token is itself used for a refresh. Outside the window nothing changes: 16002, or the 400 `invalid_grant` that open PR #4482 proposes for v2 `/oauth/token`.
   - Returning the same token instead of a new pair makes the replay idempotent. Two concurrent refreshes, or a retry after a lost response, all end with one valid token, whichever answer the client stores.
   - The server stores only the hash, so it needs a way to reproduce the token. One option is to derive the rotated token as `HMAC-SHA256(server-side secret, previous token)` instead of drawing random bytes, and to store the rotation time on the session (one new column). On a lookup miss, the server computes the candidate from the presented token, looks the session up by the candidate's hash, and accepts it if the rotation is inside the window. After the next rotation the candidate no longer matches, so only the immediately previous token can qualify. Keeping an encrypted copy of the issued token until the window ends would work as well.
   - The same check turns today's 16004 for a concurrent loser into a success, so the common race goes away for every client, the web frontend included.
   - Vikunja has no refresh-token reuse detection today, so no detection is lost. The trade-off is small: a stolen previous token works only inside the window, and only until the legitimate client refreshes again. Reuse detection could still be added later for replays after the window.
   - Other OAuth servers offer the same thing: Okta's grace period for token rotation, Auth0's reuse interval, Ory Hydra's refresh token grace period. RFC 9700 §4.14.2 describes rotation but does not address lost responses.
2. **No 500 for a lost race on SQLite.** In `RefreshSession`, when SQLite reports `SQLITE_BUSY`, run the refresh once more in a new transaction. The retry's lookup runs after the winner's commit, so it answers like a later loser on any database: a success with the grace period, 16002 without it. Mapping the busy error straight to 16004 would be riskier. The same error can come from unrelated write contention while the token is still valid, and a client that trusts 16004 would never send that token again.
3. **Let clients detect it.** Add the window to `/info` (v1 and v2), next to `concurrent_writes`, for example `"refresh_token_grace_period": 30` in seconds. If it is absent or 0, there is no grace period. A client that sees it can safely retry a refresh whose response was lost, with the same token, inside the window. The descriptions of the refresh endpoints could mention it too.

All three changes are backward compatible: existing clients only see refreshes succeed that used to fail.

### Alternatives

- **Fixing it only in the clients**, as the web frontend and the mobile app do today (one refresh at a time, storing tokens first, re-reading after 16002 or 16004): this narrows the gap but cannot close it. A response lost after the commit still ends the session.
- **Longer-lived access tokens** (`service.jwtttlshort`): fewer refreshes, the same risk on each one, and slower revocation.
- **An idempotency key on the refresh request, with the response cached:** the same effect as (1), but it still has to keep the issued token on the server, and every client has to send the key.
- **`_txlock=immediate` for SQLite:** refreshes would queue instead of failing, so the loser gets a clean 401. But it changes locking for every transaction opened with `NewSession`, which is a much broader change than this needs.
- **Rotating less often** (for example only when the token is older than some age): the gap is hit less often but stays, and part of the benefit of rotation is lost.

Related: forum topic https://community.vikunja.io/t/4552 (a concurrent refresh race in the web client), #2863 (fixed on the client by f4bbe80), #4482.

We're happy to test a build against the mobile app's session tests on SQLite and PostgreSQL.
````

## OAuth session lifetime

**Where:** a public issue. **Decision log:** [Sessions](decisions.md#sessions).

**Title:** OAuth: tell clients when a session ends, and allow a "stay signed in" session

````markdown
## Summary

A session created through the OAuth authorization code flow is always a short session. It ends `service.jwtttl` (72 h by default) after the last refresh. The OAuth token answer does not tell the client this lifetime. A client also cannot ask for a long (`service.jwtttllong`) session the way password login can with `long_token`. For a mobile app whose only sign-in path is OAuth, this means users are signed out after a few days away, and the app cannot reliably warn them before it happens.

## Current behavior (v2.8.0)

- The code exchange always creates a short session: `models.CreateSession(s, oauthCode.UserID, deviceInfo, ipAddress, false, nil)` ([token.go#L145](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/modules/auth/oauth2server/token.go#L145)).
- On each refresh, `RefreshSession` uses `jwtttl` unless the session is long. It refuses when `time.Since(session.LastActive) > maxAge` and otherwise moves `last_active` to now ([auth.go#L427-L442](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/modules/auth/auth.go#L427-L442)). The hourly cleanup cron deletes sessions by the same rule ([sessions.go#L250-L283](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/models/sessions.go#L250-L283)).
- Only password/LDAP login can ask for a long session (`long_token`, [auth_login.go#L94](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/routes/api/v2/auth_login.go#L94)). The OIDC web login ([auth_openid.go#L66](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/routes/api/v2/auth_openid.go#L66)) and the OAuth code exchange always pass `false`.
- `/oauth/authorize` has no parameter for a long session: `AuthorizeRequest` has no `scope` field ([authorize.go#L30-L37](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/modules/auth/oauth2server/authorize.go#L30-L37)), and the web page in front of it forwards a fixed set of parameters ([OAuthAuthorize.vue#L56-L63](https://github.com/go-vikunja/vikunja/blob/v2.8.0/frontend/src/views/user/OAuthAuthorize.vue#L56-L63)).
- The token answer contains `access_token`, `token_type`, `expires_in` and `refresh_token` ([token.go#L36-L41](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/modules/auth/oauth2server/token.go#L36-L41)). Its `expires_in` is `jwtttlshort`, the lifetime of the access token, not of the session.
- Neither `/info` ([info.go#L38-L61](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/routes/api/shared/info.go#L38-L61)) nor the session list reports the lifetime, and the list hides `is_long_session` ([sessions.go#L52](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/models/sessions.go#L52)). Only the browser's refresh cookie carries it, as its `Max-Age` ([auth_refresh.go#L67-L71](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/routes/api/v2/auth_refresh.go#L67-L71)).
- The defaults are 72 h for `jwtttl`, 30 days for `jwtttllong` and 600 s for `jwtttlshort` ([config.go#L385-L387](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/config/config.go#L385-L387)). Admins can change all three.

## Impact on clients

An offline-first mobile app keeps working for days without the server and syncs whenever it can. Today that leads to three problems:

- **The session ends after 3 days without a refresh.** The app refreshes in the background, but mobile platforms do not guarantee background runs. On iOS they may not happen for days, for example after the user swipes the app away. A user who does not open the app over a long weekend is signed out. Changes made offline stay queued, but nothing syncs until the user signs in again in the browser.
- **The app cannot warn at the right time.** To remind the user to open the app before the session ends, the app has to assume the default 72 h. With a shorter `jwtttl` the reminder comes too late, or after the session has ended. With a longer one it comes too early.
- **No "stay signed in".** On the web, users can tick "Stay logged in" and get a long session (30 days by default). App users have no such option, although a phone is where people most expect to stay signed in.

## Proposal

Two small changes, independent of each other and backward compatible. v1 and v2 both go through `Authorize` and `ExchangeToken`, so both versions get them.

1. **Report the session's idle lifetime in the token answer** of both grants:

   ```json
   { "access_token": "…", "token_type": "bearer", "expires_in": 600,
     "refresh_token": "…", "refresh_token_expires_in": 259200 }
   ```

   The value is the `maxAge` that `RefreshSession` already computes and that the cookie refresh already sends as `Max-Age`: `jwtttl`, or `jwtttllong` for a long session. Because the lifetime slides, the client's deadline is the time of the answer plus `refresh_token_expires_in`. Other providers use this field name too, GitHub Apps among them. Clients that do not know the field ignore it. Clients that do know it can tell the server supports it because the field is present.

2. **Let an OAuth client ask for a long session** with the `offline_access` scope:
   - The authorize page passes `scope` on to `POST /oauth/authorize` and asks the user ("Stay signed in on this device"), like the checkbox on the web login. Generic OAuth libraries often send `offline_access` by default, so the server should not grant it without asking the user.
   - If the user agrees, the authorization code remembers it, and the code exchange passes `isLongSession = true` to `CreateSession`. The existing refresh and cleanup code then works unchanged.
   - When a long session was granted, the token answer echoes `"scope": "offline_access"` (RFC 6749 §5.1). Together with (1), the client then knows exactly what it got.

   This fits the open OAuth-for-MCP work:
   - #4479 already ignores unknown scope values like `offline_access` and keeps requests without an MCP scope on the session path. Its new `scope` column on `oauth_codes` could carry `offline_access` too, if the code exchange then checks for MCP scopes instead of for any non-empty scope.
   - The consent screen from #4480 could hold the question. As written, it drops a scope without MCP values before it calls `/oauth/authorize`.
   - The metadata from #4482 could list `offline_access` in `scopes_supported`.

   A v2.8.0 server ignores the scope and returns a normal short session, so clients can always send it.

## Alternatives

- **Lifetimes in `/info`**, e.g. `auth.session_lifetime` and `auth.long_session_lifetime` in seconds. A client could explain the rule before sign-in, but would not know which kind its own session is. Useful as an addition to (1).
- **`expires_at` and `is_long_session` in `GET /user/sessions`.** The client finds its own session by the JWT's `sid` claim. This works, but costs an extra request after every refresh.
- **Inherit the browser session's choice.** `/oauth/authorize` is called with the browser's session, so the server could give the app a long session whenever that browser session is long. Clients would need no change, but the user cannot see this effect, and OIDC web logins are never long.
- **Make every OAuth session long.** This is the simplest change, but it changes behavior for all existing clients without anyone opting in.
````

## Idempotency keys

**Where:** a public issue. **Decision log:** [Outbox](decisions.md#outbox), [Projects](decisions.md#projects).

**Title:** Support an `Idempotency-Key` header on v2 writes, so a client can safely retry a create whose response was lost

````markdown
### Summary

When a create request reaches the server but the response never makes it back to the client, the client cannot tell whether the object exists. Retrying may create a duplicate. Not retrying may lose what the user did.

#3391 asks for a fix for task creation and #3395 asks for one for attachment uploads. This issue asks for one general mechanism that covers every v2 create, plus the updates that mark a repeating task done, which are not idempotent either. Happy to fold this into #3391 if you'd rather keep it in one thread. A commenter there already runs a relay just to add this header to `/api/v2` writes.

### Current behavior (v2.8.0)

- **The server assigns every id, and no create accepts a key or client identifier.**
  - The v2 creates are all plain POSTs:
    - `pkg/routes/api/v2/tasks.go:97` (`tasks-create`)
    - `task_bulk_create.go:34`
    - `task_duplicate.go:38`
    - `labels.go:61`
    - `task_attachments.go:73`
    - `task_comments.go:67`
    - `teams.go:59`
    - `projects.go:59`
  - The v1 PUT creates behave the same way.
- **`X-Request-Id` is only a correlation id.**
  - `pkg/routes/routes.go:156-160` reuses the header or generates one.
  - It goes into the logs and, through `pkg/routes/middleware/request_meta.go:28-44` and `pkg/events/request_meta.go:24-29`, into audit event metadata.
  - Nothing uses it to spot a repeated request.
- **Task UIDs can only be set over CalDAV.**
  - `pkg/models/tasks.go:135-136` declares the task `UID` as `json:"-"`.
  - `pkg/models/tasks.go:1181-1184` assigns it on create.
  - CalDAV does keep a client-chosen UID and refuses a second create with the same UID (`pkg/routes/caldav/listStorageProvider.go:596-611`). The REST API has nothing similar, and `tasks.uid` has no unique index.
- **Nothing else can be matched reliably either.**
  - Label titles are not unique (`pkg/models/label.go:70-83`), and neither are team names.
  - Attachments carry no content hash (#3395).
- **Marking a repeating task done is not idempotent.** Each Done moves the dates and reminders forward and reopens the task (`pkg/models/tasks.go:2119-2146`, `1956-1990`), so a repeated request skips an occurrence. Three writes reach this: `PUT /tasks/{task}`, `PUT /tasks/bulk` (`updateTasks`, `tasks.go:1796`) and a move into the done bucket (`pkg/models/kanban_task_bucket.go:150-157`).

### Impact on clients

An offline-first client queues the user's changes and sends them later. On mobile networks a request often reaches the server while its response is lost: a timeout, a switch between Wi-Fi and cellular, the OS suspending the app, or a reverse proxy answering 502/504 after the backend has already committed.

Because of this, the Vikunja mobile app currently has to:

- **Tasks:** never resend a task create that may have arrived. The app shows it as an unconfirmed create for the user to resolve by hand, and holds back every queued change that depends on it (edits, labels, uploads). A 5xx on a create is handled the same way, because the server may have committed before it failed.
- **Labels:** recover a lost label create by searching the user's labels for the same title created around the time of the attempt. This can adopt a label that was made on the web at the same moment.
- **Attachments:** recover a lost upload by matching name, size, uploader and time, then downloading the whole file again, up to 50 MiB, and comparing it byte for byte.
- **Duplicates and comments:** keep task duplication and comments online-only, because a lost response there cannot be told apart reliably.
- **Teams:** recover a lost team create by listing the user's teams of that name before and after the attempt. This can take a team made on the web at the same moment, and a team stored only after the lookup is still created twice.
- **Repeating tasks:** make sure the Done on a repeating task goes out only once, because a second one skips an occurrence.

Every client that retries has to write and maintain this kind of heuristic. It costs bandwidth, and it still has race windows.

### Proposal

The smallest change we can think of that stays backward compatible:

1. **Accept an optional `Idempotency-Key` header** on every v2 create and on the three writes that can mark a task done, following the IETF httpapi draft *The Idempotency-Key HTTP Header Field*. Endpoints that answer with a secret (login, token refresh, API and CalDAV token creation) are best left out, so no stored response holds a credential.
2. **Record the key in the same database transaction as the change.** Scope it to the authenticated user or link share plus the method and path, and store a fingerprint of the request, the status and the id of what was written:
   - A request that committed always leaves its key behind.
   - A request that rolled back leaves no key, so the client can simply retry it.
   - For multipart uploads, fingerprint the parts rather than the raw body, whose boundary may change between attempts.
   - v2 builds the response after `handler.DoCreate` commits, so the body can be stored right after the commit, or rebuilt from the stored id when it is missing.
3. **Handle repeated keys as the draft describes.**
   - Same key and same fingerprint: replay the stored status and body without writing again.
   - Same key with a different request: answer 422.
   - Same key while the first request is still running: answer 409.
4. **Keep keys for at least 24 hours,** and clean them up with the existing cron.
5. **Change nothing without the header.** v1 can stay as it is.
6. **Let clients detect support.** Add a field to `GET /api/v2/info`, next to `concurrent_writes`, for example `idempotency_key_ttl_hours: 24` (absent or 0 means unsupported). Also document the header in the OpenAPI spec.

With this in place, a client can resend any create or Done with the same key until it gets a definite answer, with no lookups and no risk of duplicates.

### Alternatives

- **A client-settable `uid` on the REST task create,** unique per project, plus a lookup by UID. A repeated create would get a 409 with the existing id. This reuses what CalDAV already does, but it covers tasks only and needs a unique index, which UIDs already stored twice would complicate. Labels, comments, attachments and teams would each need their own field.
- **Content hashes on attachments (#3395).** These would make upload recovery cheaper, but they don't help any other create.
- **Client-side lookups, as clients do today.** These are racy, can adopt an object someone else made, and cannot reliably tell comments or duplicated tasks apart.
````

## SQLite write locks

**Where:** a public issue. **Decision log:** [Servers](decisions.md#servers), [Sessions](decisions.md#sessions), [Outbox](decisions.md#outbox).

**Title:** SQLite: a write that loses the lock gets a plain 500 ("database is locked"), even from a client that sends one request at a time

````markdown
### Summary

On SQLite, the default `database.type`, a write request that overlaps another write fails at once with a generic 500. The server log shows `database is locked`. In the common case the 5 s busy timeout does not help, and the other writer is often the server's own async listener. A client cannot tell this retryable failure from a real server error. #2379 (closed) reported the Quick Add case. This ticket covers the general case and what it means for API clients.

### Current behavior (v2.8.0)

- **No immediate transactions.** The SQLite DSN is `path + "?_busy_timeout=5000&_journal_mode=WAL"` ([db.go#L459](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/db/db.go#L459), ephemeral: [#L425](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/db/db.go#L425)), so the driver uses its default deferred `BEGIN`. `db.NewSession()` opens such a transaction for writes ([db.go#L613-L619](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/db/db.go#L613-L619)).
- **The busy timeout cannot help once a transaction has read.** In WAL mode a transaction that has already read cannot wait for the write lock. SQLite skips the busy handler when a read transaction upgrades and returns `SQLITE_BUSY` at once, or `SQLITE_BUSY_SNAPSHOT` if another connection committed since the read. Almost every write handler reads first (permission check, load), so the 5 s timeout only helps transactions whose first statement is a write.
  - The comment at [db.go#L456-L458](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/db/db.go#L456-L458) assumes the timeout covers concurrent writers.
  - The listeners already retry for this reason ([listeners.go#L644-L647](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/models/listeners.go#L644-L647), [#L837-L840](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/models/listeners.go#L837-L840)).
- **The fix was dropped before 2.2.0 shipped.** The 2.2.0 changelog lists "Use immediate txlock for SQLite instead of MaxOpenConns(1)", but 98f2893 (#2336) removed `_txlock=immediate` again before that release. No release from 2.2.0 to 2.8.0 sets it.
- **The other writer is often the server itself.**
  - After an assignee, comment, attachment or relation change, `HandleTaskUpdateLastUpdated` bumps the task and project asynchronously, right after the commit ([listeners.go#L51-L59](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/models/listeners.go#L51-L59), [#L998](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/models/listeners.go#L998)). Task updates run `UpdateTaskInSavedFilterViews` ([#L61](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/models/listeners.go#L61)).
  - SQLite locks the whole database, so the client's next write a few ms later, to any task, can lose. Listeners are retried ([events.go#L158-L161](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/events/events.go#L158-L161)); HTTP requests are not.
- **The client gets a generic 500.** In v1 that is `{"message":"Internal Server Error"}` ([error_handler.go#L57-L58](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/routes/error_handler.go#L57-L58)). In v2 it is a problem+json 500 with the details stripped ([v2/errors.go#L141-L156](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/routes/api/v2/errors.go#L141-L156)). The transaction rolled back, so nothing was written, but the client cannot know that.
- **Refresh races give a 500.** `RefreshSession` reads the session, then writes ([auth.go#L414-L453](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/modules/auth/auth.go#L414-L453)). When two refreshes use the same token, the loser should get 401 code 16004 ([sessions.go#L207-L228](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/models/sessions.go#L207-L228)). On SQLite it never does: it gets the 500 when the two overlap, and 16002 otherwise.
- **`/info` reports `concurrent_writes: false` on SQLite** ([shared/info.go#L60-L61, #L161](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/routes/api/shared/info.go#L161)) and asks clients to send writes one at a time. That cannot cover the server's own listeners, CalDAV, or other devices and users.
- **The only switch for immediate transactions is the path, and it is fragile.**
  - `database.path: /data/vikunja.db?_txlock=immediate` becomes `…?_txlock=immediate?_busy_timeout=5000&…`. The driver parses everything after the first `?`, so `_txlock` reads as `immediate?_busy_timeout=5000` and the server does not start.
  - A trailing dummy key works: `?_txlock=immediate&_busy_timeout=30000&_x=`. The server's own `?_busy_timeout=5000` then becomes the value of `_x`, so this works only by accident.
  - With immediate transactions, a `Begin` that times out hits `log.Fatalf` in `NewSession` ([db.go#L617](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/db/db.go#L617)) and stops the server. Releases before 2.7 did this in our tests: a listener opened a second transaction while its first was still open and waited on itself (comment notifications in 2.3.0, the data export in 2.4.0 to 2.6.0). 2.7 and 2.8 have run our whole contract suite cleanly with it.

### Impact on clients

This is how it affects an offline-first mobile client that queues edits and replays them later:

- **Sending one request at a time does not avoid it.** The client replays its queue strictly in order, as `concurrent_writes: false` asks, and still meets these 500s. The typical case is "assign a user, then edit the task".
- **Edits get delayed or flagged.** A 500 cannot be told apart from a bug, so the client has to count it and back off. Edits that would succeed a second later are delayed by minutes, and some end up in front of the user as sync problems.
- **Creates become ambiguous.** After a 500 on a create, the client cannot resend blindly without risking duplicates, so it has to ask the user, although nothing was created.
- **Ambiguous refresh failures.** A 500 from the token endpoint can mean the refresh lost to another writer, so the token is still valid, or to a parallel refresh with the same token, so the token is gone. The client cannot tell which.
- **Testing needs a workaround.** Our contract tests can run their files in parallel against SQLite only with the path workaround above.

### Proposal

The smallest backward-compatible change:

1. Add `_txlock=immediate` to both SQLite DSNs ([db.go#L425](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/db/db.go#L425), [#L459](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/db/db.go#L459)). Writers then wait for the lock up to the busy timeout instead of failing.
   - The generic read handlers already use `NewReadSession` without a transaction ([handler/core.go#L72, #L112](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/web/handler/core.go#L72)), so the 2.2.0 concern that this serializes reads is much smaller now. Read paths that still open a transaction, such as CalDAV authentication ([caldav/auth.go#L56](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/routes/caldav/auth.go#L56)), would wait behind writers and could move to `NewReadSession`.
   - A path that opens a second transaction while its first is still open then always waits on itself until the timeout. Today that works as long as the outer transaction has not written. Nested `NewSession` calls need a check first; #2336 already removed one from CalDAV authentication.
2. Do not stop the process when `Begin` times out ([db.go#L617](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/db/db.go#L617)). Let the request fail with the answer from point 3.
3. Map `SQLITE_BUSY` and `SQLITE_LOCKED`, extended codes included, to 503 with `Retry-After: 1` and a new error code meaning "the database is busy, nothing was saved". Do this in both the v1 error handler and the v2 `huma.NewError` chokepoint.
   - There is precedent: 4037 `ErrDecodeBusy` already answers 503, and the rate limiter already sends `Retry-After`, which CORS exposes ([routes.go#L268](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/routes/routes.go#L268)).
   - With point 1 in place, the loser of a refresh race waits, then finds the token already rotated and gets 401 code 16002, as on PostgreSQL when the winner commits first. Telling that apart from a revoked token is a separate problem (rotation without a grace period).
4. Optional:
   - Real config keys, for example `database.sqlitetxlock` (default `immediate`) and `database.sqlitebusytimeout` (default 5000).
   - If `database.path` contains a `?`, merge its options with the server's (the user's values win) instead of appending a second `?`.

**How clients detect it:** clients see the new code on each response and retry without counting it as a failure. Older clients see a 5xx as before. `concurrent_writes` can keep its meaning. If you prefer a capability flag, a field in `/info` would let clients stop treating every SQLite 500 as a possible lock error.

### Alternatives

- **Retry the whole request on the server** on `SQLITE_BUSY`, since the transaction rolled back. This needs no locking change, but every handler would have to be safe to run twice, and the request body would need buffering.
- **Go back to a single connection** (`SetMaxOpenConns(1)`, as before 2.2.0). This serializes reads too, and nested sessions deadlock.
- **Only document the `database.path` workaround.** It is fragile: the second `?`, the dummy key, and `Begin` timeouts that stop the server.
- **Rely on clients sending one write at a time.** This cannot cover listeners, CalDAV or several devices.

**Related:**
- #2379
- https://community.vikunja.io/t/v2-5-0-could-not-send-task-comment-notification-database-is-locked/4739
- https://community.vikunja.io/t/notification-problems-since-2-5-0/4750
- Commits 26c0f71 and 98f2893, and #2336
````

## Conditional writes: #3392

[go-vikunja/vikunja#3392](https://github.com/go-vikunja/vikunja/issues/3392), "Feature request: support If-Match optimistic concurrency on task writes", is open and asks for `If-Match` on task writes, a 412 when stale and no change without the header. **Decision log:** [Outbox](decisions.md#outbox), [Descriptions, comments, attachments](decisions.md#descriptions-comments-attachments).

The comment adds what the issue lacks: the source at v2.8.0, Huma's autopatch already sending `If-Match`, the other resources whose reads send an ETag (a project read sends none on purpose, so projects are left out), and a way for clients to detect support.

````markdown
Adding the view of an offline-first mobile client, and what the source shows at v2.8.0 (`main` behaves the same).

**Current behavior**
- `GET /tasks/{task}` and the by-index read take `conditional.Params` and send `ETag: "<updated UnixNano>-<max permission>"` (`pkg/routes/api/v2/tasks.go:131-153` and `:163-196`, `pkg/routes/api/v2/types.go:88-102`).
- The PUT (`tasksUpdate`, `pkg/routes/api/v2/tasks.go:275-294`) and the DELETE (`tasksDelete`, `:296-307`) declare no conditional parameters, so an `If-Match` is ignored and a 412 can never happen. Their responses carry no ETag either (`singleBody`, `types.go:82-85`).
- PATCH is Huma's autopatch (`pkg/routes/api/v2/huma.go:137-138`, huma v2.40.0). Autopatch already forwards the client's `If-Match` to its internal PUT. When the client sends none, it sets `If-Match` to the ETag of its own internal GET (`autopatch/autopatch.go:433-446`). The PUT drops both.
- `Task.Update` locks the row (`pkg/models/tasks.go:434-468` → `lockTaskForWrite`, `:417-431`) and, without a field list, writes all editable task columns (`:1419-1434`, `:1769-1771`). The last write wins.

There is one more effect. Because the PUT writes all those columns, a PATCH that changes only `title` can restore an older value of another field. This happens when another write lands between autopatch's internal GET and its PUT. The `If-Match` that autopatch adds is meant to catch exactly that.

**Impact on an offline-first client**
A mobile app queues edits while offline and sends them later. Without a precondition:
- A queued write can't depend on the version the app last saw. We read the server's description and compare it before sending a queued change. A web edit that lands between that read and our write is still overwritten.
- Retrying after a lost response is unsafe for writes that are not idempotent. Each Done on a repeating task moves its dates and reminders on (`updateDone`, `pkg/models/tasks.go:2119`). If the first request arrived and only the answer was lost, a retry skips an occurrence. With `If-Match` the retry would get a 412 and the app could re-read. Today the app can't retry such a case safely and shows it to the user as a sync problem instead.
- A retried request that may already have reached the server can overwrite fields that a newer edit set in the meantime.

**Smallest change we'd suggest**
1. Add `conditional.Params` to the PUT of tasks. If possible, do the same for the other resources whose reads already send an ETag: labels, task comments, project views and saved filters. Autopatch then covers PATCH with no further work. DELETE could take the same check.
2. Check the precondition inside the write transaction, after the row lock, against the ETag built from the locked row (same format as the read). If it differs, answer 412 with a Vikunja error code.
3. Send the new ETag on a successful PUT. Autopatch copies the PUT's response headers into the PATCH response (`autopatch.go:450-454`), so PATCH gets it too. A client can then send several queued writes to one task in a row without a read in between.
4. Requests without `If-Match` keep today's behavior. The one exception is PATCH: autopatch's own `If-Match` would turn its GET-to-PUT race into a 412 instead of a silent revert.
5. Let clients detect support, for example with a flag in `/info` such as `conditional_writes: true`. The `If-Match` parameter on the PUT in the OpenAPI document would also show it.

This only helps if the ETag changes whenever a read would return something different. We'll raise that part separately.

**Alternatives**
- A version counter column, increased on every write and used as the ETag. It does not depend on the precision of `updated`.
- `If-Unmodified-Since` on `updated`. HTTP dates have one-second precision, so it is coarser, and `If-Match` is preferable.
````

The part raised separately is [Missing updated bumps](#missing-updated-bumps).

## Comment writes and the export status

**Where:** a public issue; the two points are unrelated and can also go as two issues. **Decision log:** [Outbox](decisions.md#outbox).

**Title:** Task comment update/delete turns database errors into 4015; v2 `/user/export` returns a `null` its schema does not allow

````markdown
## Summary

`TaskComment.Update` and `TaskComment.Delete` check the affected-row count before they check the error. When the UPDATE or DELETE statement fails, the client gets `404` with code `4015` ("This task comment does not exist") instead of a 5xx, even though the comment exists and a retry would probably work. v1 and v2 share this code.

A second, separate point: when there is no export, v2 `GET /user/export` answers `null`. The operation description says so, but the OpenAPI response schema does not allow it.

## Current behavior (v2.8.0, unchanged on `main`)

### Comment update and delete

[`pkg/models/task_comments.go#L188-L198`](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/models/task_comments.go#L188-L198) (Update):

```go
updated, err := s.
	ID(tc.ID).
	Cols("comment").
	Update(tc)
if updated == 0 {
	return ErrTaskCommentDoesNotExist{ID: tc.ID}
}

if err != nil {
	return err
}
```

[`Delete`, L132-L142](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/models/task_comments.go#L132-L142) uses the same order with `deleted`.

- When a statement fails, xorm returns `0, err`. The error is dropped, and the client gets `404` / `4015`.
- By that point the comment has already been found. The earlier checks are correct: a missing comment, or one on another task, gets `4015` from `getTaskCommentSimple`, and a non-author gets `403` (`canUserModifyTaskComment`, [`task_comment_permissions.go#L30-L49`](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/models/task_comment_permissions.go#L30-L49)). A `4015` that comes from the statement itself therefore means the comment existed a moment ago.
- MySQL: the DSN ([`pkg/db/db.go#L161`](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/db/db.go#L161)) does not set `clientFoundRows`, so `RowsAffected` counts only rows that changed. `updated` is a `DATETIME` with second precision. An update that sends the same text in the same second as the comment's last write therefore also affects 0 rows and becomes `4015`.
- The other row-count checks in `pkg/models` check `err` first, for example `LinkSharing.Delete` ([`link_sharing.go#L316-L322`](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/models/link_sharing.go#L316-L322)).

### v2 `GET /user/export` when there is no export

- [`pkg/routes/api/v2/user_export.go#L162-L181`](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/routes/api/v2/user_export.go#L162-L181) returns a nil body. Huma writes `200`, `Content-Type: application/json`, body `null`, which matches the description ("or null if none has been prepared").
- The 200 response schema is a plain `$ref` to the `UserExportStatus` object. Huma does not make struct pointers nullable, so the spec does not allow `null`.
- In the same state, v1 answers `{}` ([`api/v1/user_export.go#L181-L183`](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/routes/api/v1/user_export.go#L181-L183)).

## Impact on clients

An offline-first mobile client queues comment edits and deletes and sends them later. On a small SQLite instance, overlapping writes can make the statement fail with `database is locked`. `404` with `4015` is a final answer, so the client acts on it:

- **Queued edit:** the client concludes the comment was deleted elsewhere and drops the change. The user's edit is lost without any notice, and the server keeps the old text.
- **Queued delete:** "does not exist" means "already done", so the client removes the comment locally. It comes back on the next sync.

A 5xx would keep the change in the queue for a retry. Today the only way to tell the cases apart is an extra GET after every `4015`, which costs a round trip and can still race with other writes.

For the export: a client generated from `/api/v2/openapi.json` with strict decoding fails on the most common answer (no export yet). Hand-written clients need a special case, and it differs between v1 (`{}`) and v2 (`null`).

## Proposal

1. In `TaskComment.Update` and `TaskComment.Delete`, check `err` before the row count, so that database errors become a 500 as they do elsewhere. In `Update`, when 0 rows were affected, read the comment again: answer `4015` only if it is really gone, and otherwise answer 200, because the stored text already equals the text sent. The API shape stays the same. Clients can rely on this from the release that ships it, using the version in `/info`; no flag is needed.
2. Declare `null` in the 200 response of `user-export-status` and keep the wire format as it is. Huma's `nullable` tag does not support objects, so this needs an explicit response schema on the operation, for example `oneOf: [$ref UserExportStatus, {type: "null"}]`.

## Alternatives

- Add `clientFoundRows=true` to the MySQL DSN so that `RowsAffected` counts matched rows. This fixes the same-text case on MySQL but not the dropped error. It is also a global change, so other row-count checks would need a review.
- For the export: answer `204 No Content` when there is no export. This is cleaner, but it changes the wire format for existing v2 clients. Answering `{}` as v1 does is another option.
````

## Dangling cover attachment

**Where:** a public issue. **Decision log:** [Outbox](decisions.md#outbox).

**Title:** Deleting a task's cover attachment leaves a dangling `cover_image_attachment_id`, and every later update of the task fails with 4020

````markdown
## Summary

When the attachment that is a task's cover is deleted, the task keeps `cover_image_attachment_id` pointing at it. From then on every update of that task that does not change the cover is refused with `400`, code `4020` ("This attachment does not belong to that task."). That includes a v2 PATCH that only changes the title and a bulk update that does not name the cover. The task stays uneditable until an update clears the cover or sets it to another attachment of the task.

## Steps to reproduce (v2.8.0)

1. Upload an attachment `A` to task `T`.
2. `PATCH /api/v2/tasks/T` with `{"cover_image_attachment_id": A}`.
3. `DELETE /api/v2/tasks/T/attachments/A` succeeds.
4. `GET /api/v2/tasks/T` still returns `cover_image_attachment_id: A`.
5. `PATCH /api/v2/tasks/T` with `{"title": "x"}` returns `400`, code `4020`.

The same happens with `POST /api/v1/tasks/T` when the client sends the task back as it read it, and with `PUT /api/v2/tasks/bulk` (or v1 `POST /tasks/bulk`) with `fields: ["done"]`. In the bulk case one affected task fails the whole batch.

## Current behavior (references at v2.8.0)

- `pkg/models/task_attachment.go:586-626` (`TaskAttachment.Delete`) deletes the attachment row (597-602) and the file. It never touches `tasks.cover_image_attachment_id`, and it bumps the task's `updated` only through an asynchronous event, not at all when the file is already gone (607-609). The web UI's delete (`frontend/src/components/tasks/partials/Attachments.vue`, `deleteAttachment`) does not clear the cover either.
- `pkg/models/tasks.go:1653-1668` rejects any non-zero cover that has no matching `task_attachments` row, even when the request does not change the cover. The error is defined in `pkg/models/error.go:1523-1549` (code 4020, HTTP 400).
- v1 `POST /tasks/{id}` and v2 `PUT /tasks/{task}` (`pkg/routes/api/v2/tasks.go:275-294`) are full replaces (`Task.Update`, `tasks.go:1390-1392`, `fields == nil`). The v2 PATCH is synthesised by Huma AutoPatch (`pkg/routes/api/v2/huma.go:137-138`) as GET, merge, PUT. So the PUT gets the stored dangling id back, even when the patch only sets the title.
- A bulk update keeps the stored cover when `fields` does not name it (`tasks.go:1501-1503`), and the same check then refuses it (`updateTasks`, `tasks.go:1796-1821`).
- Only a request that sets the cover to 0 (`tasks.go:1764-1767`) or to another attachment of the task gets through. A v1 full replace that leaves the field out also gets through, but only because it clears the cover without saying so.

## Impact on clients

- Every client has to know about this, or the task becomes uneditable. The error says the attachment "does not belong to that task", so it points at the user's edit and not at the real cause.
- An offline-first client queues edits and sends them later. If another client deleted the cover attachment in the meantime, every queued change to that task (title, done, due date and so on) comes back as a 400, which normally means the change itself is invalid. The client then has to drop the user's change or keep it stuck in its queue.
- The workaround is to tell a dangling cover apart from a genuine 4020, add `cover_image_attachment_id: 0` to a change that never meant to touch the cover, and send it again.
- A bulk action such as "mark these 20 tasks done" fails for all of them because of one.

## Proposal

Two small changes, with no change to the API shape:

1. In `TaskAttachment.Delete`, in the same session and right after the row delete (before the early `return nil` for a missing file at lines 607-609), clear the cover if it pointed at this attachment:
   `UPDATE tasks SET cover_image_attachment_id = 0, updated = <now> WHERE id = ? AND cover_image_attachment_id = ?`.
   Bumping `updated` matters. Clients that sync by `updated`, or revalidate with the v2 ETag (built from `task.Updated`, `pkg/routes/api/v2/tasks.go:152` and `:188`), would otherwise not see the change. If webhooks should see it too, dispatch the usual task-updated event.
2. In the update path, validate the cover only when the request changes it: `t.CoverImageAttachmentID != 0 && t.CoverImageAttachmentID != ot.CoverImageAttachmentID`. This also unblocks tasks that are already in this state, and an update that does not touch the cover always works.

Both are backward compatible. (2) only lets through requests that fail today. (1) only adds a side effect to deleting the attachment that is the cover, a delete that today leaves the task broken.

## Alternatives

- Instead of (2), a one-time migration that sets `cover_image_attachment_id = 0` where no matching attachment exists. Together with (1) this repairs existing data and keeps the strict check.
- Return `0` on read for a dangling cover. A PUT or PATCH echo would then clear it, but the database stays inconsistent and the delete itself stays wrong.
- Refuse deleting an attachment that is the current cover (for example with 409) until the cover is cleared. This is simple on the server, but it moves the work to every client and changes how the web UI behaves today.

Thanks for looking into this!
````

## Kanban bucket delete and update

**Where:** a public issue. **Decision log:** [Projects](decisions.md#projects).

**Title:** Kanban: deleting the leftmost bucket can leave its tasks in no bucket; a bucket update resets an omitted limit or position

````markdown
## Summary

Two small problems with kanban buckets, both in `pkg/models/kanban.go`:

1. **Delete.** Sometimes no other bucket is the view's default: none is set, or the deleted bucket is the default and the server clears it. In that case the tasks move to the leftmost bucket. But the server picks that bucket before the delete runs. When the deleted bucket is itself the leftmost one, its tasks are "moved" into the bucket being deleted. They end up in no bucket and disappear from the board. On a new board, this is what happens to the tasks in "To-Do" when you delete it.
2. **Update.** A bucket update replaces `title`, `limit` and `position` together. There is no partial update. The answer is the request body, not the stored bucket.

## Current behavior (v2.8.0)

### Delete

- `Bucket.Delete` (`pkg/models/kanban.go:377-429`) first clears the default if the deleted bucket is the default (397-399). It then calls `getDefaultBucketID` (88-103). With no default, that function takes the first bucket by `position asc, id asc` from the view's buckets, and the bucket being deleted is still among them. The tasks are then reassigned (417-421) and the bucket row is removed (427).
- If the deleted bucket is the leftmost one, the reassignment writes the bucket's own id back. The `task_buckets` rows then point to a bucket that no longer exists.
- `GetTasksInBucketsForView` only queries existing buckets (165-172, `bucket_id = <id>` at 239), so these tasks are missing from every kanban read. They still show in the list and table views. They come back to the board only when something moves them:
  - a move into a bucket (v1 `POST` or v2 `PUT .../buckets/{id}/tasks`)
  - marking them done when the view has a done bucket
  - a move to another project
- A common trigger: `createDefaultKanbanBuckets` (`pkg/models/project_view.go:460-492`) makes "To-Do" (position 100) both the default and the leftmost bucket. Deleting it while it holds tasks strands them.
- The web UI has no guard against this (`frontend/src/components/project/views/ProjectKanban.vue:683-693`).
- The v2 description of `buckets-delete` says the tasks move to the view's default bucket (`pkg/routes/api/v2/buckets.go:75`).
- `TestBucket_Delete` (`pkg/models/kanban_test.go:157`) only deletes a bucket that is not the leftmost.

Steps to reproduce:

1. Create a project. Its Kanban view has To-Do (the default), Doing and Done.
2. Create a task. It lands in To-Do.
3. Delete To-Do.
4. The board now shows Doing and Done, and the task is in neither. The List view still shows it.

### Update

- `Bucket.Update` (`kanban.go:351-361`) writes `Cols("title", "limit", "position")` from the request body. `title` is required (`valid:"required"`, checked in v1 and in v2's `Register` wrapper). An omitted `limit` or `position` is stored as 0, which removes the limit and moves the bucket to the front.
- The routes:
  - v1: `POST /projects/{p}/views/{v}/buckets/{b}` (`pkg/routes/routes.go:703`).
  - v2: `PUT` (`buckets.go:63-70`), documented as a replace.
- v2 has no `PATCH` for buckets. Buckets have no read-one route, so AutoPatch skips them (`buckets.go:36-41`).
- Both versions answer with the decoded request (`pkg/web/handler/update.go:62`, `buckets.go:139`):
  - `count` is 0.
  - `created_by` is null.
  - `created` is whatever the client sent.
- The web works around this by merging the cached bucket into every update (`ProjectKanban.vue:517-526`).

## Impact on clients

- **Avoiding stranded tasks.** A client needs two separate, non-atomic requests: make another bucket the default, then delete. If the delete fails, it also has to put the old default back.
- **Permissions.** Setting the default is a project view update, which needs admin (`project_view_permissions.go:56-72`). Deleting a bucket only needs write (`kanban_permissions.go:59-98`). So a member or link share with write but not admin permission cannot set the default. They can still move every task out of the column first, but that has drawbacks:
  - it takes one request per task and is not atomic
  - the target column's limit can block it
  - moving tasks into the done bucket marks them done

  Otherwise the client either lets them strand tasks or turns off Delete for that column. Our offline-first mobile app turns it off, and this is the one place where these users get less than they do on the web.
- **Detection.** Stranded tasks are in no board read. A client cannot notice or repair them without listing all tasks of the project and comparing.
- **Updates.** A client that changes one field still has to send all three. So it reads the buckets right before each update, which is an extra round trip on a mobile connection. It can still lose a concurrent edit, for example a rename on the web while the app moves the column. An app that queues edits while offline cannot safely send a stale full bucket at all.
- **Update answer.** A client cannot use the answer in place of the bucket: its `count`, `created` and `created_by` are wrong, so the client has to keep its own values or read again.

## Proposal

1. **Delete.** Pick the fallback from the remaining buckets only. For example, pass the deleted id to `getDefaultBucketID` and add `id != ?`, or remove the bucket row before looking up the fallback. Tasks then go to the default if that is another bucket, otherwise to the leftmost remaining one.
   - Optionally store that bucket as the new default. A cleared default already resolves to the leftmost bucket for new tasks, but repeating tasks only go back to a stored default.
   - A small migration could move existing `task_buckets` rows whose bucket no longer exists into their view's default (or leftmost) bucket.
   - There is no API change. Clients can detect the fix by version. If you prefer an explicit signal, a boolean in `/info` (e.g. `kanban_delete_keeps_tasks`) would work.
2. **Update.**
   - Add a read-one route for a bucket: `GET /projects/{p}/views/{v}/buckets/{b}`, with read access. That lets AutoPatch add a merge-patch `PATCH` on v2, as it does for other resources. Clients can detect it from the `PATCH` operation in `/api/v2/openapi.json`, or fall back when they get a 405.
   - After `Update`, re-read the bucket and return the stored one, with `count` and `created_by`. The shape stays the same, so this is backward compatible.

## Alternatives

- **Delete:** refuse to delete the fallback bucket while it holds tasks (412, as for the last bucket). Or accept a target bucket on the delete (`?move_tasks_to=<id>`). Both need client changes, and the second adds to the API.
- **Default bucket:** let write members set the view's default bucket, so every user can do the two-step workaround.
- **Update:** keep the fields that a v1 POST or v2 PUT leaves out (pointer fields or a presence check) instead of adding a PATCH. This is simpler for clients but changes what PUT means.
- **Concurrency:** accept `If-Match` (or the last `updated`) on bucket updates and answer 412 when the write is stale.
````

## Missing updated bumps

**Where:** a public issue. **Decision log:** [Sync](decisions.md#sync), [Outbox](decisions.md#outbox), [Projects](decisions.md#projects), [Descriptions, comments, attachments](decisions.md#descriptions-comments-attachments).

**Title:** Task `updated` (and the v2 task ETag) misses position/bucket moves, reactions, the other side of a relation and access-cleanup assignee removals

````markdown
### Summary

Clients sync incrementally with `filter=updated > <cursor>` or revalidate `GET /api/v2/tasks/{id}` with `If-None-Match`. Both depend on a task's `updated` changing whenever the data a task read returns changes. In v2.8.0 several writes change that data without touching `updated`. Bumps for sub-entities do happen, but they come asynchronously and at whole-second precision. So a delta sync can miss a change for good, and a conditional read can answer 304 with stale data.

### Current behavior (all references at v2.8.0)

These writes leave `tasks.updated` unchanged:

1. **Position changes and Kanban bucket moves**, unless the move toggles `done`. `TaskPosition.Update` (`pkg/models/task_position.go:363-381`) and `TaskBucket.Update` → `updateTaskBucket` (`pkg/models/kanban_task_bucket.go:97-240`, `257-285`) write only `task_positions` / `task_buckets` rows. Both dispatch `TaskUpdatedEvent`, but none of its listeners bumps `updated` (`pkg/models/listeners.go:49,61`). `RecalculateTaskPositions` (`task_position.go:383-492`) rewrites the positions of a whole view the same way. View task lists (which carry `position` and `bucket_id`) and task reads with `expand=buckets` therefore return a different body with the same `updated`.
2. **Reactions.** `Reaction.Create` / `Delete` (`pkg/models/reaction.go:156-212`) only insert or delete the row. No event is dispatched and nothing is bumped, yet `expand=reactions` shows the reactions.
3. **The other side of a relation.** `create` inserts both edges (`pkg/models/task_relation.go:284-305`) and `Delete` removes both (`466-501`). But `TaskRelationCreatedEvent` / `TaskRelationDeletedEvent` carry only `rel.TaskID` (`309`, `498`), so `HandleTaskUpdateLastUpdated` bumps only that task and its project. The other task's `related_tasks` changes without a bump.
4. **Assignees removed by the access cleanup.** When a user loses access to a project, `deleteUserDataInProjects` (`pkg/models/project_access_cleanup.go:105-138`) bulk-deletes their `task_assignees` rows. No event is dispatched and no task is bumped.

Bumps that do happen are late and coarse:

5. Comment, assignee, attachment and relation changes bump `updated` only from the async listener `HandleTaskUpdateLastUpdated` (`listeners.go:51-59`, `988-1058`), after the request's transaction has committed. The queue is an in-memory GoChannel (`pkg/events/events.go:97-177`), so the bump is lost if the server restarts before the handler runs or the handler runs out of retries.
6. `updated` is `xorm:"updated not null"` with no length (`pkg/models/tasks.go:159`). xorm writes it as `2006-01-02 15:04:05`, so it stores whole seconds only.

The ETag:

7. `conditionalReadResponse` (`pkg/routes/api/v2/types.go:94-102`) builds the ETag from `updated.UnixNano()` and the permission only. It does not depend on `expand` or `format`. So in all the cases above, for two edits within the same second, and for the same task read in a different `expand` or `format`, a conditional read returns `304 Not Modified` with stale or different data.

(On v2.7.0 an attachment upload did not bump `updated` at all, because the upload handlers never called `events.DispatchPending`. 2.7.1 fixed this ("Dispatch events after uploading attachments"). Uploads now bump `updated`, but asynchronously as described in 5.)

### Impact on clients

For an offline-first mobile client that keeps a local copy and syncs deltas:

- The delta never sees reorders or Kanban moves made on another device or by another user. The only way to catch them is to re-read every board, which a phone on mobile data cannot do often. In practice they appear only at the next full resync (the mobile app runs one daily).
- If A is set to "blocks B", B never shows up in a delta. Other devices show B without the relation until a full resync.
- A user removed from a project still appears as an assignee on other members' devices until a full resync.
- Reactions cannot be cached for offline use and must be read live.
- Because bumps are late and have second precision, every delta has to re-read an overlap window (the app uses 120 s). A bump that was lost is never recovered.
- A client cannot trust a 304 for a task read with `expand=…` or `format=…`, so the ETag saves nothing there.

### Proposal

Small, backward-compatible steps, most valuable first:

1. **Bump `updated` inside the write transaction** for every change that a task read shows. Call `updateTaskLastUpdated` (and `updateProjectLastUpdated` for the CalDAV ctag) directly in the comment, assignee, attachment, relation and reaction write paths, and for both tasks of a relation. In `deleteUserDataInProjects`, bump the affected tasks before the delete, for example `UPDATE tasks SET updated = ? WHERE project_id IN (…) AND id IN (SELECT task_id FROM task_assignees WHERE user_id = ?)`. This form avoids a subquery on `tasks`, which MySQL rejects in an `UPDATE tasks`. Bump those projects too. The async listener is then no longer needed for these events. The API shape does not change.
2. **A per-view change marker for positions and buckets.** Add a timestamp such as `positions_updated` (name up to you) to `project_views`. Set it in the same transaction on every write to that view's `task_positions` / `task_buckets`: position update, recalculation, bucket move, done-bucket routing and saved-filter view refresh. The project list already embeds each project's views, so a client sees all markers in one call and re-reads only the boards whose marker changed. This also avoids bumping hundreds of tasks when positions are recalculated.
3. **Derive the ETag from the response.** Hash the serialized body plus the permission so that expands, the format and same-second edits are covered. `If-Modified-Since` can keep using `updated`.

**Detection:** add a flag to `/info`, for example `"task_updated_complete": true` and `"view_positions_updated": true`. Clients can then drop their workarounds only on servers that have the fix.

### Alternatives

- **Also bump the task's `updated` on position and bucket moves.** Clients would need no new field, but a single drag that triggers a recalculation would bump every task in the view and make the next delta that much larger.
- **Store `updated` with sub-second precision** (column length plus a migration). This makes collisions rarer but does not fix missing or late bumps.
- **A general change feed** (`/changes?since=<sequence>` with a monotonic sequence). It would solve all of the above, but it is a much bigger change.
````

## Removed tasks

**Where:** a public issue. **Decision log:** [Sync](decisions.md#sync), [Tasks](decisions.md#tasks).

**Title:** API: list tasks deleted since a given time (REST counterpart of CalDAV sync-collection's deletions)

````markdown
### Summary

REST clients can fetch changes with `filter=updated > <last sync>`, but there is no way to learn which tasks were deleted since then. CalDAV already handles this per project (`GetDeletedTasksSince`, used by sync-collection). A small REST endpoint that returns only ids and is built on the existing `deleted_at` column would let offline clients drop deleted tasks without re-reading whole projects.

### Current behavior (v2.8.0)

- `DELETE /tasks/{id}` soft-deletes the task. It sets `deleted_at` and moves the project's `updated` (`pkg/models/tasks.go:2251-2308`). The task is purged after 30 days (`pkg/models/task_delete_cron.go:33`, `:46`), or right away by a permanent delete or by emptying the trash (`pkg/models/task_trash.go:171`, `:288`).
- Regular task reads skip trashed rows, so `GET /tasks` with `updated > X` never returns a deleted task.
- The only "deleted since" query is `GetDeletedTasksSince` (`pkg/models/tasks.go:2430-2443`). Only CalDAV sync-collection uses it, one project per request. Its tokens become invalid after a user permanently deletes a task or empties the trash (`last_purged_at`, `pkg/models/task_trash.go:175-179`, `pkg/models/project_purge.go:25-44`) or after 30 days (`pkg/routes/caldav/sync_collection.go:184-198`).
- `GET /api/v2/tasks/deleted` is built for the trash page. It covers only projects the caller can write to, leaves out archived projects and link shares, has no `since` filter, and returns full task objects (`pkg/models/task_trash.go:187-205`, `:214`; `pkg/routes/api/v2/task_trash.go:35-42`). A read-only member never sees a delete there.
- A task moved into a project the caller cannot read leaves no trace either. Only the new project's `updated` moves (`pkg/models/tasks.go:1791`).
- Changes at the project level already show up when a client diffs `GET /projects?is_archived=true`, so they need nothing new:
  - A trashed, purged or unshared project drops out of that list (`pkg/models/project.go:1461-1469`, `pkg/models/project_trash.go:49`, `:141`, `pkg/models/project_users.go:168`, `pkg/models/project_team.go:182`, `pkg/models/team_members.go:129`).
  - A project restore bumps `updated` on every task in it, and a task restore bumps that task (`pkg/models/project_trash.go:448`, `pkg/models/task_trash.go:150`).
  - Archiving, un-archiving and new shares bump only the project (`pkg/models/project.go:1227-1232`, `:1528-1555`, `pkg/models/project_users.go:124`, `pkg/models/project_team.go:134`), and `GET /tasks` leaves archived projects out (`pkg/models/task_collection.go:220-229`, `pkg/models/project.go:657-659`). A client reads such projects whole, which is fine.

### Impact on clients

An offline-first mobile app keeps a local copy and has to remove whatever the server removed. Today the only way to do that is counting:

- The app fetches each project's total, compares it with the local count, and walks every project that differs, page by page, to find the missing ids. A project's `updated` narrows the check to projects with recent activity. But every task edit moves it too, and it doesn't move at all on the project a task was moved out of.
- The cost grows with the number of projects, not with the number of deletes. Background sync on phones often gets well under a minute, and this check is the part that tends not to finish.
- Until the check finishes, a deleted task stays on the device. It still shows in lists and widgets, and edits to it fail.

### Proposal

```
GET /api/v2/tasks/removed?since=2026-01-15T10:00:00Z
```

```json
{
  "task_ids": [123, 456],
  "recheck_project_ids": [7],
  "server_time": "2026-01-15T10:15:02Z"
}
```

- `task_ids`: tasks with `deleted_at >= since` in every project the caller can read, archived ones included. This is the query of `GetDeletedTasksSince` (without its `uid` filter) run across projects with read permission. It needs no schema change, and readers already learn about these deletes through CalDAV.
- `recheck_project_ids`: readable projects with `last_purged_at >= since`. A task that was trashed and then purged in that window is gone from the table, so the client re-counts only these projects. Cron purges need no entry, because they only remove tasks trashed more than 30 days ago.
- A `since` older than the 30-day retention gets `410 Gone`, like CalDAV's `valid-sync-token` error. The client then does a full check.
- `server_time` is read before the query and is the `since` for the next call. The comparison is inclusive, as in CalDAV, so an id may come back twice.
- Ids only, so even a 30-day window stays a small response.
- Detection: a flag in `/info`, for example `"task_removals": true`. Clients call the endpoint only when the flag is set and keep counting otherwise. On 2.8.0 the path would fall through to `GET /tasks/{task}` and fail with 422, not 404.

Optional: also record a task's old project and the time when the task moves (`task_index_aliases` already keeps the old project, but not the time). The same response could then list tasks moved out of a project the caller can read.

### Alternatives

- Add `since` and a read-permission mode to `GET /api/v2/tasks/deleted`. This reuses the route, but it mixes the trash page's rules (write access, no archived projects, full objects) with what sync needs.
- An opaque REST sync token that covers creates, edits and removals across all projects, like CalDAV sync-collection. More complete, but a bigger change.
- Clients could use CalDAV sync-collection instead. That needs CalDAV enabled, separate CalDAV credentials, and XML and iCalendar parsing, and it still costs one request per project.
- Live push over websockets (#1460) helps while the app is open, but not after it has been offline.

Related: #3571 (led to the 2.8.0 trash), #2721 (CalDAV sync-collection).
````

## Date filter bounds on SQLite

**Where:** a public issue. **Decision log:** [Sync](decisions.md#sync), [Tasks](decisions.md#tasks).

**Title:** SQLite: date filters miss a task whose date equals the filter value (`=` and `>=` fail, `<` and `!=` match)

````markdown
### Summary

On SQLite, a task filter on a date field treats a stored date that is exactly the filter value as slightly smaller than that value:
- `due_date = X` and `due_date in X` never match.
- `due_date >= X` behaves like `> X`.
- `due_date < X`, `due_date != X` and `due_date not in X` include the task.

`>` and `<=` happen to give the right answer, and dates in any other second compare correctly. On PostgreSQL and MySQL the database compares the value as a timestamp, so as far as the source shows they are not affected.

We saw this on 2.7.0 with SQLite for `due_date`, `start_date`, `end_date`, `reminders` and `updated` (`GET /tasks`, API v1 and v2). The code path is the same at v2.8.0 and on main.

### Current behavior (v2.8.0)

- The filter value is parsed into a `time.Time` in UTC (`pkg/models/task_collection_filter.go:475-496`, `:82-117`). It goes to the xorm builder unchanged (`pkg/models/tasks.go:294-332`, then `d.s.Where(cond)` in `pkg/models/task_search.go:680`).
- xorm writes DATETIME columns, `created` and `updated` included, as the text `2006-01-02 15:04:05`, and SQLite keeps that text as is (xorm v1.4.1, `dialects/time.go`, `FormatColumnTime`). xorm formats `time.Time` arguments itself only for raw SQL passed straight to `Exec` or `Query` (`internal/statements/statement.go:651-684`). `Where` conditions, `builder.Cond` included, hand the `time.Time` to the driver unchanged.
- mattn/go-sqlite3 v1.14.52 binds a `time.Time` as text in the layout `2006-01-02 15:04:05.999999999-07:00` (`sqlite3.go:331-334`, `:2265-2267`). The bound therefore becomes `2026-12-01 00:00:00+00:00`.

SQLite then compares two strings, and the stored value is a prefix of the bound:

```
sqlite> create table t(d DATETIME); insert into t values ('2026-12-01 00:00:00');
sqlite> select d =  '2026-12-01 00:00:00+00:00', d >= '2026-12-01 00:00:00+00:00',
   ...>        d <  '2026-12-01 00:00:00+00:00', d != '2026-12-01 00:00:00+00:00' from t;
0|0|1|1
```

The reminder cron already avoids this: it formats its bounds with `dbTimeFormat` (`pkg/models/task_reminder.go:72`, `:165`).

The test suite doesn't catch it because testfixtures inserts the fixture dates through the driver (`pkg/db/test_fixtures.go:54-59`), so they carry the same offset suffix as the bound. That is why `start_date >= '2018-12-12T07:33:20+00:00'` passes (`pkg/models/task_collection_test.go:887`, tasks 7 and 9). Rows written through the API have no suffix.

Related: #4506 (the same SQLite text comparison, in token cleanup) and #3181 (a day-boundary bug with a different cause, on PostgreSQL, fixed).

### Impact on clients

- **Everyday filters.** A "due today" filter, `due_date >= now/d && due_date < now/d+1d`, leaves out a task due at 00:00 today and includes one due at 00:00 tomorrow. `due_date = <exact time>` finds nothing.
- **Incremental sync.** An offline-first client asks "what changed since U?". `updated` has whole-second precision, so a change made in the same second as the previous answer is only caught by `updated >= U`. On SQLite that acts as `> U`, and the change is lost until the task is edited again. Today, clients have to ask `updated > U − 1 s` and remove duplicates. That only works because timestamps are whole seconds.
- **Offline filtering.** A mobile app evaluates saved filters on the device so lists work without a connection. It compares instants exactly, like PostgreSQL and MySQL do. Against a SQLite server, the offline list differs from the server's at exact bounds, and tasks appear or disappear on the next sync. A client could guess SQLite from `concurrent_writes: false` in `/info` (`pkg/routes/api/shared/info.go:61`) and copy the quirk, but we would rather not emulate a bug.

### Proposal

On SQLite, bind date filter values in the layout xorm stores. Do this in `getFilterCond`, or at the end of the date branch of `getValueForField`, for a `time.Time` value and for each element of an `in` / `not in` list:

```go
if db.Type() == schemas.SQLITE {
    value = t.UTC().Format("2006-01-02 15:04:05.999999999")
}
```

The `.999999999` part keeps fractional seconds only when there are any. So `now` still compares correctly against whole-second rows, and a whole-second bound equals the stored text. PostgreSQL and MySQL are unchanged.

The SQLite fixtures then need xorm's layout as well, for example by normalising the date columns after loading. Otherwise tests like `start_date > '2018-12-12T07:33:20+00:00'` would flip. New tests at the exact bound for `=`, `>=`, `<` and `!=`, on a row written through xorm, would then run on all three databases in CI.

The change is backward compatible: for rows written by xorm, results change only at the exact bound on SQLite, where they become the same as on PostgreSQL and MySQL.

Clients can detect the fix from the release that ships it. An explicit flag in `/info` (for example `exact_date_filter_bounds: true`) would also cover builds from main.

### Alternatives

- Wrap the SQLite driver once in `pkg/db` with a `driver.NamedValueChecker` that turns every `time.Time` argument into the stored layout in UTC. This would also fix #4506 and make the fixtures match production, but it touches every query.
- On SQLite, compare with `julianday(col) <op> julianday(?)`. This works with and without the suffix, but the column's index can no longer be used.
- Document the quirk. Filter results then keep depending on the database, and clients keep the one-second workaround.
````

## Push

**Where:** a public issue. **Decision log:** [Sync](decisions.md#sync), [Notifications and widgets](decisions.md#notifications-and-widgets), [Sessions](decisions.md#sessions).

**Title:** Push: let native apps subscribe to a content-free "sync" message (Web Push / UnifiedPush)

````markdown
### Summary
Vikunja cannot wake a client that isn't running. A phone learns about changes made on the web or by other users, and about the server's own reminders, only the next time it polls. For a mobile app that polls from an OS-scheduled background job, that is 30 minutes or more later on Android and possibly never on iOS. Draft PR #4020 adds Web Push for browsers. This issue asks for a small extension so that native apps can use the same mechanism.

### Current behavior (v2.8.0)
- **No push delivery.** There is no FCM, APNs, Web Push or UnifiedPush code in `pkg/` and no push library in `go.mod`. `notifications.Notify` (`pkg/notifications/notification.go`) stores the in-app notification (`notifyDB`) and sends mail (`notifyMail`). It does nothing else.
- **The WebSocket** (`/api/v1/ws`, `/api/v2/ws`; `pkg/websocket`) reaches only open connections (`Hub.PublishForUser`) and carries only `notification.created` and `timer.*` (`validEvents` in `pkg/websocket/connection.go`). It sends no task or project changes. A mobile OS suspends the app, socket included, once the app leaves the foreground.
- **Reminders:** a cron job runs every minute (`RegisterReminderCron` / `sendDueReminders` in `pkg/models/task_reminder.go`). It stores an in-app notification, sends a mail if mail is enabled, and dispatches `task.reminder.fired` if webhooks are enabled.
- **Webhooks** (`pkg/models/listeners.go`): task and project events can be subscribed only per project. Per user (`/user/settings/webhooks`) only `task.reminder.fired`, `task.overdue` and `tasks.overdue` are available. They POST the full event JSON. Private targets are blocked unless `outgoingrequests.allownonroutableips` is set (`pkg/utils/httpclient.go`).
- **`/info`** (`pkg/routes/api/shared/info.go`) has no push-related field.

### Impact on clients
The Vikunja mobile app is offline-first. It keeps a local copy and syncs it in a periodic background job. On Android the job runs every 30 minutes at the earliest, and Doze can delay it further. On iOS it runs whenever the OS grants a background run, and the OS grants none after a force quit, in Low Power Mode or with Background App Refresh off. Without a push channel:
- Changes made on the web or by other users reach the phone 30 minutes or more late on Android, and on iOS often only when the app is opened. Home screen widgets stay stale until then.
- The server's reminders reach the phone only with the next poll, after they were due. So the app schedules every reminder locally from synced data, and a reminder added or moved on the web after the last sync fires late or not at all.
- New assignments, comments and mentions show up late too.
- An OAuth session ends 72 h after its last refresh (`service.jwtttl` default). An iOS device that is neither opened nor woken in that time is signed out. A wake-up push could let it refresh in time, on the occasions iOS delivers one (see below).
- The WebSocket helps only while the app is in the foreground. The app already uses `notification.created` there as a signal to sync.

### Proposal
Build on the subscription API from #4020 (`PUT /user/settings/web-push/subscriptions/{device_id}`) or an equivalent:

1. **Keep accepting non-browser endpoints.** UnifiedPush speaks the same protocol (RFC 8030 delivery, RFC 8291 encryption, RFC 8292 VAPID). An Android app with a UnifiedPush distributor (ntfy, NextPush, …) can then register its endpoint and keys the same way a browser does. #4020 currently requires only an absolute https URL. Please keep it that way and don't add an allowlist of browser push services. Distributors on a private network are covered by `outgoingrequests.allownonroutableips`.
2. **Add a content-free "sync" message.** A subscription opts in, e.g. with `"purpose": "sync"` next to `endpoint` and `keys`. The default stays as in #4020, so browsers are unaffected. Such subscriptions get a tiny encrypted payload like `{"type":"sync"}`, optionally with a reason and a task id but no task content. The server would send it:
   - first, for events that already create a notification (reminders, assignments, comments, mentions);
   - then, for task and project changes, to the users who can see the project (the events already registered for project webhooks).

   The server debounces bursts per subscription, so a bulk edit sends one message, not hundreds. It also sets the RFC 8030 `Topic` header, so that the push service keeps only the newest pending message for an offline device, and uses `Urgency: low` or `normal`. The server renders nothing per language, and the client fetches what changed through its normal sync.
3. **Detection:** #4020 adds `web_push_enabled` and `web_push_public_key` to `/info`. A field next to them, e.g. `"web_push_purposes": ["notification", "sync"]`, would tell clients what the server supports. Older servers don't return it, so clients keep polling there. The change is backward compatible.

**iOS:** a native iOS app can't receive Web Push directly; it needs APNs with the app's own key. Since the server would speak only Web Push, this part can stay outside Vikunja. A small relay run by the Vikunja project for the official app could forward a Web Push message to APNs, still encrypted, the way Mastodon's iOS app works. Self-hosted servers would then need no APNs code or credentials. iOS throttles silent pushes and drops them after a force quit, so on iOS this would mostly help visible notifications. Without a relay, iOS stays poll-only and the change mainly helps Android.

### Alternatives considered
- **Webhooks to ntfy (works today):** this covers reminders per user, but changes only per project. It has to be set up by hand for each project and target, it sends full task data that the ntfy server can read, and it doesn't cover iOS.
- **FCM or APNs directly in the server:** every self-hosted instance would need the app publisher's credentials, and Android would depend on Google services.
- **Change events on the WebSocket:** these could replace most polling while the app is in the foreground, but they can't wake a suspended app.
- **Keep polling:** the current state described above.
````

## WebSocket change events

**Where:** a public issue. **Decision log:** [Sync](decisions.md#sync).

**Title:** WebSocket: id-only change events for tasks and projects, and a signal when events were lost

````markdown
### Summary

The WebSocket (`/api/v1/ws`, also mounted at `/api/v2/ws`) currently pushes only `notification.created`, plus `timer.*` on instances licensed for time tracking. A client that keeps a local copy of the data, like the offline-first mobile app, cannot use it to learn that a task or project changed. It also cannot tell when an event was dropped. This proposes a small, opt-in extension:

- id-only `task.*` and `project.*` events, sent to every connected user who can read the entity, including the user who made the change
- an explicit `resync` message instead of silently dropping events

Related: #1460 (full live state sync in the web UI) and #4025 (a withdrawn draft that added task and comment events). This asks for less than #1460. The server does not merge any state; it only tells clients to refetch X.

### Current behavior (v2.8.0)

- Clients can subscribe only to `notification.created` and `timer.created|updated|deleted` ([connection.go#L336-L342](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/websocket/connection.go#L336-L342)). Timer events are sent only when the time-tracking feature is licensed ([listener.go#L94](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/websocket/listener.go#L94)).
- The server already raises internal events for these changes:
  - `task.created/updated/deleted/restored`, `project.created/updated/deleted/restored`, and events for comments, assignees, attachments and relations ([models/events.go#L34-L306](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/models/events.go#L34-L306))
  - a move between kanban buckets, a position change, and adding or removing a label on a task all dispatch `task.updated` ([kanban_task_bucket.go#L279](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/models/kanban_task_bucket.go#L279), [task_position.go#L380](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/models/task_position.go#L380), [label_task.go#L88](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/models/label_task.go#L88))

  These events feed webhooks and notifications, but no WebSocket listener uses them ([listener.go#L143-L152](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/websocket/listener.go#L143-L152)). Only creating, editing or deleting a label or a bucket raises no internal event.
- Notifications skip the user who made the change (for example [models/listeners.go#L628](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/models/listeners.go#L628) and [#L818](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/models/listeners.go#L818)). A plain task edit (title, done, due date, bucket) creates no notification at all ([models/listeners.go#L40-L65](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/models/listeners.go#L40-L65)). So a user's second device never hears about that user's own edits, and most edits by others are not announced either.
- Each connection has a 64-message buffer ([connection.go#L36](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/websocket/connection.go#L36), [#L63](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/websocket/connection.go#L63)). When it is full, `PublishForUser` drops the message and only logs a warning on the server ([hub.go#L97-L101](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/websocket/hub.go#L97-L101)). The client is not told.
- Events pass through an in-process watermill GoChannel ([events.go#L39](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/events/events.go#L39), [#L111-L116](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/events/events.go#L111-L116)) and a per-process hub ([handler.go#L30](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/websocket/handler.go#L30)). With more than one API node, a client connected to a different node gets nothing; the code already notes this for revocations ([connection.go#L246](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/websocket/connection.go#L246)).
- Messages carry no id ([messages.go#L41-L56](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/websocket/messages.go#L41-L56)) and the auth message has no `since`, so nothing is replayed after a reconnect or a server restart.
- `/info` does not say whether the socket exists or which events it offers ([shared/info.go#L38-L62](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/routes/api/shared/info.go#L38-L62)).

### Impact on clients

For an offline-first client, the socket today can only be a hint:

- **Polling stays.** The mobile app treats a task or project notification as "something may have changed" and runs one debounced incremental sync plus an inbox catch-up. While the app is open it still polls every 1 to 5 minutes, because the socket covers few changes and its losses cannot be detected.
- **Changes show up late.** Changes that create no notification for this user show up only at the next poll, several minutes later. That covers most edits made in the web UI, the user's own edits on another device, and any label or kanban change.
- **Deletions are the expensive part.** A pull based on `updated` never sees a deleted task, so the client compares per-project totals to find deletions. The trash listing (`GET /api/v2/tasks/deleted`) does not replace that: it covers only non-archived projects the user can write to, and a task leaves it once purged. A `task.deleted` event with ids would make most of that work unnecessary while connected.
- **Catch-up after a gap.** After a dropped event or a reconnect the client cannot know what it missed, so it has to catch up through the API every time.

The web UI has the same limitation: it refreshes an open task when a comment notification arrives, but not when the task was edited elsewhere.

### Proposal (smallest change, backward compatible)

1. **New subscribable events** backed by the existing internal events: `task.created`, `task.updated`, `task.deleted`, `task.restored`, `project.created`, `project.updated`, `project.deleted`, `project.restored`. The payload holds ids only, e.g. `{"task_id": 12, "project_id": 3}`. The client refetches through the normal API with its own permissions, so the event carries no data the user could not read and its payload needs no versioning.
2. **Delivery** goes to every connected, subscribed user who can read the project at the time of delivery, including the user who made the change, whose other devices need the event. A task moved to another project goes to the readers of both projects. Checking read access per connection at delivery time, as #4025 did, means revoked access takes effect at once. For `project.deleted` the check has to accept a project in the trash, because `Project.CanRead` rejects a trashed project ([project_permissions.go#L194-L197](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/models/project_permissions.go#L194-L197)).
3. **No silent drops.** When a connection's buffer overflows, send one `{"action":"resync"}` as soon as there is room again, or close the connection with a dedicated close code. Also document that events cover only the time the socket is authenticated, so a client catches up through the REST API after every `auth.success`. That makes reconnects and server restarts safe without any replay. Once change events exist, bulk operations (batch create, bulk edits) can easily exceed 64 messages, so this signal matters more than it does today.
4. **Detection.** Add the subscribable event names to `/info`, e.g. `"websocket_events": ["notification.created", "task.updated", ...]`. Older servers lack the field. Subscribing to an unknown event already answers `invalid_event`, so a client can also probe.

Existing clients are unaffected: every new event is opt-in through `subscribe`, and the web client ignores an unknown `action` such as `resync`.

Later steps, each independent of the others:

- events for creating, editing and deleting labels and buckets, which first need new internal events
- a monotonic event id, with a `since` field on auth and a short replay buffer
- fan-out across nodes through a shared bus; until then, a client on a multi-node instance still misses changes handled by another node

### Alternatives

- **Server-sent events instead of the WebSocket**, as suggested in #1460. That works just as well for clients; the same id-only payload and `resync` rule would apply.
- **Webhooks.** They already emit these events per project, but they need a reachable HTTP endpoint, which a phone does not have.
- **A "changes since" endpoint** that also lists deleted ids would make lost events cheap to recover. It is a larger change and would complement this one.
- **Keep polling.** It works today, but it costs requests and battery and leaves changes several minutes late.
````

## Follow state in task lists

**Where:** a public issue. **Decision log:** [Notifications and widgets](decisions.md#notifications-and-widgets).

**Title:** Task lists don't carry the caller's subscription, and follow changes leave a task's ETag unchanged

````markdown
### Summary

Since 2.8.0, reminders and the overdue mail go only to a task's resolved subscribers. Who follows a task now decides who gets notified. But a client can read a task's subscription only by fetching that one task. No task list carries it, and following or unfollowing changes neither `updated` nor the v2 ETag. A client that syncs many tasks can't keep this state current without one request per task. Even then, a conditional read can return a stale value.

### Current behavior (v2.8.0)

- **Only single reads carry it.** `Task.Subscription` is documented as "Only present when reading a single task" ([pkg/models/tasks.go#L154](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/models/tasks.go#L154)). `ReadOne` adds it ([#L2489-L2495](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/models/tasks.go#L2489-L2495)). This covers `GET /tasks/{id}` and by-index on v1 and v2, and the v2 restore answer. `addMoreInfoToTasks`, which builds every list, never sets it ([#L791](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/models/tasks.go#L791)).
- **No expand.** `subscription` isn't an allowed expand value. v1 answers 412 code 2002 ([pkg/models/task_collection.go#L74-L104](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/models/task_collection.go#L74-L104)). v2 answers 422 from the query enum ([pkg/routes/api/v2/task_collection.go#L63](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/routes/api/v2/task_collection.go#L63)).
- **No filter.** `subscription = 1` and `subscribed = true` are refused with 400 code 4016 ([task_collection.go#L106-L117](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/models/task_collection.go#L106-L117), [task_collection_sort.go#L98-L124](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/models/task_collection_sort.go#L98-L124)).
- **Follow changes are invisible to a sync.** `Subscription.Create` and `Delete`, including the opt-out row, write only the `subscriptions` table and dispatch no event ([pkg/models/subscription.go#L159-L250](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/models/subscription.go#L159-L250)). The task's and the project's `updated` stay the same.
- **The ETag ignores it.** The v2 task ETag is `updated` plus the permission ([pkg/routes/api/v2/types.go#L93-L102](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/routes/api/v2/types.go#L93-L102), used at [tasks.go#L152](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/routes/api/v2/tasks.go#L152) and [#L188](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/routes/api/v2/tasks.go#L188)). After a follow change, `If-None-Match` gets a 304 and the client keeps the old subscription. The v2 project read already sends no ETag for exactly this reason ([projects.go#L52](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/routes/api/v2/projects.go#L52), [#L142-L144](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/routes/api/v2/projects.go#L142-L144)).
- **No listing.** v1 has only `PUT` and `DELETE /subscriptions/{entity}/{id}` ([pkg/routes/routes.go#L886-L887](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/routes/routes.go#L886-L887)). v2 has only `POST` and `DELETE` ([pkg/routes/api/v2/subscriptions.go](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/routes/api/v2/subscriptions.go)).
- **The v2 PUT answer echoes the request body's subscription.** The handler returns the task after the update ([tasks.go#L275-L293](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/routes/api/v2/tasks.go#L275-L293)). `Task.Update` merges the body over the stored row ([pkg/models/tasks.go#L1712](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/models/tasks.go#L1712)) and never resolves `Subscription`. Whatever `subscription` the client sent comes back, even a made-up one, and none comes back when it sent none. (Related: #3316.)
- **Who gets reminded.** Recipients come only from `GetSubscriptionsForEntities` ([pkg/models/task_reminder.go#L91](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/models/task_reminder.go#L91)). In 2.7.1 the assignees and the creator were reminded too.

Project lists already resolve the caller's subscription for many projects at once with `GetSubscriptionsForEntitiesAndUser` ([pkg/models/project.go#L774-L787](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/models/project.go#L774-L787)). Tasks have no such bulk path.

### Impact on clients

An offline-first mobile app schedules reminders and due-date alerts on the device. To match what the server does on 2.8.0, it should ring only for tasks the user follows.

- The project lists give the project-level follow state in bulk. A task's own follow or opt-out overrides that, and it is only available from a single read. For a few thousand tasks, that means thousands of requests per sync over mobile data.
- The cheap path gives wrong results. Revalidating with `If-None-Match` returns 304 after a follow change, a delta sync by `updated` misses it, and no event or webhook announces it.
- A follow change made in the web UI therefore reaches the phone only when the app next fetches that task again. Until then the phone may ring once more for a task the user unfollowed, or stay silent for one they just followed.
- The app can't use the v2 PUT answer to confirm the subscription after a write.

### Proposal

These are small, additive changes, in order of value:

1. **`expand=subscription` on every task list** on v1 and v2 (`/tasks`, `/projects/{id}/tasks`, view tasks, and v2 bucket tasks). Resolve it per task exactly like the single read, with one call to `GetSubscriptionsForEntitiesAndUser(s, SubscriptionEntityTask, taskIDs, u)`, the same way project lists do. `is_unread` is a direct precedent: caller-scoped, read-only, omitted unless requested ([tasks.go#L150](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/models/tasks.go#L150), [#L896](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/models/tasks.go#L896)). Responses don't change for clients that don't ask.
2. **Include the resolved subscription in the v2 task ETag.** For example, append the resolved subscription's `id`, or `0` when there is none. Every follow, unfollow or opt-out changes which row resolves, so the ETag changes and a conditional read returns 200 instead of a stale 304. The `If-Modified-Since` check in the same call compares only `updated` and would still answer 304, so it needs the same treatment, or it should be skipped when `If-None-Match` is present, as RFC 9110 asks. Clients treat ETags as opaque, so this changes nothing for them beyond one extra full read.
3. **Make the v2 PUT answer show the stored subscription.** Resolve it after the update the way the single read does, or leave it out of the answer instead of echoing the body.

**Detection:** `subscription` would appear in the `expand` enum of the v2 OpenAPI document. A client can also send `expand=subscription` once: 422 on v2, or 412 on v1, means the server doesn't support it. If you prefer an explicit signal, a boolean in `/info` would work too.

### Alternatives

- **Bump `updated` on follow changes.** Delta syncs would then see the change with no new parameters. But a personal action would look like an edit to every other user, and following a project would have to touch every task beneath it.
- **`GET /subscriptions` for the caller's own rows,** with opt-outs marked by a flag. This is one small request per sync, and the client resolves the state against the project tree it already holds.
- **A `subscribed` filter** (`subscribed = true`). It would be useful for "tasks I follow" views, but it needs the ancestor resolution in SQL, so it is a larger change than the expand.
- **An event or webhook on subscription changes,** for clients that sync by push.

Thanks for considering this. We're happy to test a branch against a mobile client.
````

## Unauthenticated rate limit

**Where:** a public issue. **Decision log:** [Servers](decisions.md#servers), [Accounts and sign-in](decisions.md#accounts-and-sign-in), [Sync](decisions.md#sync); the [threat model](threat-model.md#7-residual-and-accepted-risks), R32.

**Title:** The WebSocket upgrade and link-share sign-in share the 10-a-minute sign-in limit, and `noauthlimit` cannot be turned off

````markdown
### Summary

In 2.8.0, one per-IP limiter covers sign-in, registration, password reset, OpenID callbacks, link-share sign-in and the WebSocket upgrade on `/api/v1/ws` and `/api/v2/ws`. The limiter is `ratelimit.noauthlimit`, with a default of 10 requests a minute. Many clients can share one public IP: carrier-grade NAT, an office, a household, or a proxy without `service.trustedproxies`. Behind such an IP, realtime reconnects and link-share guests spend the same 10 requests as people typing their password, so each can lock out the other.

2.6.0 already gave session renewal its own budget (`tokenrefreshlimit`), and `basicauthlimit` keeps CalDAV from starving logins. This asks for the same for the socket and for link shares. It also asks, separately, for an opt-in way to turn the limit off where a proxy already does it.

### Current behavior (v2.8.0)

- **One limiter for v1 and v2.** `pkg/routes/routes.go:221` creates `noAuthRateLimit`, and `:284` and `:291` pass it to both API versions ("Share one unauth rate limiter with v1's public routes", 2.6.0).
- **Routes on it:**
  - v1 (`routes.go:537-578`): `/register`, `/user/password/token`, `/user/password/reset`, `/user/confirm`, `/login`, `/auth/openid/:provider/callback`, `/shares/:share/auth`.
  - v2 (`v2CredentialPaths`, `routes.go:436-445`, applied at `:476`): the same routes plus `/invite-links/check`.
  - The WebSocket upgrades: `routes.go:499` (`/api/v2/ws`) and `:531` (`/api/v1/ws`), rate limited since 2.5.0 (changelog: "Rate limit the websocket upgrade endpoint").
- **Window and default.** The count is per IP over 60 s (`pkg/routes/rate_limit.go:117-129`), with a default of 10 (`pkg/config/config.go:487`).
- **No way to turn it off.** `perMinuteIPRateLimit` ignores `ratelimit.enabled` on purpose (`rate_limit.go:117-118`), and `config-raw.json` says the limit "cannot be disabled". `noauthlimit: 0` does not help: ulule/limiter v3.11.2 marks a request as reached when `count > limit`, so 0 rejects every request on these routes.
- **Refusals.** A refused request gets a 429 with `Retry-After` (`rate_limit.go:70-72` and `:81-86`, since 2.7.0).
- **The upgrade carries no credential.** `pkg/websocket/handler.go:42-66` accepts the upgrade without authentication. The client then sends an `auth` message with a JWT (`pkg/websocket/connection.go:190-219`), and a socket that has not authenticated is closed after 30 s (`connection.go:35`, `:130-136`). The upgrade therefore needs a guard against connection floods, not against password guessing.

### Impact on clients

A mobile app opens the socket each time it comes to the foreground, and again after a network change. Mobile carriers put many phones behind one public IPv4 address, so one IP can carry many users of the same server.

- **Correct passwords get refused.** A user typing the right password can get a 429 because other users' sockets or guests used up the minute. The client cannot tell those requests from the user's own, so it can only say "try again later".
- **Realtime is lost the other way round.** Ten sign-in requests from the IP within a minute (a few people signing in, or one person retrying a password) refuse every socket from that IP until the window ends. The mobile app waits for `Retry-After` and polls meanwhile, so notifications arrive with the next poll instead of within a second.
- **Link-share guests compete with sign-in.** A guest whose token has expired signs in again with the share hash. Background work started by the OS (a widget, a periodic refresh) does not wait out a `Retry-After` of about a minute: it tries once, and that refresh is skipped. Each guest sign-in also takes a slot from colleagues behind the same NAT.
- **Test setups have to raise the limit.** Integration tests that sign in many users from 127.0.0.1 have to raise `noauthlimit` to 1000.

### Proposal

Proposals 1 and 2 follow the `tokenrefreshlimit` pattern from 2.6.0:

1. **`ratelimit.websocketlimit`.** A per-IP, per-minute limit (default for example 60) with its own limiter prefix, replacing `noAuthRateLimit` on `/api/v1/ws` and `/api/v2/ws`. An optional refinement in the style of `basicauthlimit`: refund the reservation once the socket authenticates, with keys per window, since that can happen up to 30 s later. Then a signed-in client that reconnects never spends the budget, and only sockets that never authenticate count.
2. **`ratelimit.shareauthlimit`.** A separate limit (default 10) for `POST /shares/:share/auth` on v1 and v2. Ideally it counts only failed attempts (a wrong password or an unknown hash), as `basicauthlimit` does. Guests who know the share then never hit it, while guessing stays limited.

To stay backward compatible, each new limit could default to the larger of its own default and `noauthlimit`. Then a deployment that raised `noauthlimit` for many users behind one IP does not get a lower limit on the socket or on share sign-in after upgrading.

3. **An opt-in off switch.** The forum answer was that the floor is deliberate: it keeps attackers from probing whether an email address is registered. That stays the default. For deployments that already limit at their proxy, `noauthlimit: 0` (or a separate `ratelimit.noauthenabled`, default `true`) could turn the limit off, with a warning at startup. Today 0 rejects every request on these routes, so no working setup relies on it.

Clients need no change. They just see fewer 429s.

### Alternatives

- **Raise the default `noauthlimit`.** This makes the clash rarer, but weakens the guard against password guessing and still ties realtime to logins.
- **Key the socket by user.** This is not possible at upgrade time, because the token arrives only after the upgrade. Moving it into the URL would put it into proxy logs. Counting the `auth` message against the per-user limit only helps where `ratelimit.enabled` is on, and it is off by default.
- **Leave it to clients.** Clients can avoid bursts, but they cannot stop other users behind the same IP from spending the budget.

Related: the forum topic "Impossible to switch off the rate limits" (community.vikunja.io/t/3873), written before the WebSocket upgrade shared this budget, and #3474 (logins refused with 429 behind a reverse proxy).
````

## Deleted link shares

**Where:** a public issue. **Decision log:** [Accounts and sign-in](decisions.md#accounts-and-sign-in).

**Title:** A deleted link share's token passes `/token/test`, and v2 rejects it with a 401 that has no code

````markdown
### Summary

When a link share is deleted, or its project is moved to the trash, its JWT still passes `/token/test` on v1 and v2. Endpoints that look up the caller refuse the token, but the two versions answer differently. v1 answers 400 code 13003. v2 answers a generic 401 with no Vikunja `code`. So `/token/test` can't tell a client that a share is gone. On v2, the answer from other endpoints also can't be told apart from a reverse proxy's or an access gate's own 401.

### Current behavior (v2.8.0, same on main)

- **`/token/test` never reads the share.**
  - The token middleware's success hook `checkUserJWTSession` returns early for anything that isn't a user token (`pkg/routes/api_tokens.go:84-99`, the early return at :86-88).
  - The handlers return a fixed answer. On v1 GET gives 200 and POST gives 418 (`pkg/routes/api/v1/token_check.go:27-34`). On v2 both give 200 (`pkg/routes/api/v2/token_meta.go:101-111`).
  - `/routes` (v1 and v2) and v1 `/avatar/:username` don't look up the caller either, so they accept the token too.
- **Other requests look the share up in `models.GetLinkShareFromClaims`** (`pkg/models/link_sharing.go:94-124`). It returns `ErrLinkShareTokenInvalid` (HTTP 400, code 13003, `pkg/models/error.go:2611-2634`) when the share row is gone. It does the same when the share's project is in the trash, through `GetLinkShareByID` and `linkShareProjectIsLive` (`link_sharing.go:345-379`).
  - **v1 keeps the code.** The handlers wrap the error, and `CreateHTTPErrorHandler` finds it again (`pkg/routes/error_handler.go:109`). The answer is 400 `{"code":13003,...}`.
  - **v2 drops it.** Every v2 handler that needs the caller resolves it through `authFromCtx` (`pkg/routes/api/v2/errors.go:37-48`). That function turns any lookup error into `huma.Error401Unauthorized("invalid or missing authentication")`, a problem+json body without `code`. Database errors get the same treatment, although `GetLinkShareFromClaims` deliberately keeps them apart so they surface as a 500 (`link_sharing.go:104-112`).
- **Renewing at `POST /user/token`:**
  - **v1:** reads the share with `LinkSharing.ReadOne` (`pkg/routes/api/v1/login.go:101`, `link_sharing.go:207-221`). A deleted share gets 404 code 3006. `ReadOne` doesn't check the project, so a share whose project is in the trash gets a fresh token that every other endpoint then refuses.
  - **v2:** `tokenRenew` (`token_meta.go:117-138`) goes through `authFromCtx` and answers a codeless 401.
- **A trashed project keeps its shares.** `trashProject` (`pkg/models/project_trash.go:49`) leaves them in place, the purge after 30 days removes them (`:201`), and `Restore` (`:420`) makes them work again. Until then the share answers exactly like a deleted one.

### Impact on clients

An offline-first client keeps a guest's data and queued changes on the device and syncs when the server is reachable. On every refused request it has to decide between two cases:

- **The share is gone:** end the guest session and tell the user.
- **Something in between is failing:** keep everything and retry later.

Today it can't decide reliably:

- `/token/test` says yes for a share that no longer exists, so the client has to probe a real endpoint such as `GET /user` instead.
- On v2 that probe gets a 401 without a code. Reverse proxies and access gates (forward auth, SSO gateways) also answer 401, sometimes with a JSON body of their own. A brief database error on the server looks the same. The client either ends a guest's session over a proxy problem, or keeps a dead share around.
- A project in the trash looks like a deleted share, so a client may end a session that would have worked again after a restore.
- v1 and v2 renewal answer differently (404 code 3006 against a codeless 401). v1 can also issue a token that no other endpoint accepts.

### Proposal

The smallest change is a link-share branch in the token middleware's success hook, next to the existing user-session check. For a link-share JWT it would call `models.GetLinkShareFromClaims` and return that error. To avoid reading the share twice, the resolved share can be stored on the context, the way `api_user` already is for API tokens (set at `pkg/routes/api_tokens.go:138`, read at `pkg/modules/auth/auth.go:238`).

On v1 and v2 alike, this gives:

- Every route, including `/token/test` and `POST /user/token`, answers a deleted share's token with 400 code 13003. That is the body v1 already sends elsewhere. It comes from the same mechanism that already answers a revoked user session with 401 code 11 on both versions, so on v2 it is plain JSON like code 11, not problem+json.
- A database error stays a 500, instead of becoming v2's 401.
- v1 renewal no longer issues a token for a share whose project is in the trash.

For v1 this is backward compatible apart from these answers:

- `/token/test`, `/routes` and `/avatar/:username` now fail for a token that no longer works, which is what `/token/test` is for.
- Renewal of a deleted share changes from 404 code 3006 to 400 code 13003. Renewal of a share whose project is in the trash changes from 200 to 400 code 13003.

As a safeguard, `authFromCtx` could keep its generic 401 only for a missing echo context and pass every other lookup error through `translateDomainError`. A coded error would then keep its code, and a database error would become a 500.

Optionally, the trash case could get its own code, or a `details` field on 13003, for "the shared project is in the trash". A client could then keep the guest and wait for a restore instead of ending the session.

**How a client detects the fix:** the `code` in the body is the signal. To know that a codeless 401 from `GET /user` can no longer come from Vikunja, the `version` in `/info` is enough once a release has the fix. A flag in `/info` would only help if the fix is backported.

### Alternatives

- Fix v2's `authFromCtx`, both `/token/test` handlers and v1 renewal one by one. That is more places to keep consistent, and new routes would have to remember it.
- Leave the server as it is. Clients keep probing `GET /user` and have to guess about every codeless 401 on v2.

Thanks for looking into this. We're happy to test a branch against a mobile client.
````

## Team admin role

**Where:** a public issue. **Decision log:** [Projects](decisions.md#projects).

**Title:** Team members: make the admin role settable, keep at least one admin, and let member changes update the team's ETag

````markdown
### Summary

There are three related gaps in team management:

- A member's role can only be toggled, never set.
- A team can lose its last admin while other members remain.
- Adding, removing or promoting members does not change the team's `updated` or its ETag.

Together they make team management unsafe for any client that retries requests or shows data that may be a little old. A smaller, related issue: sending an empty description in a team update does not clear the existing one.

### Current behavior (v2.8.0)

- **Toggle only.** `POST /teams/{team}/members/{user}/admin` (v1 `pkg/routes/routes.go:878`, v2 `pkg/routes/api/v2/team_members.go:54-62`) calls `TeamMember.Update`, which reads the row and stores `!Admin` (`pkg/models/team_members.go:169-182`). The request body is ignored, so a client can only say "flip", never "make admin" or "make member". Adding a member accepts `admin`, but an existing member's role cannot be set.
- **Toggle on a non-member.** `TeamMember.Update` ignores whether the `Get` at `team_members.go:170-172` found a row. For an existing user who is not in the team, nothing is stored, yet the answer is 200 with `"admin": true` and `"id": 0`.
- **The last admin can go.**
  - `CanUpdate` only requires the caller to be a team admin (`pkg/models/team_members_permissions.go:53-55`), so an admin can demote themselves, even when they are the only admin.
  - `CanDelete` lets any member remove themselves (`team_members_permissions.go:42-48`). `TeamMember.Delete` only refuses removing the last member overall (`team_members.go:102-108`, error 6006).
  - So the only admin of a team with other members can leave or demote themselves. After that, no remaining member can add members, rename the team or delete it. Only an instance admin can, and only where the admin panel feature is enabled (`pkg/models/admin_bypass.go:31-34`).
- **Conditional reads miss membership changes.** v2 `GET /teams/{id}` builds its ETag from the team's `updated` plus the caller's own permission (`pkg/routes/api/v2/teams.go:135`, `pkg/routes/api/v2/types.go:94-102`). Adding a member, removing one and the admin toggle write only `team_members` and never touch `teams.updated`. A client that revalidates with `If-None-Match` or `If-Modified-Since` gets a 304 and keeps a stale member list. The ETag changes only when the caller's own role changes.
- **An empty description is ignored.** `Team.Update` calls `s.ID(t.ID).UseBool("is_public").Update(t)` (`pkg/models/teams.go:431`), and xorm skips zero values, so `"description": ""` keeps the old text. This affects v1 `POST /teams/{id}`, v2 `PUT` (documented as replacing the team's fields) and v2 `PATCH`.

### Impact on clients

These problems hit hardest in a mobile app that works offline and retries requests when the network comes back:

- **A retry undoes the change.** If the response to a toggle is lost (a timeout, or the connection drops after the server committed), a normal retry flips the role back. So role changes cannot be queued or retried. We allow them only online, read the team right before each toggle, and send it only if the role still differs. Even then, if another admin toggles in that window, a promotion turns into a demotion.
- **A stale screen inverts the action.** "Make admin" on a page loaded a minute ago demotes the member if another admin promoted them in the meantime. The web UI also sends the toggle based on the page as it was loaded.
- **Teams nobody can manage.** Every client has to implement the last-admin rule itself:
  - The web UI hides the role and remove buttons on the user's own row, but its "Leave team" is open to the only admin.
  - Scripts and other API clients have no guard at all.
  - Repairing such a team takes an instance admin with the admin panel, or direct database access.
- **No caching.** Membership changes do not change the ETag, so a client cannot cache teams and cheaply check whether they changed. Our app therefore keeps teams online only and never stores them, so they are not available offline.
- **A description cannot be cleared.** As a workaround we send `<p></p>`, which leaves a non-empty value on the server.

### Proposal

These are the smallest changes we see:

1. **An idempotent set.** For example, v2 `PUT /teams/{team}/members/{user}` with `{"admin": true|false}`, returning the member. Setting the value it already has is a 200 no-op. Keep `POST .../admin` as the toggle for existing clients. Clients can detect the new route with a flag in `/info` (for example `team_member_admin_set: true`). An older server does not know the route and rejects it without changing anything, so trying it never flips a role by mistake. For both endpoints, please answer with an error when the user is not in the team, instead of a 200.
2. **Keep at least one admin.** While other members remain, refuse to demote or remove the last admin (leaving included), with a new error code (for example 6011, "A team with members needs at least one admin"). Demoting or removing yourself stays allowed while another admin remains. Removing the very last member stays covered by 6006.
3. **Bump the team on membership changes.** When a member is added, removed or has their role changed, also update `teams.updated` in the same transaction. The existing ETag and `If-Modified-Since` handling then work without further changes, and clients need no detection.
4. **Let `PUT` clear the description.** v2 `PUT /teams/{id}` is documented as replacing the team's fields, so it should write `description` even when it is empty (for example with `MustCols("description")`). `PATCH` goes through GET, merge, PUT and keeps omitted fields. v1 can stay as it is if a partial body there should keep its current meaning. Clients that send `<p></p>` keep working.

Items 1 and 3 only add behavior. Item 2, item 4 and the non-member error change an existing answer only where the server today leaves a team without an admin, ignores an explicit empty value, or reports a change it did not make.

### Alternatives

- **Accept a body on the existing toggle** (`{"admin": bool}` sets the role, no body toggles). This needs fewer routes. But an older server ignores the body and toggles anyway, so a client could only send it after checking an `/info` flag. A new route fails safely on older servers.
- **Remove and re-add the member with `admin` set.** This is not usable. Removal revokes the access the team granted and deletes the member's task assignments, subscriptions and webhooks in the team's projects they can no longer read (`team_members.go:125-132`, `pkg/models/project_access_cleanup.go`). Re-adding also sends the member a notification.
- **Fold a hash of the member list into the ETag** instead of bumping `updated`. This is cheap because members are loaded on every read anyway. But `updated` and `If-Modified-Since` would still be stale.
- **Document the toggle and leave the guards to clients.** The race stays, and teams can still end up without an admin through any client that skips the guard.
````

## Filters that fail with 500

**Where:** a public issue. **Decision log:** [Tasks](decisions.md#tasks).

**Title:** Filters on `position`, and range comparisons on `assignees` / `created_by`, pass validation and then fail with a 500

````markdown
## Summary

These filters pass the filter parser, but every query that applies them fails with a 500 instead of a filter error:

- comparisons on `position`, for example `position > 0`, `position = 0` or `position in 1, 2`
- `>`, `>=`, `<` or `<=` on `assignees` or `created_by`, for example `assignees > someuser`

We saw the 500 on 2.7.0 (SQLite) on `GET /tasks` for `assignees > <user>`, `position > 0` and `position = 0`. The code paths below are unchanged in v2.8.0.

## Current behavior (v2.8.0)

- **The parser checks the field and the comparator separately, never as a pair.** `validateTaskFieldComparator` allows every comparator on every field ([task_collection_filter.go#L372-L390](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/models/task_collection_filter.go#L372-L390)). `validateTaskField` accepts `position` because it reuses the sort-field list ([task_collection.go#L106-L117](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/models/task_collection.go#L106-L117), [task_collection_sort.go#L98-L123](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/models/task_collection_sort.go#L98-L123)).
- **`position`:** the condition becomes `tasks.position` ([task_search.go#L289-L293](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/models/task_search.go#L289-L293)). The `tasks` table has no such column: `Task.Position` is `xorm:"-"` ([tasks.go#L187](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/models/tasks.go#L187)), positions are stored per view in `task_positions`, and that table is joined only for sorting ([task_search.go#L699-L704](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/models/task_search.go#L699-L704)). The query fails on the unknown column.
- **`assignees` / `created_by`:** the value always becomes a `[]string` of usernames ([task_collection_filter.go#L524-L535](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/models/task_collection_filter.go#L524-L535)). `=`, `!=`, `in` and `not in` are rewritten to `IN` ([task_search.go#L244-L250](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/models/task_search.go#L244-L250)). Range comparators stay as `username > ?` with the slice as the argument ([tasks.go#L294-L311](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/models/tasks.go#L294-L311)), and the database layer refuses it.
- Neither error carries an HTTP error, so the handler answers 500.

Where this shows up:

- **Project views store these filters.** Creating or updating a view only parses its filter and its bucket filters ([project_view.go#L320-L345](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/models/project_view.go#L320-L345)). Saving never runs the view filter. From then on, every read of that view's tasks ([task_collection.go#L353-L360](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/models/task_collection.go#L353-L360)) answers 500, for every member of the project and on every client.
- **Saved filters answer 500 when saved.** Create parses the filter ([saved_filters.go#L130-L134](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/models/saved_filters.go#L130-L134)) and then builds the default views ([#L143](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/models/saved_filters.go#L143)). Building them already runs the filter, for the task positions ([task_position.go#L411-L445](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/models/task_position.go#L411-L445)) and for the Kanban backlog ([project_view.go#L579-L600](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/models/project_view.go#L579-L600)). So `PUT /filters` answers 500 and nothing is stored. Update runs the filter for the manual Kanban view ([saved_filters.go#L230-L251](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/models/saved_filters.go#L230-L251)) and answers 500 too. We found this by reading the source; we only observed the `GET /tasks` case.

## Impact on clients

- **One user's view breaks for everyone.** A view belongs to the project. If such a filter is stored from the web or through the API, the view fails for every member on every client.
- **A 500 looks like an outage.** A client that syncs in the background cannot tell it apart from a server failure. It retries or reports the server as unavailable, and it cannot tell the user which part of the filter to change. Saving a saved filter has the same problem.
- **Clients have to copy an undocumented list.** An offline-first app evaluates filters on the device, so to match the server it must refuse these filters itself. The mobile app does this today and answers them with 4019 before anything is sent. Filters written elsewhere still break the server's lists, and every client has to keep its own copy of this list.

With a 4xx and a code, a client can show a clear message, for example "`>` is not supported on assignees", and keep its sync healthy.

## Proposal

Check the comparator against the field in `parseFilterFromExpression` ([task_collection_filter.go#L149-L163](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/models/task_collection_filter.go#L149-L163)). Every path that saves or applies a filter goes through `getTaskFiltersFromFilterString`: views, bucket filters, saved filters, task lists and task positions. So this one check covers all of them.

1. **`position`:** this is not a filter field. Refuse it with `ErrInvalidTaskField` (4016). Sorting by position is unaffected, because sort params call `validateTaskFieldForSorting` directly.
2. **`assignees` / `created_by` with `>`, `>=`, `<` or `<=`:** refuse with `ErrInvalidTaskFilterComparator` (4017), ideally with a message that names the field.

Leave `like` on these fields as it is. It is ignored on purpose today ([task_search.go#L216-L218](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/models/task_search.go#L216-L218)), and a test expects that ([task_collection_test.go#L1278](https://github.com/go-vikunja/vikunja/blob/v2.8.0/pkg/models/task_collection_test.go#L1278)).

**Why this is backward compatible:**

- Only requests that answer 500 today change. They get an existing 400 code instead.
- Both errors are already in `isErrInvalidFilter`. Code that skips stored filters it cannot parse, for example the saved-filter Kanban listener, handles them without changes.
- No new flag is needed. Clients already get 4016 and 4017 for other invalid filters.

A test for each case would keep this from coming back.

## Alternatives

- **Support these filters.** Join `task_positions` for the current view when a filter names `position`, and outside a view refuse it as sorting does (4026). Also give range comparisons on users a defined meaning. This is more work, and that meaning is unclear.
- **Map database errors from the task query to a 400.** This is simpler, but it hides real database failures and gives no useful message.
- **Validate only on save.** Views that are already stored would keep failing with a 500.
````

## Trash and instance id in /info

**Where:** a public issue. **Decision log:** [Tasks](decisions.md#tasks), [Servers](decisions.md#servers), [Connections](decisions.md#connections), [Accounts and sign-in](decisions.md#accounts-and-sign-in).

**Title:** /info: report the trash (with its retention) and the instance id

````markdown
## Summary

Two small, backward-compatible additions to `GET /info` would let API clients, offline-first mobile apps in particular, stop guessing from the version string:

1. whether deleted tasks and projects go to the trash, and how long they stay there;
2. the instance's stable, random id, which the server already has, so a client can tell that two addresses lead to the same server.

Related: #3571 (the trash itself), #2393 (client compatibility through `/info`).

## Current behavior (v2.8.0)

**Trash**

- `VikunjaInfos` has no trash field (`pkg/routes/api/shared/info.go:38-62`). `BuildInfo` (`:137-215`) builds it, and `/api/v1/info` and `/api/v2/info` both return it.
- The retention is a constant: `TrashRetention = 30 * 24 * time.Hour` (`pkg/models/task_delete_cron.go:31-33`, "Hard-coded like the user deletion grace period"). The only place a client can read "30 days" is the OpenAPI descriptions (`pkg/routes/api/v2/tasks.go:117`, `projects.go:79`, `task_trash.go:38`, `project_trash.go:38`).
- The trash endpoints exist only in API v2 (`GET /tasks/deleted`, `POST /tasks/{task}/restore`, … in `pkg/routes/api/v2/task_trash.go:39-77` and `project_trash.go:39-86`). `Task.Delete` and `Project.Delete` soft-delete on both API versions (`pkg/models/tasks.go:2251-2296`, `pkg/models/project.go:1461-1469`), so a v1 delete also lands in the trash.
- Delete answers don't say where the item went:
  - v2 `DELETE /tasks/{task}` and `DELETE /projects/{id}` return an empty 204 (`tasks.go:296-307`, `projects.go:188-199`, `pkg/webtests/huma_task_trash_test.go:177-178`).
  - v1 returns `{"message":"Successfully deleted."}` (`pkg/web/handler/delete.go:61`).
- So a client can infer the trash only from `version`, which is unreliable:
  - `version.Version` defaults to `"dev"` (`pkg/version/version.go:25`) for builds made without the release ldflags.
  - Unstable images report a `git describe` string such as `v2.8.0-23-a1b2c3d` (`magefile.go:123-147`, `:194`). Semver reads that as a pre-release, which sorts *below* 2.8.0, so a strict version check says "no trash" on an unstable build that has one.

**Instance identity**

- The server already has a stable id. On every start `license.Init()` (`pkg/initialize/init.go:102`) loads or creates a random UUID in `license_status.instance_id` (`pkg/license/license.go:146-156`, `:348-376`). It is sent to the license server and shown to admins in the admin overview (`pkg/models/admin_overview.go:37`, `:81`), but `/info` doesn't return it.
- The closest public field, `frontend_url`, is `service.publicurl` (`info.go:146`). It defaults to empty (`pkg/config/config.go:390`) and changes exactly when the public address changes.

## Impact on clients

An offline-first app queues a delete and shows the result before the server has seen it. To choose between "Moved to trash, Undo" and "This can't be undone", and to promise "restorable for 30 days", the app has to know in advance what the server will do. Today that means:

- the trash, Undo and the delete wording all depend on a version comparison, with special cases for `dev` and `git describe` versions;
- "30 days" is hard-coded in the app's text, so if the retention changes or becomes configurable, the promise is silently wrong;
- the delete answer can't confirm it either.

Without the instance id, a client can only key accounts by the address it was given. The same server looks like two different servers when it is reached:

- over `http://` and `https://`,
- by a LAN name and by a public name, or
- after a move to a new domain.

When that happens:

- the user ends up with two accounts for one server, and every reminder the device schedules fires twice;
- the client can't recognise the new address as the same server until the user signs in there again, so it can't offer to move the account (for example from http to https). Today the user adds a new account and removes the old one, and changes the old account hasn't synced yet go with it.

## Proposal

Add these fields to `VikunjaInfos`, so v1 and v2 both return them:

```json
{
  "trash_enabled": true,
  "trash_retention_days": 30,
  "instance_id": "6f1c2b0e-4a7d-4c1e-9b3f-2d8e5a7c9f10"
}
```

- `trash_enabled`: true when deletes go to the trash. That is always the case from 2.8.0 on, and the name matches the existing `*_enabled` flags.
- `trash_retention_days`: taken from `TrashRetention`, so a later config option needs no API change.
- `instance_id`: the existing `license_status.instance_id`, or, if that one should stay between the instance and the license server, a second random UUID created and stored the same way. Either way it doesn't depend on config or the URL, so it survives a new `service.publicurl`, a new domain or a proxy change.

Clients detect support by the presence of the fields. When they are missing, a client keeps today's behavior: the version check, and accounts keyed by address.

Because the id is public, anyone can see that two addresses lead to one instance (for example a LAN-only name and a public one). If that matters to some admins, a config switch could hide it. A cloned database (for example a staging copy) shares the id. Clients would still check after login that the user is the same.

Optional: a v2 delete could add a response header with the time the item will be purged, keeping its 204. A 200 with a body would change the documented answer. The `/info` fields alone cover most of the need.

## Alternatives

- **Version check only (today):** fails on `dev` and `git describe` builds, and can't express a configurable retention.
- **Probing a trash endpoint** (e.g. `GET /api/v2/tasks/deleted/count`): shows whether the trash exists, but costs an authenticated request per account, on older servers relies on an error code, and still gives no retention.
- **Reading "30 days" from the OpenAPI descriptions:** that text is documentation, not a contract.
- **Using `frontend_url` as the identity:** it is often empty, and it changes with the domain, which is exactly the case to handle.
- **Matching the account after a second login** (user id, username, `created`): works, but only after the user signs in again at the new address, so the app can't offer the move up front.
- **Trying the existing token at the new address:** sends a credential to a server not yet known to be the same one.
````

## Position thresholds in the docs

The advisory [GHSA-fqwr-p5xj-xx36](https://github.com/go-vikunja/vikunja/security/advisories/GHSA-fqwr-p5xj-xx36) covers the renumbering across users and was fixed in v2.8.0 (fa6d994): an update that leaves a project below 0.1 now renumbers only the siblings the caller can write, other users' shared projects among them, plus the moved project. Releases from 0.21.0 to 2.7.1 renumber every sibling, at the top level those of every user on the instance. **Decision log:** [Projects](decisions.md#projects).

What remains is a docs request, as a small public issue. It is optional; skipping it is fine.

**Title:** docs: name the position thresholds for projects and tasks

````markdown
Since v2.8.0 (fa6d994, GHSA-fqwr-p5xj-xx36), a project position below 0.1 only renumbers the siblings the caller can write. Thanks for that. The thresholds themselves are still missing from the API docs:

- **Projects, 0.1:** an update that leaves a project's stored position below 0.1 renumbers its writable siblings (`pkg/models/project.go:1303`). `Project.position` only refers to `tasks.position`, and that field does not mention 0.1.
- **Tasks, 0.01:** a task position below `MinPositionSpacing` (`pkg/models/task_position.go:38`) recalculates every position in the view. The v2 description says "below the minimum spacing" but does not give the value.
- **v1 project update:** `POST /projects/{id}` always writes `position`. A body without it stores 0 and triggers the renumbering.
- **v1 formula:** the v1 description of the task position gives `task3.position = (task2.position - task1.position) / 2`. That is half the gap, not the midpoint. The v2 description already says midpoint.

Could the field descriptions name both values, in the v1 swagger and in the v2 OpenAPI? Then clients could stay above them on purpose. This matters for clients that cache positions and place a moved item at the midpoint of its cached neighbours. An unexpected renumbering changes every writable sibling's position for everyone they are shared with, so the next move from the cache can land in the wrong place.
````

## Bulk task updates: #4109

[go-vikunja/vikunja#4109](https://github.com/go-vikunja/vikunja/issues/4109) is closed, and its fix shipped in v2.7.1: from then on, the bulk update on v1 and v2 keeps assignees, reminders and `is_favorite` unless `fields` names them, and refuses an empty `fields` with 4036. Up to v2.7.0 every bulk update replaces them. **Decision log:** [Tasks](decisions.md#tasks), [Outbox](decisions.md#outbox).

No new ticket and, by default, no comment: a comment notifies everyone subscribed to the closed issue. Post the note below only if one for other client authors seems worth that.

````markdown
Thanks for fixing this, including the reminders and favorites, which the original report did not mention.

From v2.7.1 on, `POST /api/v1/tasks/bulk` and `PUT /api/v2/tasks/bulk` keep assignees, reminders and `is_favorite` unless `fields` names them (1b53a92, 26d09e4, 37b1c8c). They also refuse an empty `fields` with 4036 (34202ac).

A note for client authors who land here: up to and including v2.7.0, every bulk update does the following, whatever `fields` says:
- It replaces the selected tasks' assignees and reminders from `values`.
- It sets the requesting user's favorite from `values.is_favorite`.

A client that supports those servers should send a bulk update only when `/info` reports 2.7.1 or newer. Otherwise it should send one update per task. On v1, `POST /tasks/{id}` replaces assignees and reminders from the body as well (#3222), so each update has to carry the full sets.
````

## Partly reported

These reports cover part of a gap. Each line names the draft that links them.

- [go-vikunja/vikunja#3391](https://github.com/go-vikunja/vikunja/issues/3391) (idempotent task creation) and [#3395](https://github.com/go-vikunja/vikunja/issues/3395) (attachment hashes and idempotent uploads), both open: tasks and attachments only. [Idempotency keys](#idempotency-keys).
- The open OAuth-for-MCP pull requests [#4479](https://github.com/go-vikunja/vikunja/pull/4479) to [#4484](https://github.com/go-vikunja/vikunja/pull/4484): consent only for scoped requests, `iss` only while `service.publicurl` is set; the review of #4480 asks the consent question for unscoped requests. [OAuth session lifetime](#oauth-session-lifetime).
- The open draft pull request [#4020](https://github.com/go-vikunja/vikunja/pull/4020): Web Push for browsers, with rendered notifications only. [Push](#push).
- [#2379](https://github.com/go-vikunja/vikunja/issues/2379) (Quick Add with several labels answers "database is locked", closed as not planned): the browser's parallel requests only. [SQLite write locks](#sqlite-write-locks).
- [#1460](https://github.com/go-vikunja/vikunja/issues/1460) (live sync of the web UI, open): full state sync, broader than id-only hints. [WebSocket change events](#websocket-change-events).
- The forum topic [Impossible to switch off the rate limits](https://community.vikunja.io/t/impossible-to-switch-off-the-rate-limits/3873): the off switch only, written before the socket and the v2 routes shared the budget. [Unauthenticated rate limit](#unauthenticated-rate-limit).

## Not drafted

Candidates for a draft that were left out, and why:

- **Fixed in a newer release:** `"subscription": null` patches failing with 422 on followed tasks (2.5.0); every link-share guest listed with read permission (2.6.0); a deleted share's token getting a codeless 500 on v1 (coded since 2.7.0); no task-by-index route (added in 2.4.0); project identifiers unique only in exact case (2.3 only); unfollowing what a followed project covers refused with 403 (opt-outs since 2.6.0); a deleted done or default column kept on the view (cleared since 2.5.0); account-settings writes wiping `frontend_settings` (merge-patch since 2.7.0); the two-factor status carrying the secret (2.7.0); codeless refresh refusals and codeless 401s (coded since 2.7.0); the v1 token endpoint sharing the sign-in limit without `Retry-After` (its own `tokenrefreshlimit` since 2.7.0); a code not burned after a failed PKCE, `client_id` or `redirect_uri` check (burned since 2.7.0); a non-image original served in place of a preview (2.7.1); a non-member removed from a team silently (refused since 2.7.1); no trash at all (2.8.0; the missing `/info` flag is in [Trash and instance id in /info](#trash-and-instance-id-in-info)); reminders reaching creators and assignees who unfollowed (subscribers only since 2.8.0); write answers with `max_permission` 0 (before 2.6).
- **Old releases only:** the error-code renumbering of 2.7.0 (1025, 1026, 4013, 14001, 1022); 2.3 answering an unreadable project identifier with not found; releases before 2.7 hanging under SQLite immediate transactions; the 2.8.0 upgrade migration re-following tasks unfollowed on 2.7.1.
- **`per_page` capped without notice:** deliberate; v2's envelope returns the applied `per_page` and `total_pages`, `/info` reports `max_items_per_page`, and the app follows the returned page size; v1 is frozen.
- **v1 replace semantics and v1 `page=0`** (the v1 task POST and v2 PUT replacing everything, the v1 project update unable to clear a description, a v1 view update without `kind` turning into a list view, the v1 label update, `page=0` returning every row): v1 is frozen, and a release with a fix would also have v2, whose merge-patch the app already uses.
- **Favorites and saved-filter pseudo projects repeated on every page of the project list:** harmless; the app's list reader skips ids it has seen.
- **The refresh grant not checking `client_id`:** checking it would break the app's takeover of the previous app's session, which refreshes without a client id ([The previous app](decisions.md#the-previous-app)).
- **No `updated` bump for a label rename, a project identifier change, a project favorite toggle or a permission change:** derived or per-user values that the app reads whole every sync (the project and label lists with `expand=permissions`) or rewrites itself.
- **`GET /tasks` leaving out archived projects:** deliberate; the app reads archived projects one by one, and only the missing trace of archiving is a gap ([Removed tasks](#removed-tasks)).
- **Deliberate 2.8.0 limits and validation:** titles of at most 1000 code points, 100 reminders, repeats over 10 years refused, 10000 business days in a filter, JSON bodies with U+0000 refused with 400, unknown keys refused with 422 on v2, one reminder per moment, second-precision timestamps, the reminder cron sending up to 59 s early, the overdue digest by e-mail only.
- **Done-bucket semantics** (a move into or out of the done bucket sets done; a repeating task goes to the default bucket): deliberate design.
- **The long-lived link-share hash, share-token renewal that does not rotate, and access tokens valid up to 10 minutes after their session ends:** deliberate stateless-token design ([threat model](threat-model.md#7-residual-and-accepted-risks), R5 to R7).
- **"Mark all read" marking every notification read, and licensed routes answering 404:** deliberate.
- **Labels editable only by their creator although label lists carry no permission:** matches the server's own creator-only rule.
- **Moving a project under a new parent needing admin there:** every server from 2.3.0 asks for it, and the app checks it as well; not a server gap.
- **Text comparison in filters depending on the database** (SQLite byte order, PostgreSQL and MySQL collations): documented in the decision log, not a server bug the app needs fixed.
- **No gzip on `/api` answers** (`pkg/routes/static.go:278-285`, v2.7.0): a reverse proxy can compress, and leaving it out may be deliberate (BREACH), so it is not server-only.
- **Small answers the app copes with:** `max_file_size` reported as the raw config string, multi-file upload errors without the file name, the v2 authorize endpoint answering 500 to a wrong `response_type` on 2.7.0, and v1 storing reactions longer than v2 accepts; the app parses the size leniently, uploads one file per request and always sends `response_type=code`.
- **The Markdown PATCH trap** (`X-Vikunja-Format: markdown` re-converting the whole description on any patch): inferred only, and the app never sends Markdown.
- **Web-frontend bugs, not server ones:** the web dropping the app's sign-in on an invite registration, Quick Add Magic parser bugs (QA-1 to QA-21, proposed to the web separately), the web's count of direct children on delete, Gantt drawing mistakes.
- **Proxy or OS behavior, not the server's:** a proxy dropping `x-pagination-total-pages`, captive portals, nginx 495 and 496 pages, a server clock stepping back.
