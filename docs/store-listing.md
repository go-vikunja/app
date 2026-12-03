# Store listings

What the app's listings on Google Play and the App Store say, every form both consoles ask, the answers and why, and what is still to do (step 37c; since step 38f for the official app in Vikunja's accounts, [Releases](decisions.md#releases)). The answers follow the stores' own help pages, read on 2026-11-02 and linked in [Sources](#sources); where a page says nothing about an app like this one, a client of servers that other people run, the entry says so. None of this is legal advice.

The decisions behind it:

- The name in both stores is **Vikunja**, the official app's, since step 38a ([Identity and scope](decisions.md#identity-and-scope)). No text calls the app unofficial; the keywords leave out "Vikunja", which the stores index with the name.
- The reviewers use **Vikunja's public demo** (`try.vikunja.io`, account `demo`, password `demo`) through the app's "Try the public demo".
- Play's Data safety form is answered **cautiously**: what the app sends to the user's server counts as collected, not shared; encryption in transit is "No", because plain `http` can be allowed ([Connections](decisions.md#connections)).
- **No location** in Play's Data safety: the app has no location permission and never reads the device's location, and it removes the location from photos and videos from the photo picker, the camera and, on Android, shares, and since step 40h from pictures picked as files; a file whose location it cannot remove is skipped unless the user uploads it anyway, and a location that stays in an attachment is part of content the user chose ([Data safety](#app-content)). [uncertain]
- Defaults the maintainer did not object to: no exact-alarm and no foreground-service declaration, target audience 18 and over, content rating for all ages (4+) with "users interact", all countries except mainland China, free without ads, purchases or donations, "Create account" kept, with the deletion steps on the help page.

The decisions of step 38f ([Releases](decisions.md#releases); the rest are defaults nobody objected to):

- **The app's pages are on vikunja.io** ([The website](#the-website)): a section "Mobile app" in Vikunja's privacy policy, the help page `/help/mobile`, which also says how to delete an account, and Vikunja's imprint. Their texts are drafts in [vikunja-io-drafts.md](vikunja-io-drafts.md), which kolaente puts into the website. Until step 38f the pages were on the maintainer's former website, which took them offline before any build or listing used them.
- **US English** (`en-US`) replaces British English in both stores, with the glossary's terms, and the descriptions say that the app has no server of its own, not that the developer runs none ([Texts](#texts)).
- **Play's short description** stays the old listing's, kolaente's "Plan your projects with the elegance of a sloth on a sunny day.", in German too.
- **Data safety:** the union of the old app's declaration and the new app's, and encryption in transit "No" ([Data safety](#app-content)). The union also declares the old app's opt-in crash reports to Sentry, which its declaration left out (found in the step's review), and since step 41 the new app's own opt-in crash reports ([Diagnostics](decisions.md#diagnostics)). **Apple's privacy label** is open until the Apple account is decided.
- **Contacts** name no person: `hello@vikunja.io` in public, `security@vikunja.io` for security, and for App Review and the testers an address that kolaente sets up for the app's maintainers, `hello@vikunja.io` until it exists. The App Store copyright is "2026 Vikunja and contributors".
- **Play's closed test** of 12 testers for 14 days does not apply, as `io.vikunja.app` is in production; the beta goes to Play's open testing track `beta` ([Testing and production](#testing-and-production)).
- **All 20 Play screenshots are retaken** with the current build ([Screenshots](#screenshots)).

Step 40a, in review ([Releases](decisions.md#releases)): the descriptions say what needs a connection and that Vikunja sends no push notifications ([Texts](#texts)), Play's What's new of each release comes from `changelogs/` and goes up with the release ([The files](#the-files)), the release scripts check the addresses of [The website](#the-website), and the English demo data is spelled the US way ([Screenshots](#screenshots)).

## The files

The listings live in `fastlane/` in the layout of fastlane's [supply][fastlane-supply] (Play) and [deliver][fastlane-deliver] (App Store). fastlane itself is not installed or run: the Play listing's texts and graphics go up through the workflow "Store listing" and `tool/ci/play_listing.py` ([releasing.md](releasing.md#the-workflow-store-listing)), and the App Store's are copied into App Store Connect by hand. English (`en-US`) is the default listing on both stores, German (`de-DE`) the second. Only these two are in the repository: Play may translate the listing into other languages by machine, and the store texts are not on Crowdin, so a pull request that changes an English store text changes the German one too.

| Files | What | Limit |
|---|---|---|
| `fastlane/metadata/android/<locale>/title.txt` | Play app name | 30 characters |
| `…/short_description.txt` | Play short description | 80 characters |
| `…/full_description.txt` | Play full description | 4000 characters |
| `…/changelogs/<version code>.txt` | Play "What's new" of a release, which `tool/ci/play_upload.py` sends with it (step 40a); required in en-US for production, in both languages or neither; 1000001 (1.0.0-beta.1) and 1000099 (1.0.0) exist | 500 characters |
| `…/images/phoneScreenshots/`, `tenInchScreenshots/` | Play screenshots, from `tool/store_screenshots.sh`, uploaded in file-name order | 8 per type |
| `…/images/icon.png`, `…/images/featureGraphic.png` | a language's own Play icon and feature graphic, which the upload takes in place of `branding/png/play-icon-512.png` and `branding/png/feature-graphic-1024x500.png`, the ones of every language otherwise ([Graphics](#graphics)); neither exists | 512 × 512, 1024 × 500 |
| `fastlane/metadata/<locale>/name.txt` | App Store name | 30 characters |
| `…/subtitle.txt` | App Store subtitle | 30 characters |
| `…/promotional_text.txt` | App Store promotional text, changeable without a new version | 170 characters |
| `…/description.txt` | App Store description | 4000 characters |
| `…/keywords.txt` | App Store keywords, comma-separated, no spaces | 100 bytes |
| `…/release_notes.txt` | "What's New"; empty, because a first version has none | 4000 characters |
| `…/support_url.txt`, `privacy_url.txt`, `marketing_url.txt` | The app's pages on vikunja.io, the same in both languages (vikunja.io is English only): `privacy_url.txt` https://vikunja.io/privacy/, `support_url.txt` and `marketing_url.txt` https://vikunja.io/help/mobile ([The website](#the-website)) | |
| `fastlane/metadata/copyright.txt` | `2026 Vikunja and contributors` | |
| `fastlane/metadata/primary_category.txt` | `PRODUCTIVITY` | |
| `fastlane/metadata/review_information/` | App Review: `notes.txt` (4000 bytes), `demo_user.txt` and `demo_password.txt` (`demo`, public: the demo server shows them itself), `email_address.txt` (`hello@vikunja.io`, until kolaente sets up the address that reaches the app's maintainers) | |
| `fastlane/screenshots/<locale>/` | App Store screenshots, from `tool/store_screenshots.sh`; App Store Connect sorts them by size | 10 per size |

The limits are the stores' ([Play listing][play-listing], [Play assets][play-assets], [App information][apple-app-info], [Platform version information][apple-version-info]); `tool/check_store_metadata.py` checks them:

```sh
python3 -I tool/check_store_metadata.py            # the texts, US spelling, the URLs, the email and the copyright
python3 -I tool/check_store_metadata.py --strict   # before submitting: the screenshots too
```

It checks that both languages have every file and nothing else, the limits (the keywords and the review notes in bytes, as Apple counts them), that the name, subtitle and keywords name no other product or company, that `title.txt` and `name.txt` are exactly "Vikunja" and no keyword names it, that no text calls the app unofficial (step 38a), that the English texts and the review notes use US spelling and the glossary's terms (no colour, favourite, organise, tyre or tick off; step 38f, `tyre` since step 40a), that a changelog is named `<version code>.txt`, exists in both languages and follows the rules of the other texts (step 40a), that the short fields make no ranking, price or call-to-action claim and contain no emoji, that neither store's texts name the other platform ([App Review Guideline 2.3.10][apple-guidelines]), the keyword format, the category, that the URLs, the email and the copyright are those under [The website](#the-website), that each German description has the English one's paragraphs with their lines and bullets in the same order, every screenshot's size and alpha channel, that no two screenshots of a folder are the same image, and that Play's phone and tablet screenshots are named after the motifs of `tool/store_screenshots.sh` (`<number>-<motif>.png`). `--strict` also fails while a store's minimum set of screenshots is missing, or a motif in a Play folder that has screenshots. The checks job runs its tests (`tool/ci/test_check_store_metadata.py`), and one of them checks the committed listing. `app/test/l10n/store_listing_languages_test.dart` checks that the "Languages:" line of the English descriptions and the "Sprachen:" line of the German ones name exactly the languages in `shippedLocales`.

### The website

The app's pages are part of vikunja.io, which Vikunja's repository [go-vikunja/website](https://github.com/go-vikunja/website) builds and its maintainers publish ([Releases](decisions.md#releases)). This repository only links them, and keeps the drafts of their texts in [vikunja-io-drafts.md](vikunja-io-drafts.md), which kolaente puts into the website. Until they are published, the privacy policy has no section on the app, `/help/mobile` does not exist and the imprint does not name the app; that is a limit, and no build is distributed before then. Since step 40a the release scripts refuse until then ([Releases](decisions.md#releases)). vikunja.io is English only, so every language of the app and both listings use the same addresses:

| What | URL | Used by |
|---|---|---|
| Privacy policy, the app's section | `https://vikunja.io/privacy/#mobile-app`, the section "Mobile app" | the About page in every language |
| Privacy policy, the whole page | `https://vikunja.io/privacy/`, with the controller and the rights first | `privacy_url.txt` (en-US, de-DE), Play's privacy policy, App Store Connect's App Privacy |
| Help | `https://vikunja.io/help/mobile`, a help page like the desktop app's `/help/desktop` | `support_url.txt` and `marketing_url.txt` (en-US, de-DE), Play's contact website, the About page's "Help and bug reports" |
| Account deletion | `https://vikunja.io/help/mobile#delete-your-account`, the heading "Delete your account" | Play's deletion URL |
| Legal notice | `https://vikunja.io/imprint/`, whose scope sentence names the Vikunja apps | the About page; no store asks for it |
| Security | `https://vikunja.io/security/`, with the PGP key; `security@vikunja.io` | [SECURITY.md](../SECURITY.md), the help page |
| Email | `hello@vikunja.io` | Play's developer email (as today), the help page, the privacy section, the written source offer (`WRITTEN_OFFER_CONTACT` in `tool/build_android_notices.py`: "Ask the Vikunja project at hello@vikunja.io.") |
| Email for App Review and the testers | an address kolaente sets up that reaches the app's maintainers; `hello@vikunja.io` until it exists | `review_information/email_address.txt`, App Review, TestFlight's feedback email, the feedback channel of Play's open test, the tester texts of [beta.md](beta.md#texts-for-testers) |
| Copyright | `2026 Vikunja and contributors`, the line of `LICENSE` with the year | `copyright.txt` (App Store) |

The About page's links are in `app/lib/app/legal.dart` (`WebsitePage`, one `address` each), and `tool/check_store_metadata.py` holds the store values; a change goes into both, `RELEASE_WEBSITE_PAGES` in `tool/ci/release_lib.sh`, this table and the drafts; `tool/ci/test_website_pages.py` fails until they agree. Since step 40a the release builds (`release_build.sh` and `ios_release.sh`) check every address of this table but Security: each must answer 200 signed out after redirects over https only; the anchors are not checked, so they are opened by hand before the first release. The anchors come from the headings "Mobile app" and "Delete your account", and the help page's address from its slug `mobile`, so these keep their words. Once the URLs are in the stores, they must not change. From step 37c to step 38f the pages were on the maintainer's former website, each in English and German.

### Texts

- **Honest:** every feature named is in the app on that platform (the README's [Features](../README.md#features)); nothing is "best", "new" or "free" in the short fields. The Play texts mention Android's share target, wallpaper colors and screenshot blocking; the App Store texts leave them out and name Face ID, the Home Screen and the Lock Screen instead, and their descriptions add "iOS 17 or later" („ab iOS 17“) for the widgets, which the app offers only from then ([Notifications and widgets](decisions.md#notifications-and-widgets)).
- **Vikunja:** the name (`title.txt`, `name.txt`), and in the descriptions; not in the keywords, which the stores index with the name. The first paragraph of each description says that Vikunja is the open-source task manager you can run on your own server and that this is its app for the platform; `tool/check_store_metadata.py` fails on a text that calls the app unofficial and on a name other than "Vikunja" (step 38a).
- **No server of its own:** since step 38f the descriptions and the review notes say "The app has no server of its own: it talks only to the servers you add." (German: „Die App hat keinen eigenen Server: Sie spricht nur mit den Servern, die du hinzufügst.“). Before, they said that the developer runs no server, which is false now that Vikunja, which runs the public demo and Vikunja Cloud, publishes the app. Since step 41 the sentence names the crash reports the user allows as the one exception, "The app has no server of its own: apart from crash reports you allow, it talks only to the servers you add." („Die App hat keinen eigenen Server: Bis auf Absturzberichte, die du erlaubst, spricht sie nur mit den Servern, die du hinzufügst.“), and "No ads, no analytics, no tracking" lost "no crash reporting" ([Diagnostics](decisions.md#diagnostics)); the maintainer confirms the wording.
- **Not in the app (yet):** the descriptions' last section before "Open source", „Noch nicht in der App“, names what the web has and the app lacks: time tracking, keyboard shortcuts and changing dates on the Gantt chart, and, on the server's web pages that the app opens, changing the password, email or two-factor authentication, data export and deleting the account ([Accounts and sign-in](decisions.md#accounts-and-sign-in)). The reminder line names the snoozes of each platform: an hour or tomorrow on Android, also ten minutes on iOS ([Notifications and widgets](decisions.md#notifications-and-widgets)).
- **Offline and sync:** the descriptions' section "Offline and sync" („Offline und Synchronisierung“) says that a task opened online shows its comments, reactions and attachments offline as they were then, that writing comments and reactions and managing projects, board columns, teams and shares needs a connection, and that labels and attachments added offline are sent later. A line under the reminders says that Vikunja sends no push notifications, so a reminder added on the web, or a task assigned there, reaches the device with the next sync. The review notes say the same in short.
- **Language:** US English, like the app (step 38f), and German (du), as in the [glossary](glossary.md), since step 38e with the terms of Vikunja's German translation („Account“, not „Konto“), with the app's own names for screens and features (Overview/Überblick, Upcoming/Anstehend, Quick Add Magic, App lock/App-Sperre). The German Play text calls the exact-alarm permission by the app's own words, "genaue Alarme", because Android's German name for the system page was not checked.
- **The languages:** each description names the app's languages in a line of its own, "• Languages: English and German." and „• Sprachen: Deutsch und Englisch.“, which `app/test/l10n/store_listing_languages_test.dart` compares with `shippedLocales`; a language added to the app goes into these lines too ([CONTRIBUTING.md](../CONTRIBUTING.md#adding-a-language)). The German Play description, the longest, keeps room for a few more names: `tool/ci/test_l10n_ship.py` ships the three languages not yet shipped with the longest German names and fails, naming the description, when one no longer fits, and `tool/l10n_ship.py` names a description that a new name pushes over its limit in the Crowdin pull request's text; either is then shortened on `main` in both languages.
- **Short description (Play):** kolaente's "Plan your projects with the elegance of a sloth on a sunny day." („Plane deine Projekte mit der Eleganz eines Faultiers an einem sonnigen Tag.“); our line "The app for your Vikunja server: tasks offline, with reminders and widgets." opens the full description. The App Store subtitle stays ours.
- **Open with kolaente:** whether the full description keeps the sloth line's spirit, and whether it names Vikunja Cloud among the servers ("your own, your organization's or a hosted one" today).
- **Promotional text** (App Store only) can change at any time without a review; use it for news.

## Graphics

| Asset | File | How |
|---|---|---|
| Play icon | `branding/png/play-icon-512.png`, 512 × 512, 32-bit PNG (an opaque alpha channel), sRGB | the full-bleed iOS icon scaled down; Play rounds the corners and adds the shadow itself ([icon specification][play-icon-spec]) |
| Play feature graphic | `branding/png/feature-graphic-1024x500.png`, 1024 × 500, 24-bit PNG without alpha | the llama of the iOS dark icon, centred and flush with the bottom, on `#196AFF` ([Identity and scope](decisions.md#identity-and-scope)); no text, so one graphic serves both languages ([assets][play-assets]) |
| App Store icon | none to upload | App Store Connect takes the 1024 × 1024 icon from the build's asset catalogue |

`branding/build-store-graphics.sh` makes both Play graphics from the icons in `branding/png/` (see [branding/README.md](../branding/README.md)). The icon and the feature graphic stay as they are in step 38f.

## Screenshots

*Step 38f: all 20 Play screenshots, phone and tablet in en-US and de-DE, were retaken on 2026-11-17 with the build of that day, because the German ones still showed „Konto“, the tablet ones lacked the project tree and the task views predated steps 37h and 37k. The session used two emulators made for it (`Vikunja_Screens`, `Vikunja_Tablet`), as every session uses emulators made for it, never a developer's own, the test server with the seeded users, and the maintainer's sign-in once per device; agents never type credentials. The App Store's sets wait for the 1.0.0 submission.*

*All 20 were retaken again on 2026-11-27, with the build of `main` of that day, the demo data seeded just before in each language and the same two emulators; the app had changed since 2026-11-17 (the project tree, the sync and the sharing, among others). Before each submission they are taken once more, as the session below says.*

*Step 40a ([Releases](decisions.md#releases)): the English demo data's inbox task is "Change the tires" since then; the en-US phone screenshot 06 and the tablet's 03, which showed "Change the tyres", were retaken with it on 2026-11-17.*

*The en-US phone screenshot 02 of 2026-11-27 was a copy of 03, the Kanban board, and the phone shots of that session showed 12-hour times beside the tablet's 24-hour ones, because the app was running when the script switched the clock. All 16 phone screenshots, 01 to 08 in en-US and de-DE, were retaken on 2026-12-01 with the build of `main` of that day (the task sheet without the status line and the reaction row), motifs 07 and 08 for the first time. The tablet ones are those of 2026-11-27 and still show the task sheet's earlier header; the home screen of 08 shows the launcher's date in the emulator's English.*

**Motifs** (`tool/store_screenshots.sh --list`), each in English and German:

| Form | Motifs |
|---|---|
| Phone | 01 Overview (scrolled so that the New task button covers no section's count), 02 a project's list (Work / Arbeit), 03 its Kanban board, 04 the task detail (Fix the dishwasher / Spülmaschine reparieren, its sheet pulled up and at its top: the title, the date, priority, progress and label; its checklist does not fit beside the title in 16:9), 05 the New task sheet, 06 Upcoming (scrolled to the end of its list: the days after tomorrow, one after the other, without repeating the Overview and with the New task button over empty space), 07 the Overview in the dark theme, 08 the home screen with the Tasks widget (Aufgaben) of Upcoming (Anstehend), which the listing advertises; eight, Play's most |
| Tablet | 01 the Overview with Fix the dishwasher / Spülmaschine reparieren in the pane beside it, 02 Work / Arbeit's Kanban board with its three columns, 03 Upcoming with Prepare the 1:1 with Lena / 1:1 mit Lena vorbereiten in the pane, 04 Work / Arbeit's list with Finish the quarterly report / Quartalsbericht fertigstellen in the pane; four, because Google promotes an app on large screens only with at least four. *Note 2026-11-10, step 36g ([Look and layout](decisions.md#look-and-layout)): 02 and 04 were taken on 2026-11-03, before the project tree's column; retaken at this size, they show the tree beside the project.* |

**Devices and sizes:**

| Store | Device | Size | Rule |
|---|---|---|---|
| Play phone | `Vikunja_Screens`, a Pixel 9 emulator from a Google Play system image (1080 × 2424; [creating it](development.md#update-and-smoke-tests-on-an-emulator)), window set to 16:9 by the script | 1080 × 1920 | 2–8 screenshots; JPEG or 24-bit PNG without alpha; sides 320–3840 px, the long side at most twice the short one; at least 4 of at least 1080 px for promotion ([assets][play-assets]) |
| Play tablet (optional) | `Vikunja_Tablet`, a Pixel Tablet emulator from a Google Play system image (2560 × 1600), 16:9 by the script | 2560 × 1440 | sides 1080–7680 px; Google promotes large screens with at least 4 |
| App Store iPhone 6.9" | iPhone 17 Pro Max simulator | 1320 × 2868 | no alpha, 1–10 per size and language ([screenshot specifications][apple-screenshots]) |
| App Store iPhone 6.3" | iPhone 17 Pro simulator | 1206 × 2622 | Apple's page names this size as required in its text and the 6.9" one in its table, so both are uploaded |
| App Store iPad 13" | iPad Pro 13-inch simulator | 2064 × 2752 | required, because the app runs on iPad |

**The session** (the maintainer signs in once per device; everything else can be scripted):

1. Start the local test server and create both test users: `docker-compose -f test_servers/docker-compose.yaml up -d`, `tool/wait_for_test_servers.sh`, `tool/seed_e2e_user.sh`, `E2E_USER_ENV=test_servers/seed/e2e-user-2.env tool/seed_e2e_user.sh`.
2. Seed the demo data: `python3 -I tool/seed_demo_data.py --lang en`. The English and the German set have the same projects, labels, tasks, saved filter and board; `--reset --lang de` replaces one with the other on the same account, so nobody has to sign in again; on Vikunja 2.8.0, whose deleted projects keep their identifier in the trash, it deletes the demo projects and tasks from the trash for good. Dates are relative to the moment of seeding, at full hours, so seed shortly before.
3. On each device, sign in to `http://localhost:34527` with the E2E user (the Android emulator needs `adb reverse tcp:34527 tcp:34527`, and a Google Play system image: the sign-in goes through the browser, and an AOSP image has only the WebView Browser Tester, without Custom Tabs) and wait for the first sync. The app's language set to the listing's (Android 13 and later: `adb shell cmd locale set-app-locales io.vikunja.app --locales en-US`; iOS: the app's language in Settings), and the Tasks widget of Upcoming on the home screen for motif 08, placed once per device at the full width.
4. Run `tool/store_screenshots.sh android <emulator serial> <en-US|de-DE> <phone|tablet>` or `tool/store_screenshots.sh ios <simulator UDID> …`. It refuses anything but an emulator (`emulator-<port>` that reports itself as one) or a booted simulator. It sets a clean status bar: a full battery and Wi-Fi, no notifications, on Android no mobile signal and the 24-hour clock (Android's SystemUI demo mode; `xcrun simctl status_bar … override` on iOS), and at each shot the device's own time, which the Overview's greeting and the due times follow; light mode, and dark mode for motif 07 alone; on Android also a 16:9 window. When it switched Android's clock to 24 hours, it restarts the app, which takes the clock format only when it starts. Then it asks for one motif after the other; open the motif and press Enter, `s` skips, `q` ends. Each screen is saved without alpha under the paths above; a screen that the file of another motif shows too, the status bar and its clock aside, as when the screen still shows the motif before, is not saved, and the script asks again. On exit, also after Ctrl-C or an error, it ends the demo mode and restores the clock format, the theme, the window size and the density, or clears the status bar and restores the appearance. `--no-wait` with motif names takes them at once, for a device that already shows them; on Android it refuses while the 24-hour clock is off, as the app shown would keep its 12-hour times.
5. Pull to refresh after a `--reset`, set the app's language, then take the other language. A page of a project the reset deleted says it is gone; go back to the list. Quick Add Magic knows only English words, so the German New task sheet gets its date from the date row („Morgen“) instead of the title.
6. `python3 -I tool/check_store_metadata.py --strict`: after a Play session no error under `fastlane/metadata/android/` (the App Store's sets fail until their session on the simulators), after that session none at all; then look at every screenshot: each its motif, the times in 24 hours, no stranger's data, nothing but the app's own screens and the home screen (no web sign-in page with Vikunja's branding), German screens with German data.

## Google Play Console

The app is `io.vikunja.app` in Vikunja's developer account (developer name "Vikunja"), where it is in production ([Identity and scope](decisions.md#identity-and-scope)). Play shows that account's identity under "About the developer" ([developer identity][play-identity]); the identity, the contact details and the trader status are the account's, not this repository's. The maintainer works in the Console with the permissions kolaente grants the maintainer for this app ([beta.md](beta.md#what-kolaente-does)); until then kolaente enters the answers below. The main store listing's texts and graphics come from the repository through the workflow "Store listing", with a service account of its own that holds only "Manage store presence" for this app ([releasing.md](releasing.md#the-workflow-store-listing)); everything else is entered by hand.

### Store presence

| Form | Answer | Why |
|---|---|---|
| Main store listing | the files above, which the workflow "Store listing" uploads: en-US default (check that the listing's default language is en-US; the workflow warns otherwise), de-DE added as a translation; icon, feature graphic, phone and tablet screenshots, which replace the old two. Any other translation the old listing has, and old screenshots of a type the repository has no files of, are removed or replaced here: the workflow leaves them, naming such screenshots in a warning | [Listing][play-listing], [assets][play-assets] |
| Store settings › App category | App, Productivity | a task manager |
| Store settings › Contact details | email: `hello@vikunja.io` (as today); website: `https://vikunja.io/help/mobile` (today `https://vikunja.io/`); no phone | the email is required and shown; the website is recommended ([listing][play-listing]) |
| Privacy policy | `https://vikunja.io/privacy/` (as today), with the section "Mobile app" | public, not a PDF, names the app; also linked on the app's About page ([User Data policy][play-user-data]) |
| Countries and pricing | all countries; free; no in-app products | decided; a free app cannot become paid later |

### App content

| Declaration | Answer | Why and source |
|---|---|---|
| App access | "All or some functionality is restricted", with the instructions below | Sign-in details must work at any time, from anywhere, in English, without two-factor ([sign-in details][play-sign-in]) |
| Ads | No | no ads, no house ads ([app content][play-app-content]) |
| Content rating | the IARC answers below | apps without a rating are removed ([content ratings][play-content-rating]) |
| Target audience and content | 18 and over only; the listing does not appeal to children; "Restrict minor access" off | any younger group brings the Families policy ([target audience][play-target-audience]) |
| News apps | No | not a news app ([news][play-news]) |
| Data safety | the answers below | every app completes it ([Data safety][play-data-safety]) |
| Government apps | No | [government apps][play-government] |
| Financial features | "My app doesn't provide any financial features" | required of every app, testing tracks included ([financial features][play-financial]) |
| Health apps | "My app does not have any health features" (confirm the label) | required of every app ([health][play-health]) |
| Advertising ID | No | the merged manifest has no `com.google.android.gms.permission.AD_ID`; `tool/check_exported_components.py` fails CI on any permission that its allowlist `PERMISSIONS` lacks, so a plugin that adds it shows before a release |
| Foreground service permissions | nothing to declare | Only the workmanager plugin brings `SystemForegroundService`, with the type `shortService`, which is not among the types Play asks about ([foreground services][play-fgs], [service types][android-fgs-types]); the app runs expedited work only from Android 12 on (the widget worker and the worker that holds the process for a notification action), where WorkManager needs no foreground service, and the background sync never, so the service never starts (`workmanager_background_scheduler.dart`, `WidgetActionsWorker.kt`, `ActionHoldWorker.kt`). If the Console still asks, say exactly that. `PERMISSIONS` in `tool/check_exported_components.py` pins `FOREGROUND_SERVICE` and `FOREGROUND_SERVICE_SHORT_SERVICE`, so a type Play asks about, such as `FOREGROUND_SERVICE_DATA_SYNC`, which workmanager merges in only with its Gradle property `workmanager.enableDataSyncForegroundService`, fails CI. |
| Exact alarms | no declaration | Play's declaration is for `USE_EXACT_ALARM`, which only alarm, timer and calendar apps may use; the app uses `SCHEDULE_EXACT_ALARM`, which the user grants on Android's "Alarms & reminders" page and which needs no declaration ([permissions policy][play-permissions], [scheduling alarms][android-alarms]). If the Console asks after the upload: the app is not an alarm or calendar app, it asks the user for the permission and falls back to inexact alarms without it. This corrects the earlier decision log, which expected a declaration. |
| Full-screen intent, photo and video permissions | none | no `USE_FULL_SCREEN_INTENT`, no `READ_MEDIA_*` in the merged manifest, which `PERMISSIONS` in `tool/check_exported_components.py` keeps so; photos come through the system's photo picker |
| Trader status (EEA and UK) | Vikunja's account's | set for the developer account, not per app ([trader status][play-trader]) |

**App access instructions** (Play, English):

- Name: Public demo server. Username: `demo`. Password: `demo`.
- Any other instructions: "The app is a client for Vikunja servers; it has no accounts of its own. Open the app, tap "Try the public demo" (https://try.vikunja.io, run by the Vikunja project), then "Continue to sign-in", and sign in on the server's page with demo / demo. The account is shared and the server is reset at irregular intervals, so tasks from other visitors may appear, or none; "New task" on the Overview creates one. Content lives on the user's own server and is visible only to people they share a project with; its operator moderates it."

**Content rating** (IARC; the questions' wording is from the research, confirm it in the Console):

| Question | Answer |
|---|---|
| Category | Utility, Productivity, Communication or Other |
| Violence, fear, sexuality, nudity, language, drugs, alcohol, tobacco, gambling, crude humour, hate | No |
| Users can interact or exchange content | Yes: comments, @mentions, shared projects and attachments among the people on one server |
| Shares the user's location | No: the app has no location permission, never reads the device's location and has no feature that shares a location; only an attachment the user chose can still carry one in its metadata, in the cases "Why no location" names (see Data safety) |
| Digital purchases | No |
| Unrestricted internet or browser | No: links open in the external browser |

Expected: PEGI 3, USK 0, ESRB Everyone, with "Users interact", like the old Vikunja app's and Nextcloud's. Play's UGC policy asks apps with user content for reporting and blocking ([UGC][play-ugc]); the app has no public content and no discovery of strangers, and the server's operator moderates, which the instructions say. If review asks for more, a "report to whoever runs the server" action is the fallback.

**Data safety** (since step 38f the union of the old app's declaration and the new app's, with the old app's opt-in crash reports added in the step's review and the new app's in step 41, [Diagnostics](decisions.md#diagnostics)):

| Data type | Collected | Shared | Optional | Purpose | In the app | Declared by |
|---|---|---|---|---|---|---|
| Personal info › Name | yes | no | yes | App functionality, Account management | the display name, changeable in Account settings | both |
| Personal info › Email address | yes | no | yes | App functionality, Account management | the new app never sends the user's own address; only a typed address of someone else, when looking people up to share with, reaches the server as a search | the old app |
| Personal info › User IDs | yes | no | no | App functionality, Account management | usernames and user ids in every request, share, assignment and mention | both |
| Photos and videos › Photos, Videos | yes | no | yes | App functionality | attachments and the avatar; their location is removed where the app can (see "Why no location") | the new app |
| Files and docs | yes | no | yes | App functionality | attachments; a picture picked as a file loses its location where the app can remove it (since step 40h), other files are uploaded unchanged; on Android a photo or video shared into the app loses its location where the app can remove it, whatever type the other app gave it; a document that embeds a photo, such as a PDF, keeps that photo's (see "Why no location") | the new app |
| Messages › Other in-app messages | yes | no | yes | App functionality | comments and reactions | the new app |
| App activity › Other user-generated content | yes | no | no | App functionality | tasks, projects, descriptions, labels, saved filters, teams | the new app |
| App info and performance › Crash logs | yes | no | yes | Analytics | since step 41 the new app sends a crash's or an error's type and stack trace to Vikunja's Sentry, only once the user allows it; the old app sends its errors with their stack traces to Sentry once the user turns it on | both (opt-in Sentry) |
| App info and performance › Diagnostics | yes | no | yes | Analytics | with each of those reports the new app's redacted warnings before it, the app version, the device model and the system version; the old app's Sentry traces and profiles | both (opt-in Sentry) |
| App info and performance › Other app performance data | yes | no | yes | Analytics | none; the old app's logs, which it also sends to Sentry | the old app (opt-in Sentry) |

- **Why the union:** Play's section is "the sum of" the app's data collection across all its versions currently distributed on Google Play, testing tracks included, internal testing excepted ([Data safety][play-data-safety]). The old app's versions stay distributed until the new app has replaced them on every track, so the form keeps the old declaration (Name, Email address and User IDs, for App functionality and Account management, deletion on request), adds what the old app sends but its declaration leaves out (Crash logs, Diagnostics and Other app performance data, see "Why App info and performance") and adds the new app's types. Once no track serves an old version, Email address, Account management and Other app performance data may go, and Crash logs and Diagnostics stay for the new app; whether a staged rollout counts the old version as distributed until it is complete is not stated. [uncertain]
- **Why "collected":** Google counts any transmission off the device as collection, with no exception for a server the user chooses; its closest FAQ, uploads to the user's own cloud drive, needs the app never to access the data, which a task client does. Over-declaring breaks no rule, under-declaring does ([Data safety][play-data-safety]). The privacy section says that Vikunja receives none of it, except through the servers it runs itself, the public demo and Vikunja Cloud.
- **Why not "shared":** what reaches other people (shared projects, comments, assignments) goes there through the user's own action on the user's server, which Google exempts.
- **Why App info and performance:** since step 41 the new app sends crash reports to Vikunja's Sentry once the user allows them, asked once after the first sign-in and off by default, so both types are optional; Sentry processes them for Vikunja as a service provider, so they are not shared ([Diagnostics](decisions.md#diagnostics)). A build without the project's key sends none, which over-declares and breaks no rule. The old app's builds, up to the last commit of go-vikunja/app's `main` on 2026-11-03, send crash reports, traces, profiles and logs to Sentry (`sentry_flutter` and `sentry_logging`; `SentryFlutter.init` in its `lib/main.dart`, with every trace and profile sampled) once the user turns on "Enable Sentry" in its settings or answers "Yes" to the dialog its sign-in screen shows once. It is off by default, so the types are optional. Sentry processes the reports for the developer as a service provider, so they are not shared. The old listing's declaration does not name them, and step 38f's first answers followed only that declaration. Google counts what an app's SDKs send ([Data safety][play-data-safety]). Whether Sentry's installation id also makes Device or other IDs one of the old app's types is not established. [uncertain]
- **Purpose:** App functionality; Account management for the old declaration's types; Analytics for the crash and performance types, the old app's and since step 41 the new app's crash logs and diagnostics ([Diagnostics](decisions.md#diagnostics)), as Google's Analytics covers data about how the app performs ([Data safety][play-data-safety]). Account management means an account with the developer; now that Vikunja publishes the app and runs the public demo and Vikunja Cloud, an account there is one.
- **Why no location:** the app has no location permission and never reads the device's location. On Android and iOS it removes the location from photos and videos the user picks in the photo picker or takes with the camera, since step 40h also from pictures picked as files, and on Android also from photos and videos shared into the app from another app, before they are stored for upload. On Android it writes a JPEG, PNG or WebP again without its GPS tags and otherwise blanks the GPS values, GPS in XMP and a video's location boxes in place, as Android's own MediaProvider does for apps without the media location permission, without encoding or remuxing anything; the zeros left behind are no location, though some apps show a zeroed photo at 0° N, 0° E. Where it finds a location it cannot remove, the user decides since step 40h: a picked file is skipped, also when the question "Upload with location?" is dismissed, unless the user chooses Upload there, and a shared file is marked "location couldn't be removed" and asked about the same way on Create or Add. A location the app does not find stays in the file, as the privacy policy says: on Android for example a location that a video records in a track of its own (action cameras, dashcams), the video in a motion photo and further images after a photo's first, place names such as the city or the country, a location in a camera maker's own metadata, and formats the app does not read (GIF, WebM, MKV). A file other than a picture picked with the file picker ("as a file"), a video for example, is uploaded unchanged and can contain a location if the file has one. What stays is content the user chose to attach, declared under Photos and videos or Files and docs (); whether Google counts location metadata inside user-chosen media as location data is not stated anywhere. [uncertain]
- **Not declared:** device or other ids (the User-Agent names only the app and the system; the new app's crash reports carry no installation or device id, as the app removes Sentry's and the random names of its install folder before a report leaves, [Diagnostics](decisions.md#diagnostics); Android's NDK crash reports keep the load addresses of system libraries, which symbolication needs and which stay the same until the device restarts, so the reports of one boot can be linked to each other, though the addresses are none of the identifiers Play names [uncertain]; for the old app's Sentry reports see above), contacts, calendar, audio, health, financial info, web browsing. Other app performance data is declared for the old app alone: the new app has no tracing, profiling or analytics.
- **Security practices:** data encrypted in transit: **No**. The app allows plain `http` for a server once the user confirms it ([Connections](decisions.md#connections)), and Google lets an app answer "Yes" only when it holds for all the user data it transmits ([Data safety][play-data-safety]). The old listing says "Yes", so the listing's line changes with the first beta upload. Users can request deletion: **Yes**.
- **Account creation:** the app lets users create an account, because "Create account" leads to the server's registration ([account deletion][play-account-deletion]): username and password, and OAuth where the server offers a sign-in provider (confirm the labels). Deletion URL: `https://vikunja.io/help/mobile#delete-your-account` (the help page's heading "Delete your account"); in the app: Account tab › Account settings › Delete account, which opens the server's own deletion page. Deleting some data without the account: Yes (tasks, comments, attachments).

### Testing and production

Play's closed test, at least 12 testers opted in for 14 days in a row before a new personal account may apply for production ([testing][play-testing]), does not apply ([Releases](decisions.md#releases)): `io.vikunja.app` is in production in Vikunja's account. The release workflow uploads each beta to the track `beta`, Play's open testing, as the old app's pipeline did ([Releases](decisions.md#releases)); anyone can join it through its opt-in link. Open testing counts for Data safety like production, so the answers above are in place before the first beta upload, and the listing needs its screenshots ([testing tracks][play-test-tracks]). The settings ([beta.md](beta.md#the-beta-on-google-play) has the steps):

| Setting | Answer |
|---|---|
| Testers | anyone with the opt-in link; a tester limit only if the Console asks for one |
| Opt-in link | `https://play.google.com/apps/testing/io.vikunja.app` |
| Feedback URL or email | the address for the testers (kolaente sets it up for the app's maintainers), `hello@vikunja.io` until it exists; shown on the opt-in page |
| Countries | as for production (all), the track kept in sync with it |
| Release notes | the committed `changelogs/<version code>.txt` of en-US and de-DE, which the release workflow sends with the upload; written with the version bump ([releasing.md](releasing.md#cutting-a-release)); 1.0.0-beta.1's exists |
| Internal testing | optional, for the maintainers' own devices before a beta |

## App Store Connect

Which Apple account publishes the app is open ([Identity and scope](decisions.md#identity-and-scope)). Its enrolled name shows as the seller, and an individual account cannot show another name than its member's legal name ([enrolment][apple-enroll]). The account also decides whether the name "Vikunja" and the bundle id `io.vikunja.app` are free, the DSA trader status, the App Review contact and the privacy label.

| Form | Answer | Why and source |
|---|---|---|
| App information › Name, subtitle | from `fastlane/metadata/<locale>/` | [App information][apple-app-info] |
| App information › Category | Productivity; no secondary category | |
| App information › Content rights | Yes, it accesses third-party content (the user's own server), and the rights to it exist | the content is the user's own [uncertain: the question's exact wording] |
| App information › Age rating | the answers below, 4+ | |
| App Privacy › Privacy policy URL | `https://vikunja.io/privacy/`, for both languages | required for iOS ([Manage app privacy][apple-manage-privacy]); also linked on the About page ([Guideline 5.1.1(i)][apple-guidelines]) |
| App Privacy › Data collection | open: decided with the Apple account | below |
| Pricing and availability | free; all countries and regions except China mainland | China mainland needs an ICP filing number, unrealistic for the project ([China mainland][apple-china], from search results) |
| Pricing and availability › iPhone and iPad Apps on Apple Silicon Macs, Apple Vision Pro | both off | App Store Connect offers an iPhone and iPad app on Apple silicon Macs, and a compatible one on Apple Vision Pro, unless they are turned off. The app was never tried there, and what it relies on works differently or not at all: the cover of a one-time secret while the screen is captured ([threat model](threat-model.md) M29), the app-switcher cover (R14), the background sync, the widget extension and the Face ID or Touch ID prompt. Off until a pass on each ([Releases](decisions.md#releases)). |
| DSA trader status | the publishing account's | A trader's address, phone and email show on EU product pages ([DSA][apple-dsa]). |
| Export compliance | nothing per build | `ITSAppUsesNonExemptEncryption` is false in `Runner/Info.plist` ([releasing](releasing.md#export-compliance)) |
| Version › texts, URLs, screenshots, copyright | the files above; What's New stays empty for the first version | [Platform version information][apple-version-info] |
| Version › App Review information | Sign-in required: username `demo` and password `demo` in the sign-in fields (`demo_user.txt`, `demo_password.txt`), never in the notes; notes: `review_information/notes.txt`; contact: the name and the phone number in `+49…` form that the publishing account gives (not in the repository; customers do not see them), and the email of `email_address.txt`, `hello@vikunja.io` until the maintainers' address exists | the credentials must not expire ([complete review][apple-complete-review]); Apple's Beta App Review asks not to put account details in the notes ([test information][apple-testflight-info]), and the same notes serve both reviews ([Releases](decisions.md#releases)) |
| Accessibility Nutrition Labels | blank | A feature may be claimed only when users can complete the app's common tasks with it ([accessibility labels][apple-accessibility-labels]); Apple will require the labels for new apps and updates over time, with no date given. They stay blank until the VoiceOver and device passes of [accessibility-checklist.md](accessibility-checklist.md#3-final-ios-phase) confirm a feature ([Releases](decisions.md#releases)). |

**App Privacy, open (step 38f):** Apple counts data as collected when it leaves the device so that the developer or the developer's third-party partners (analytics, ads, SDKs, vendors) can access it ([App privacy details][apple-privacy-details]). The app has no backend, analytics or ads; it talks only to the server the user enters, or to `try.vikunja.io` through "Try the public demo", and since step 41 Sentry's SDK sends crash reports to Vikunja's Sentry once the user allows them ([Diagnostics](decisions.md#diagnostics)). Until step 38f the answer was "Data Not Collected", because neither server was the developer's or a partner's, as Nextcloud's, Immich's and Swiftfin's labels say for their apps. If Vikunja's account publishes the app, the developer runs `try.vikunja.io`, which the app fills in for the user, and Vikunja Cloud, so what a user sends there may count as collected by the developer. [uncertain] The answer is decided together with the Apple account, before 37d's first TestFlight build, and the privacy manifests' "no collected data" follows it ([releasing](releasing.md#privacy-manifests)). Whatever the account, the crash reports reach a partner of the developer, so the label declares Diagnostics › Crash Data and Other Diagnostic Data, not linked to the user and not used for tracking, for App Functionality; on iOS the app reports its Dart errors only, as the native SDK's own crash, hang and watchdog reports stay off until they can be scrubbed, so no report there carries native frames or debug images, whose load addresses link Android's NDK crash reports of one boot ([Diagnostics](decisions.md#diagnostics)). It also has to change if the app gains analytics or a "send logs" feature. Play's answer differs because Google's definition has no "accessible to the developer" part.

**Account deletion (Guideline 5.1.1(v)):** "Create account" makes the rule apply; the app starts the deletion (Account settings › Delete account), explains the mailed confirmation and the three days, and opens the server's own page, which Apple allows ([offering account deletion][apple-account-deletion]). Where the server does not allow it, the row says so and points to whoever runs the server.

**Age rating** ([values and definitions][apple-age-values], [setting it][apple-age-set]):

| Question | Answer | Why |
|---|---|---|
| Parental controls, age assurance | No | |
| Unrestricted web access | No | links open in Safari; the description editor's web view has no network; the sign-in sheet shows only the server's page |
| User-generated content | No | no broad distribution: content goes only to people the user shares a project with |
| Messaging and chat | Yes | comments and @mentions between users |
| Social media | No | no feed, no discovery |
| Advertising | No | |
| Mature themes, medical or wellness, sexuality, violence, gambling, contests | None | |
| Made for Kids, override | No | |

Result: 4+.

**App Transport Security:** `NSAllowsArbitraryLoads` stays ([Connections](decisions.md#connections)). Apple asks for a justification for it ([preventing insecure connections][apple-ats]); there is no field for it, so it is part of the review notes. Since step 40h the notes name both warnings before HTTP: "Unencrypted connection" for an `http://` address, and "No encrypted connection", asked each time, when HTTPS failed for an address typed without a scheme ([Connections](decisions.md#connections)).

**TestFlight test information** ([test information][apple-testflight-info]): beta app description "The app for your Vikunja server: your tasks and projects offline, with reminders, widgets and Kanban boards. Sign in to your own Vikunja server or try the public demo. Please report problems with Help and bug reports on the About page, through TestFlight or by email."; feedback email: the address for the testers, `hello@vikunja.io` until it exists; the Beta App Review gets the same sign-in information, in its own fields, and the same notes as App Review. External testers come through a group with a public link and a tester limit ([external testers][apple-testflight-external], [Releases](decisions.md#releases)); each build added to the group gets its What to Test, for beta.1 the texts of [beta.md](beta.md#what-to-test-for-beta1).

## The reviewers' server

Both stores review with Vikunja's public demo: "Try the public demo", then `demo` / `demo` on the server's page. The demo server shows these credentials itself, so they are not secret. Its message says it is reset at irregular intervals, Vikunja's privacy policy speaks of deleting demo data every 24 hours, and anyone can change the shared account. The notes therefore say that the account may be empty or hold other visitors' tasks, and ask the reviewers not to delete it: they could not finish anyway, because the confirmation goes to the demo account's email address. Since step 40h their "User content" says the same: no public feeds or profiles and no way to find strangers, and only the shared demo account is open to every visitor (it said "There is no public content" before, beside the demo's other visitors). The risk: if the demo is down or changes its account during a review, the review fails, and Play wants credentials that work at any time ([sign-in details][play-sign-in]). The fallback is Q21's own server with a review account seeded by `tool/seed_demo_data.py`, kept off the app's screens.

## Open points

- [uncertain] **Exact alarms and foreground services:** no Google page says "no declaration" outright; check App content after the first upload.
- [uncertain] **Self-hosted servers:** neither store's help pages cover Data safety, account deletion or 5.1.1(v) for clients of servers that users run; the answers above follow the general rules.
- [uncertain] **Console labels:** the IARC questions and the Data safety account-creation options are worded from the research, not from the Console.
- **The pages on vikunja.io** are drafts until kolaente publishes them ([vikunja-io-drafts.md](vikunja-io-drafts.md)); the privacy section waits for Vikunja Cloud's terms URL.
- **The Apple account:** the seller, the name, the bundle id, the trader status, the App Review contact and the privacy label wait for it.
- **Name and icon** are the official app's, agreed with the Vikunja maintainers ([Identity and scope](decisions.md#identity-and-scope)). Whether App Store Connect accepts the name "Vikunja" and the bundle id `io.vikunja.app` in the account that publishes the app is open ([Identity and scope](decisions.md#identity-and-scope)); the old app's TestFlight record in a former contributor's team may hold both. If Apple asks under Guideline 4.1(c), the maintainers' written agreement goes into App Review Information ([complete review][apple-complete-review]).
- **Apple's iPhone size requirement** contradicts itself on its page; hence both 6.9" and 6.3". From April 2027, builds with the iOS 27.1 SDK also need "iPhone Duo" screenshots ([screenshot specifications][apple-screenshots]).

## The to-do list

In this order; [beta.md](beta.md) puts them among the rest of step 37d, and its list [what kolaente does](beta.md#what-kolaente-does) has kolaente's part:

1. **vikunja.io:** kolaente publishes the privacy section, the help page and the imprint's scope sentence from [vikunja-io-drafts.md](vikunja-io-drafts.md). Then open every address of [The website](#the-website) signed out, each with its anchor. Before the first beta; since step 40a the release scripts refuse until then.
2. **The contacts:** kolaente sets up the address for App Review and the testers; then it goes into `email_address.txt`, `FIXED` in `tool/check_store_metadata.py`, the table above, TestFlight's test information, the open test's feedback channel and the tester texts.
3. **Play Console access:** kolaente grants the maintainer the permissions for `io.vikunja.app` that [beta.md](beta.md#what-kolaente-does) lists, or enters the forms in person.
4. **Screenshots session,** done in step 38f: the 20 Play screenshots of [Screenshots](#screenshots) were retaken on 2026-11-17 on emulators made for it, with the maintainer's sign-in once per device, and `python3 -I tool/check_store_metadata.py --strict` passed for Play; it asks for the phone motifs 07 and 08 since they were added.
5. **Play Console forms:** everything under [Google Play Console](#google-play-console): the main store listing in both languages with the graphics and the new screenshots, through the workflow "Store listing" once it is set up ([releasing.md](releasing.md#the-workflow-store-listing)), the contact website, the privacy policy, App access, Ads, Content rating, Target audience, News, Data safety with the union and the deletion URL, Government, Financial features, Health, Advertising ID, and a check that App content asks for no foreground-service or exact-alarm declaration. Before the first beta upload.
6. **App Store Connect forms,** once the Apple account is decided: everything under [App Store Connect](#app-store-connect), the privacy label among them, and the iOS screenshots on the simulators before the 1.0.0 submission.

## Sources

Read on 2026-11-02; the old listing, its Data safety page and the Data safety help page again on 2026-11-16 for step 38f.

Google Play and Android:

[play-listing]: https://support.google.com/googleplay/android-developer/answer/9859152
[play-assets]: https://support.google.com/googleplay/android-developer/answer/9866151
[play-icon-spec]: https://developer.android.com/distribute/google-play/resources/icon-design-specifications
[play-metadata]: https://support.google.com/googleplay/android-developer/answer/9898842
[play-impersonation]: https://support.google.com/googleplay/android-developer/answer/9888374
[play-identity]: https://support.google.com/googleplay/android-developer/answer/10841920
[play-user-data]: https://support.google.com/googleplay/android-developer/answer/10144311
[play-data-safety]: https://support.google.com/googleplay/android-developer/answer/10787469
[play-account-deletion]: https://support.google.com/googleplay/android-developer/answer/13327111
[play-app-content]: https://support.google.com/googleplay/android-developer/answer/9859455
[play-sign-in]: https://support.google.com/googleplay/android-developer/answer/15748846
[play-content-rating]: https://support.google.com/googleplay/android-developer/answer/9898843
[play-ugc]: https://support.google.com/googleplay/android-developer/answer/9876937
[play-target-audience]: https://support.google.com/googleplay/android-developer/answer/9867159
[play-news]: https://support.google.com/googleplay/android-developer/answer/16189314
[play-government]: https://support.google.com/googleplay/android-developer/answer/9514050
[play-financial]: https://support.google.com/googleplay/android-developer/answer/13849271
[play-health]: https://support.google.com/googleplay/android-developer/answer/14738291
[play-fgs]: https://support.google.com/googleplay/android-developer/answer/13392821
[android-fgs-types]: https://developer.android.com/develop/background-work/services/fgs/service-types
[play-permissions]: https://support.google.com/googleplay/android-developer/answer/16558241
[android-alarms]: https://developer.android.com/develop/background-work/services/alarms
[play-trader]: https://support.google.com/googleplay/android-developer/answer/17594752
[play-testing]: https://support.google.com/googleplay/android-developer/answer/14151465
[play-test-tracks]: https://support.google.com/googleplay/android-developer/answer/9845334
[play-old-listing]: https://play.google.com/store/apps/details?id=io.vikunja.app
[play-old-data-safety]: https://play.google.com/store/apps/datasafety?id=io.vikunja.app

- [Store listing text and contact details][play-listing], [preview assets][play-assets], [icon specification][play-icon-spec], [Metadata policy][play-metadata], [Impersonation][play-impersonation], [developer identity][play-identity]
- [User Data policy][play-user-data], [Data safety][play-data-safety], [account deletion][play-account-deletion], [App content][play-app-content], [sign-in details for review][play-sign-in]
- [Content ratings][play-content-rating], [UGC][play-ugc], [target audience][play-target-audience], [news][play-news], [government][play-government], [financial features][play-financial], [health][play-health]
- [Foreground services][play-fgs], [service types][android-fgs-types], [permissions and exact alarms][play-permissions], [scheduling alarms][android-alarms], [trader status][play-trader], [testing for new personal accounts][play-testing], [testing tracks][play-test-tracks]
- The old app's [listing][play-old-listing] and [Data safety][play-old-data-safety], read signed out on 2026-11-16

Apple:

[apple-guidelines]: https://developer.apple.com/app-store/review/guidelines/
[apple-app-info]: https://developer.apple.com/help/app-store-connect/reference/app-information/app-information/
[apple-version-info]: https://developer.apple.com/help/app-store-connect/reference/app-information/platform-version-information/
[apple-screenshots]: https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications/
[apple-privacy-details]: https://developer.apple.com/app-store/app-privacy-details/
[apple-manage-privacy]: https://developer.apple.com/help/app-store-connect/manage-app-information/manage-app-privacy/
[apple-account-deletion]: https://developer.apple.com/support/offering-account-deletion-in-your-app/
[apple-complete-review]: https://developer.apple.com/help/app-review/before-submitting-for-review/complete-review
[apple-age-values]: https://developer.apple.com/help/app-store-connect/reference/app-information/age-ratings-values-and-definitions/
[apple-age-set]: https://developer.apple.com/help/app-store-connect/manage-app-information/set-an-app-age-rating/
[apple-dsa]: https://developer.apple.com/help/app-store-connect/manage-compliance-information/manage-european-union-digital-services-act-trader-requirements/
[apple-ats]: https://developer.apple.com/documentation/security/preventing-insecure-network-connections
[apple-testflight-info]: https://developer.apple.com/help/app-store-connect/test-a-beta-version/provide-test-information/
[apple-testflight-external]: https://developer.apple.com/help/app-store-connect/test-a-beta-version/invite-external-testers/
[apple-accessibility-labels]: https://developer.apple.com/help/app-store-connect/manage-app-accessibility/overview-of-accessibility-nutrition-labels
[apple-china]: https://developer.apple.com/help/app-store-connect/manage-compliance-information/view-china-mainland-compliance-information
[apple-enroll]: https://developer.apple.com/programs/enroll/

- [App Review Guidelines][apple-guidelines] (last updated 2026-10-16: 1.2, 2.1, 2.3.7, 2.3.10, 4.1(c), 4.8, 5.1.1(i) and (v))
- [App information][apple-app-info], [platform version information][apple-version-info], [screenshot specifications][apple-screenshots]
- [App privacy details][apple-privacy-details], [manage app privacy][apple-manage-privacy], [offering account deletion][apple-account-deletion], [complete review][apple-complete-review]
- [Age ratings][apple-age-values], [setting the age rating][apple-age-set], [DSA trader requirements][apple-dsa], [preventing insecure network connections][apple-ats], [TestFlight test information][apple-testflight-info], [external testers][apple-testflight-external], [Accessibility Nutrition Labels][apple-accessibility-labels], [China mainland][apple-china], [enrolment][apple-enroll]

fastlane and Vikunja:

[fastlane-supply]: https://docs.fastlane.tools/actions/supply/
[fastlane-deliver]: https://docs.fastlane.tools/actions/deliver/

- [supply][fastlane-supply] and [deliver][fastlane-deliver] for the layout
- `https://try.vikunja.io/api/v1/info` (the demo's message, demo mode, deletion allowed) and Vikunja's privacy policy, https://vikunja.io/privacy/
