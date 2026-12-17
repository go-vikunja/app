# Beta and 1.0.0

The maintainer's runbook for the beta and 1.0.0 ([Releases]): from the beta on Google Play's open testing track and on TestFlight to 1.0.0 in both stores. Each part comes in the order it is done, and each step says who does it, when, and why it is needed. [releasing.md](releasing.md) has how a release is cut and every one-time setting, and [store-listing.md](store-listing.md) every console form with its answer; this page links them and adds what neither covers. The tester-facing texts are in English and German. None of this is legal advice.

The app is Vikunja's official app ([Identity and scope]): it is called Vikunja, its id is `io.vikunja.app` ([Identity and scope]), the Play app is the one in Vikunja's Play account, in production, and its bundles are signed with Vikunja's upload key. The repository is under the MIT License and lives in go-vikunja/app ([Identity and scope]); there GitHub Actions run the CI and the releases for both stores, each release waiting for a reviewer of the environment `release` ([Releases]). As `io.vikunja.app` is in production, Play's closed test of 12 testers for 14 days does not apply: the beta goes to Play's open testing track `beta`, and the app's pages are on vikunja.io ([Releases]). The translations come from Vikunja's Crowdin project through the workflow "Crowdin" ([Languages], [Releases]). From the maintainer's decision ([Releases]): a "Help and bug reports" row on the About page, TestFlight's external testers through a public link, testers on their own Vikunja server (2.3.0 or newer) or the public demo, `try.vikunja.io`, and iOS builds from the release workflow's jobs `build-ios` and `publish-ios`, like Android's.

## Who does what on GitHub

go-vikunja/app is Vikunja's repository: kolaente is its admin; the maintainer gets the role Maintain there and no admin rights. kolaente makes the settings that only an admin may change, and the maintainer does the rest. A secret's value can be neither read back nor moved, so the release keys, the Crowdin token and the Play listing's key are entered straight into the environments `release`, `crowdin` and `store-listing` of the repository, and every release, beta.1 included, waits for a reviewer.

### What the maintainer does

GitHub's [role table][gh-roles] gives the role Maintain what the maintainer's steps need: pushing branches and tags, running and disabling workflows, approving pull requests they did not author and their waiting workflow runs, merging approved pull requests, and creating, updating and deleting the repository's Actions secrets and variables ([secrets][gh-secrets]). Rulesets, the Actions settings, environments with their secrets, and the organization's settings take an admin or an organization owner ([environments][gh-environments]). If GitHub refuses the maintainer one of the steps below, kolaente does it.

1. **Test a bot approval once** (the maintainer, once "main protect" is on): [releasing.md](releasing.md#after-the-push) step 9. **Why:** if an approval by `github-actions[bot]` meets the approval "main protect" requires, anyone with write access can merge their own pull request without a second person; the result decides how [threat model](threat-model.md) R40 is closed or accepted.
2. **Approve and merge each Crowdin pull request** (the maintainer, after each run of the workflow "Crowdin" that opens or updates one): in the pull request, Files changed > "Awaiting approval" > "Approve workflows to run"; once its checks are green and its diff is read, Files changed > Review changes > Approve > Submit review, then merge it. **Why:** GitHub starts no workflow of a pull request that the workflow's own token pushed, and "main protect" requires an approval, which the maintainer may give, as they are not the author.
3. **Commit the Apple Distribution certificate fingerprint** and the separate APK certificate fingerprint if used (the maintainer, before beta.1's tag). See [releasing.md](releasing.md#after-the-push) step 10.
4. **Set the crash reports' DSN** (the maintainer, before the first tag whose builds should send reports): [Before beta.1, part 1](#1-the-repository-and-ci), step 2. **Why:** a build without it has no crash reports.
5. **Push the release tags** (the maintainer, for each release): [cutting a release](releasing.md#cutting-a-release). **Why:** only a `v*` tag starts a release; its publishing then waits for a reviewer of the environment `release`.
6. **Run the workflow "Store listing"** (the maintainer, once kolaente's [steps 25 and 26](#5-the-play-listings-upload) are done, and after each merged change of the Play listing; for the App Store once releasing.md's step 15 is done): Actions > Store listing > Run workflow, on `main` ([releasing.md](releasing.md#the-workflow-store-listing)). **Why:** the listings' texts and graphics come from `main` only through it, and a run that finds nothing changed sends nothing for review.

### What kolaente does

A list for the maintainer to forward: the settings of go-vikunja/app that only an admin may change, then the answers and accounts outside GitHub, one question, and the settings of the Play listing's upload. Everything else the maintainer does with their own access ([what the maintainer does](#what-the-maintainer-does)). The settings are written once, in [releasing.md](releasing.md#once-in-go-vikunjaapp); the numbers below are the ones other texts cite.

#### 1. GitHub, before the push

Steps 1 to 6 are [releasing.md's steps 1 to 5](releasing.md#before-the-push): 1 the values at hand (the release secrets of step 3's table, the upload keystore and its passwords among them, the iOS ones, step 15, and a Crowdin personal access token), 2 the repository, 3 the maintainer's role Maintain, 4 the environments `release` and `crowdin`, 5 the permission for Actions to open pull requests, 6 no organization copies of the secrets. If the upload keystore is lost, Play can reset the upload key, but installs of the previous app's APKs from dl.vikunja.io and GitHub would then no longer update, so the maintainer hears of it first.

#### 2. GitHub, after the push

Steps 7 and 8 are [releasing.md's steps 7 and 8](releasing.md#after-the-push): 7 the ruleset "main protect" with the six required checks, the bypass list as [the question](#4-a-question-for-kolaente) settles it, and 8 the optional ruleset for the release tags. A bypass list takes roles and teams, not single people ([bypass][gh-ruleset-bypass]).

#### 3. Outside GitHub

9. **The name-and-logo text** in `NOTICE.md` (before beta.1): confirm it, and say who holds the copyright of the logo. **Why:** `NOTICE.md`, the app's notice and the About page say that the name and the logo belong to the Vikunja project and are not under the MIT License; only the project can confirm that.
10. **The maintainer's Play Console permissions** for `io.vikunja.app` only ([Releases]), before beta.1 (Users and permissions > the maintainer, or Invite new users > App permissions > Add app > `io.vikunja.app`): Manage store presence, Manage policy declarations, Release apps to testing tracks, and Manage testing tracks and edit tester lists; not the release to production. **Why:** with them the maintainer enters the answers of [store-listing.md](store-listing.md#google-play-console); without them kolaente enters them. Production goes through the release workflow's service account.
11. **The pages on vikunja.io** are published: the privacy page `/privacy/mobile-app`, which the section "Mobile app" of `/privacy/` links, the help page `/help/mobile` and the imprint's scope sentence. What they still lack is in [upstream-drafts.md](upstream-drafts.md#the-pages-on-vikunjaio): statements about what the app does that the privacy page leaves out, and the help page's section on updating from the earlier app and its iOS links. kolaente publishes them. The headings "Mobile app" and "Delete your account" and the slug `mobile` keep their words: the app and the stores link them. **Why:** every build links these addresses, and the release scripts refuse to release unless each one answers 200; the privacy page has to describe what the app does before testers get it.
12. **Vikunja Cloud's terms** or data processing agreement (before beta.1): its URL. **Why:** the privacy section links it.
13. **The address for App Review and the testers** is `hello@vikunja.io`, in `fastlane/metadata/review_information/email_address.txt`, TestFlight's feedback email, the open test's feedback channel and the tester texts; kolaente has agreed. **Why:** testers' reports and Apple's questions go to Vikunja's public inbox; an address that reaches only the app's maintainers can replace it later.
14. **The store texts** (before beta.1): whether the full description keeps the sloth line's spirit, and whether it names Vikunja Cloud as a server ([store-listing.md](store-listing.md#texts)). **Why:** they speak for Vikunja in both stores from the first beta on.
15. **The Apple account:** Vikunja's account publishes the app, and its Apple Distribution certificate is committed as `ios=`. Still open, before the first TestFlight build: the app record, the privacy label and the trader status; the App Store name is "Vikunja: Tasks & Projects", as App Store Connect refuses "Vikunja", probably because of the former contributor's team that the old app's `ios/fastlane/Appfile` names ([store-listing.md](store-listing.md#app-store-connect)). **Why:** the app record, the signing and the privacy label depend on it, so no signed iOS build is made before.
16. **Crash reports** ([Diagnostics]), before a beta that sends reports: the new app uses the old app's Sentry project as it is, and the maintainer sets its DSN, so nothing needs creating. An administrator of Vikunja's Sentry organization checks:
    - in the project's settings: Security & Privacy > "Prevent Storing of IP Addresses" on, the Data Scrubber and its default scrubbers on; as a net behind the app's own scrubbing, an advanced data scrubbing rule that removes `$user`; spike protection and a rate limit per key; the data retention. These settings hold for the old app's reports as well;
    - the organization's data region and the retention: the privacy page for the app names the United States and refers to Vikunja's storage period, and changes if either differs ([upstream-drafts.md](upstream-drafts.md#the-pages-on-vikunjaio)).

    **Why:** anyone can read the DSN from either app and send events with it, which spike protection and the rate limit cap; the scrubbing catches what the app's own misses; and the privacy section has to name the region and the retention.
17. **The Crowdin token** of step 4: whose Crowdin account it belongs to, what it may do and when it expires. **Why:** the sync stops when it expires.
18. **Swiss German** (only to ship it): in the project's language mapping, map the custom language `de-swiss` to `gsw` for the placeholder `two_letters_code` only. `crowdin.yml` cannot do it: the CLI took only Crowdin's standard codes there. The mapping is project-wide, but the web's and the API's files are named by `%locale%` (go-vikunja/vikunja's `crowdin.yml`), so they keep their names. **Why:** without it Swiss German would export as `app_de.arb`, over German, so the workflow leaves it out of its download and `app_gsw.arb` never comes. Once the mapping is set, `de-swiss` moves from `excluded_languages` to `mapped_languages` in `tool/ci/crowdin_sync.sh`.
19. **Pre-translation from the web:** whether the app may take the web's translations through the shared translation memory. **Why:** the web is under the AGPL and the app under the MIT License; until kolaente agrees, nothing is pre-translated.
20. **The old app's `app_en.arb`** at the root of the Crowdin project, after the maintainer's German upload: agree that the maintainer, whose Developer role covers it, exports it, if anyone translated it since December 2025, and deletes it; its translations stay in the translation memory. **Why:** the app's file is `/app/app_en.arb` ([the translations](#the-translations-on-crowdin)), and until the old one is deleted it counts in each language's progress.
21. **Android upload key** (kolaente, before beta.1). Use the existing Play upload keystore for `KEYSTORE_BASE64` and its matching `KEY_PROPERTIES`. By default this key also signs APK updates.
22. **Google Play** (before beta.1), in Vikunja's Play Console: the key that signs the APK, the upload key unless an APK key is added, registered for [developer verification][android-verification]; and under Users and permissions, the release workflow's service account (the user whose address ends in `iam.gserviceaccount.com`) keeps "Release apps to testing tracks" and "Release to production, exclude devices, and use Play App Signing" for `io.vikunja.app` ([releasing.md](releasing.md#after-the-push) step 12). **Why:** certified devices that require a registered key refuse the APK from GitHub and dl.vikunja.io otherwise, in a few countries since 2026-09-30 and everywhere from 2027; and the job `publish` uploads through the service account and fails at the Play step without its rights, after the signing. The old pipeline's last uploads through it went to the `beta` track, so its right to release to production is unchecked.
23. **The written offer** for the desugar_jdk_libs source: the Vikunja project makes it, with the contact `hello@vikunja.io` ("Ask the Vikunja project at hello@vikunja.io." in `app/assets/legal/android.md`, [Releases]); confirm it. **Why:** GitHub releases carry the source itself, but Play and dl.vikunja.io rely on the offer.
24. **Optional:** CODEOWNERS for `.github/` and `tool/ci/release_certificates.txt`, FUNDING.yml, and a devenv for the new app.

#### 4. A question for kolaente

Before kolaente's second sitting, as "main protect" takes the answer: "main protect" requires one approval, and an author cannot approve their own pull request ([required reviews][gh-required-reviews]), so each of the maintainer's pull requests, every fix during the beta included, waits for kolaente. The pull requests of the workflow "Crowdin" the maintainer approves themselves, as they are not their author. Is that how kolaente wants it, or another arrangement? For example:

- the role Maintain in "main protect"'s bypass list, set to "For pull requests only": the maintainer's changes still go through a pull request, but when they merge, the bypass skips every rule of "main protect", the six required checks included ([bypass][gh-ruleset-bypass]), and it holds for everyone with that role;
- the same bypass with the checks kept: the required approval in a ruleset of its own for `main`, with that bypass, and "main protect" keeping the pull request and the six checks, without an approval and without a bypass;
- or the six required checks without a required approval.

#### 5. The Play listing's upload

The settings are [releasing.md's steps 13 to 15](releasing.md#after-the-push); the numbers below are the ones other texts cite. Whoever creates the service account's key hands it to kolaente privately, never in an issue, a pull request or a shared chat, and deletes every copy once kolaente has entered it in step 26:

25. **Its Play Console permission:** the service account's email under Vikunja's Play Console > Users and permissions, with only "Manage store presence" for `io.vikunja.app`. **Why:** only an admin can invite, and that permission covers the listing but no release ([threat model](threat-model.md) R51).
26. **The environment `store-listing`,** limited to the branch `main`, with the secret `VIKUNJA_APP_PLAY_LISTING_SERVICE_ACCOUNT_JSON`, and the App Store listing's key, a team key with the role App Manager, as `VIKUNJA_APP_ASC_LISTING_KEY_ID`, `VIKUNJA_APP_ASC_LISTING_ISSUER_ID` and `VIKUNJA_APP_ASC_LISTING_KEY_P8`, and no copy outside it ([threat model](threat-model.md) R51, R52).

## The translations on Crowdin

The app's texts go into Vikunja's Crowdin project 462614, beside the web's and the API's ([Languages]). The workflow "Crowdin" ([releasing.md](releasing.md#the-workflow-crowdin)) syncs them with Crowdin's CLI, the secret `CROWDIN_PERSONAL_TOKEN` of the environment `crowdin` and the workflow's own token: every night, or when run by hand, it uploads the English source from `main` as `/app/app_en.arb` into the folder `app`, and it opens a pull request with the approved translations. The root file `/app_en.arb` is the previous app's; its translations stay in it and in the translation memory.

- German, like every language, changes only on Crowdin. After an English change, a maintainer re-approves or retranslates its German there: the change leaves the translations unapproved, the export drops them, and the next Crowdin pull request fails where a test pins the German text. The first export reformats every ARB file once; later diffs stay small.
- A Crowdin pull request is read before it is merged: its runs are approved (Files changed > "Awaiting approval" > "Approve workflows to run"), `python3 -I tool/l10n_progress.py de` on its branch prints 100.0 %, and the diff of `app_de.arb` keeps the texts ours ([what the maintainer does](#what-the-maintainer-does) step 2).
- Pre-translation from the web's translations through the shared translation memory waits for kolaente's agreement ([kolaente's step 19](#3-outside-github)); once kolaente agrees, it runs without approving, so that a proofreader approves each text. Until then nothing is pre-translated, though translators may see the web's texts as suggestions in the editor.
- The previous app's root file stays until the maintainer exports and deletes it, once kolaente agrees ([kolaente's step 20](#3-outside-github)); until then Crowdin's language progress counts it too.

**If Crowdin loses the German:** the export writes whole files, so without the German on Crowdin every pull request would take it out of `app_de.arb`, and a release refuses an incomplete German. Upload it from a clean checkout of `main` with a short-lived personal access token (Account Settings > API, the earliest expiry offered), first as a dry run, then for real, and delete the token afterwards:

```sh
read -rs CROWDIN_PERSONAL_TOKEN && export CROWDIN_PERSONAL_TOKEN
crowdin upload translations -l de --auto-approve-imported --import-eq-suggestions --dryrun
crowdin upload translations -l de --auto-approve-imported --import-eq-suggestions
```

Never add `-b`, which would put a second copy of the source into the project, or `--delete-obsolete`, as the project holds the web's and the API's files too. Add `--translate-hidden` if the project hides duplicate strings. `--import-eq-suggestions` takes the German texts that equal the English, and `--auto-approve-imported` approves them, as only approved texts are exported. Afterwards the app's file shows 100 % translated and proofread.

## Before beta.1

### 1. The repository and CI

The releases come only from GitHub Actions in go-vikunja/app ([Releases]).

1. **The settings of go-vikunja/app** (kolaente, then the maintainer; before the first tag): [what kolaente does](#1-github-before-the-push) steps 1 to 8 and then [what the maintainer does](#what-the-maintainer-does) steps 1 to 3. **Why:** a release refuses an incomplete German, TestFlight requires the committed Apple Distribution fingerprint, and R40 waits for the bot test's result ([threat model](threat-model.md)).
2. **The crash reports' key** ([Diagnostics]; the maintainer, before the first tag whose builds should send reports): the new app sends its crash reports to the old app's Sentry project, as it is; its reports are told apart from the old app's by their release, `io.vikunja.app@1.…`. Copy that project's DSN from the old app's code into the **repository variable** `VIKUNJA_APP_SENTRY_DSN` (Settings > Secrets and variables > Actions > Variables > New repository variable), with no spaces or line breaks. A variable, not a secret: every build carries the DSN, and the job `build` has no environment, so an environment's variable would not reach it ([releasing.md](releasing.md#crash-reports)). The DSN goes into no file of the repository. **Why:** a build without it has no crash reports at all.

### 2. The keys

The keys are Vikunja's ([Identity and scope]): the old app's upload key signs the bundles and, without a separate APK key, the APK, as in the old app, so installs of the old app's APKs keep updating. The maintainer creates no key. The release secrets, `KEYSTORE_BASE64` and `KEY_PROPERTIES`, the Play service account and the dl.vikunja.io storage keys, keep the previous app's names and are entered in the environment `release` before the push ([what kolaente does](#1-github-before-the-push) step 4), so every release, beta.1 included, waits for a reviewer ([Releases]).

1. **Android signing keys** (before beta.1). Use the existing upload key ([step 21](#3-outside-github)). If using a separate APK key, commit its certificate fingerprint as described in [releasing.md](releasing.md#after-the-push) step 10.
2. **Developer verification** (kolaente, in Vikunja's Play Console, before beta.1): the key that signs the APK registered ([developer verification][android-verification]). That key must be RSA: the job signs the APK twice and fails when the two files differ, as they do with an EC or DSA key. **Why:** certified devices that require a registered key refuse the APK from GitHub and dl.vikunja.io otherwise.

### 3. The Play developer account

Vikunja's account, in which `io.vikunja.app` is in production ([Identity and scope], [Releases]). Its identity, its contact details and its trader status are Vikunja's and are kolaente's to keep; the maintainer creates no developer account of their own. A new personal account's requirements, the closed test with 12 testers for 14 days and the verification of a real phone in the Play Console app, do not apply ([store-listing.md](store-listing.md#testing-and-production)).

1. **The maintainer's permissions** (kolaente, before part 4): [what kolaente does](#3-outside-github) step 10. **Why:** with them the maintainer fills in the listing and the forms; without them kolaente does. The release to production stays with the release workflow and Vikunja's service account ([part 2](#2-the-keys)).

### 4. The Play app

The app is the one in Vikunja's Play account, `io.vikunja.app` ([Identity and scope]); the release workflow uploads through Vikunja's service account, and the workflow "Store listing" the listing through its own ([what kolaente does](#5-the-play-listings-upload)).

1. **Every form** (the maintainer with part 3's permissions, or kolaente; before the first beta upload) as [store-listing.md](store-listing.md#google-play-console) answers it: store settings and contact details, the listing in both languages, its texts and graphics through the workflow "Store listing" once it is set up ([what the maintainer does](#what-the-maintainer-does) step 6), by hand from `fastlane/metadata/android/` and `branding/png/` otherwise, the privacy policy, App access with the public demo, Ads, Content rating, Target audience, News, Data safety (the union of the old app's declaration and the new app's, with the old app's opt-in Sentry crash reports as crash logs, diagnostics and other app performance data; encryption in transit "No"), Government, Financial features, Health, Advertising ID. **Why:** Play counts the open track like production and reviews the listing and the declarations with the first upload ([testing tracks][play-tracks]).
2. **App content after the first upload**: it asks for no exact-alarm or foreground-service declaration. **Why:** the app needs neither permission; a request means that a dependency brought one in, which then has to be declared or removed.
3. **The screenshots**: the Play screenshots, phone and tablet in en-US and de-DE ([store-listing.md](store-listing.md#screenshots)), go out with the first beta, taken once more before it with the phone motifs 07 (dark) and 08 (the widget) added and `python3 -I tool/check_store_metadata.py --strict` passing for Play; if a screen they show changes before then, its screenshots are taken again, in a session on emulators made for it, with the demo data and the maintainer's sign-in once per device. The App Store's sets wait for a session on the simulators before the 1.0.0 submission ([before 1.0.0](#before-100)); TestFlight needs none. **Why:** the listing goes out with the first beta, screenshots included, and shows what testers get.

### 5. The Apple account and the app record

[releasing.md](releasing.md#once-before-the-first-upload) has each step. Vikunja's Apple account publishes the app ([what kolaente does](#3-outside-github) step 15); the maintainer does these steps in it before the first TestFlight build:

1. **The Apple Developer Program,** the team id, and Xcode signed in with an iPhone registered (releasing.md steps 1 to 3); the enrolled name shows as the seller, and the membership is renewed every year. **Why:** the device test and a run by hand sign automatically, which needs the team and a registered device, and a lapsed membership takes the app off the App Store.
2. **The App IDs** `io.vikunja.app` and `io.vikunja.app.widgets`, both with only the App Group `group.io.vikunja.app` (Xcode creates them on the first signed build, or by hand under Identifiers). The bundle id `io.vikunja.app` was free at Apple; until the App IDs exist, no build for a device with automatic signing ([Identity and scope]). **Why:** the app and its widgets share their data only through that group.
3. **The app record** `Vikunja: Tasks & Projects` with the bundle id `io.vikunja.app` (releasing.md step 4), created early; App Store Connect refuses the name `Vikunja` as taken, probably by the old app's TestFlight record in a former contributor's team, while the bundle id was free ([Releases]). **Why:** creating the record reserves the name.
4. **The iOS secrets of the environment `release`:** the Apple Distribution certificate as a .p12 with its password, the App Store profiles of `io.vikunja.app` and `io.vikunja.app.widgets`, and the App Store Connect API key with its ids (releasing.md steps 5, 7 and 8), entered by an admin, kolaente, as [releasing.md](releasing.md#before-the-push) step 3's table lists them; the key file stays outside the repository. **Why:** `publish-ios` signs and uploads each build with them and fails while one is missing.
5. **The source link,** the tree at the tag of `VIKUNJA_APP_SOURCE_CODE_URL`, by default https://github.com/go-vikunja/app, which has the release tags from the first release on (releasing.md step 6). **Why:** each build links its source at its tag, and the script refuses when that tree does not open signed out.
6. **The App Store Connect forms and TestFlight's test information** ([store-listing.md](store-listing.md#app-store-connect)), with the privacy label, which is still to be decided: as Vikunja's account publishes, the public demo and Vikunja Cloud are the developer's own servers; under Pricing and Availability, "iPhone and iPad Apps on Apple Silicon Macs" and "Apple Vision Pro" off. **Why:** Beta App Review needs the test information before external testers get a build, the label has to match who runs the servers, and the app was never tried on a Mac or a Vision Pro ([Releases]), which App Store Connect offers it on unless turned off.
7. **`ios=` committed** (the maintainer, in a reviewed pull request before beta.1's tag): the Apple Distribution certificate's SHA-256 in `tool/ci/release_certificates.txt` ([releasing.md](releasing.md#after-the-push) step 10). **Why:** `publish-ios` fails while it is empty or names another certificate than the secret holds.
8. **The iOS jobs in the maintainer's test repository** (the maintainer, before beta.1's tag): with `VIKUNJA_APP_RELEASE_DRY_RUN` and `VIKUNJA_APP_IOS_JOB` set to `true` there, a `v*` tag runs `build-ios` and `dry-run-ios` ([releasing.md](releasing.md#the-ios-dry-run)). **Why:** the ad hoc signing and the archive's round trip through the artifact then run on GitHub's runner without a key; the export with the real certificate and the upload run only in `publish-ios`.

### 6. The app's pages on vikunja.io

The About page and both listings link the app's pages on vikunja.io: the section "Mobile app" of the privacy policy, which leads to the page `/privacy/mobile-app`, the help page `/help/mobile` with "Delete your account", and the imprint ([Releases], [store-listing.md](store-listing.md#the-website)).

1. **The pages are published;** what they still lack is in [upstream-drafts.md](upstream-drafts.md#the-pages-on-vikunjaio) ([what kolaente does](#3-outside-github) step 11). **Why:** each address answers 200, so the release scripts pass; what is left is the privacy page's completeness and the help page's notice that the app "isn't released yet", which goes with [1.0.0](#cutting-100).
2. **Open each address** of that table signed out, each with its anchor (the maintainer, once they are published). **Why:** the release scripts check only that each page answers 200, not that its anchor exists, that a redirect stays on vikunja.io, or that the imprint's scope sentence names the apps.

### 7. The first runs

The CI and the dry runs passed in the maintainer's test repository with throwaway keys; what only go-vikunja/app's own runs and its first tag reach is below.

1. **Watch these runs in go-vikunja/app** (the maintainer, until beta.1's release run):
   - anonymous pulls from Docker Hub against its rate limits (a login is not built);
   - GitHub's macOS runners, which three times had none free for `ios` ([releasing.md](releasing.md#when-the-publish-job-fails));
   - `ios` on the image `xcode-27` (Xcode 27, like the releases), booting a simulator for the XCTests after the build, and resolving sentry_flutter's Swift package, the `sentry-apple-binaries` checkout and its two binary archives, whose download stalled for about 18 minutes in a sandboxed local build ([releasing.md](releasing.md#each-testflight-build));
   - the per-ABI APKs in the release build and its artifact; the first runs of the workflows "Upstream versions", "Website pages" and "Vikunja server release" and of Dependabot. "Website pages" runs against the published pages ([step 6](#6-the-apps-pages-on-vikunjaio)); as a workflow of its own, its failure would not hide one of "Upstream versions"; "Vikunja server release" fails from its first run if Vikunja has published a release newer than the pin by then ([releasing.md](releasing.md#a-new-vikunja-release));
   - Gradle's dependency verification on Linux, whose `aapt2` is trusted without a checksum, and of the Sentry artifacts ([releasing.md](releasing.md#gradle-dependency-verification));
   - the workflow "Contract matrix", whose nightly run starts with the push and which pulls six server images from Docker Hub per run ([Servers](decisions.md#servers));
   - the release build taking the repository variable `VIKUNJA_APP_SENTRY_DSN`, whose log shows the OK line of `check_sentry_dsn` or its notice, and the DSN itself in the step's environment, as GitHub masks no variable ([releasing.md](releasing.md#crash-reports));
   - the workflow "Crowdin" ([releasing.md](releasing.md#the-workflow-crowdin)): the download of the pinned CLI and its checksum, the source upload into `/app/app_en.arb`, the one download and what it writes, and the pull request from the workflow's token with its runs waiting for approval;
   - the environments' first deployments: `crowdin`'s from the workflow "Crowdin" on `main`, `release`'s from beta.1's tag, waiting for a reviewer, and `store-listing`'s from the first run of the workflow "Store listing" on `main`, which also shows whether "Manage store presence" covers the upload ([releasing.md](releasing.md#the-workflow-store-listing));
   - beta.1's `publish-ios` on `xcode-27`: the keychain, the profiles, the export of the ad hoc archive with its App Group and the upload, which no test reaches ([releasing.md](releasing.md#each-testflight-build)).

   Each fix is a commit on `main`; the tag waits for a green run. The real signing, the publishing, the Play uploads and the environment's reviewers first run on go-vikunja/app's first tag. **Why:** a release tag cannot be moved, so a failure is better found on `main` than on the tag.

### 8. The threat model

Each beta is public: its tag publishes a GitHub release with the APK, marked as a prerelease, and the APK on dl.vikunja.io ([Releases]), TestFlight's link is public, and anyone can join Play's open test. So the [threat model](threat-model.md#84-sign-off)'s review "before each store release" comes before `v1.0.0-beta.1` ([Releases]). The maintainer, with the release candidate:

1. **Section [8.2](threat-model.md#82-manual-on-the-android-emulator) on the emulator** in full with the release build, signing in the two accounts, items 5 and 10 on a Google Play image; with it the R33 check, a start of `MainActivity` from another app's activity without `FLAG_ACTIVITY_NEW_TASK` (`adb shell am start` adds that flag, so it needs a caller app), with the fix R33 describes, and the hand-over of a second copy in the app's own task (R33): a reminder tap and a shortcut while a picker, an opened attachment or a settings page is open bring the running app to the tap's target, the app icon after a reminder started the app brings the task back as it was, and logcat shows only the app's own engine running Dart. With a build that has the crash reports' DSN, a report of each kind the app sends (an uncaught Dart error, a SEVERE log record, a Java crash, an NDK crash), each arriving scrubbed ([Diagnostics]). And the Android storage flush (`plugins/vikunja_storage_flush`): sign in, stop the app at once (`adb shell am force-stop io.vikunja.app`), start it again, and the account is still signed in. And the notification action's hold (`plugins/vikunja_action_hold`): with the app swiped away, Done on a reminder; a few seconds later WorkManager's diagnostics (`adb shell am broadcast -a androidx.work.diagnostics.REQUEST_DIAGNOSTICS -p io.vikunja.app`, then `adb logcat -d | grep ActionHoldWorker`) list the worker as succeeded, well before its 60 s, and the Done reaches the server. **Why:** these checks need the system's surfaces, a real sign-in and a Play image, which no automated test has; no test runs the storage flush or the notification action's hold on Android itself.
2. **Section 8.1** on the tree to be tagged, with its checks of the settings of go-vikunja/app. **Why:** it runs the automated checks on exactly what ships and covers by hand the settings no job sees.
3. **The update and smoke tests** (part of 8.2's item 13): [releasing.md](releasing.md#cutting-a-release) step 7, the old app built from its last commit `cdbc6e3` ([developer guide](development.md#update-and-smoke-tests-on-an-emulator)). On an emulator below Android 16, also check whether an old reminder set before the update fires before the first start ([The previous app]). **Why:** beta.1 replaces the old app on its testers' devices, and only these tests try that update.
4. **The maintainer's sign-off** in [section 8.4](threat-model.md#84-sign-off): the residual risks of section 7 accepted or reopened, and the questions that R19, R21, R33 and R36 leave to the maintainer answered (R17 is accepted for the beta). Section 8.3 waits for the device test; the row says so. **Why:** the beta is public, and section 9 asks for a sign-off before each store release.

### 9. Cutting beta.1

The maintainer, as [releasing.md](releasing.md#cutting-a-release) says; `app/pubspec.yaml` already has `1.0.0-beta.1+1`, and Play's What's new for 1000001 exists:

1. **The checks before the tag** (releasing.md steps 1 to 8): Cronet checked, German complete, as for every `x.y.0` and its betas ([Languages]), both dry runs ([Android](releasing.md#the-dry-run), [iOS](releasing.md#the-ios-dry-run)), the workflow "Contract matrix" ([Servers](decisions.md#servers)) green on `main` or each failure recorded in [Servers](decisions.md#servers) and accepted by the maintainer, the reminders after a force stop, the smoke and update tests, and a green CI run on `main`. **Why:** a release tag is never moved, so what would fail it is found before it; after the tag only the reviewer's approval stands between the build and the publishing.
2. **Tag `v1.0.0-beta.1` and push the tag** (releasing.md step 9). **Why:** the tag's release run uploads the bundle to Play's `beta` track, the APK to dl.vikunja.io and the GitHub release.
3. **Check all three** (releasing.md step 11). **Why:** the job checks the files it uploads, not what GitHub, dl.vikunja.io and the Play Console then show.
4. **Approve the iOS build:** the job `publish-ios` of the tag's release run (releasing.md step 13). **Why:** TestFlight gets the tag's build from that job, after a reviewer's approval.

## The beta on Google Play

`io.vikunja.app` is in production in Vikunja's account, so the closed test that a new personal account needs before production, at least 12 testers opted in for 14 days in a row ([testing requirements][play-testing-14]), does not apply, and there is no production application ([Releases]). Each beta goes to the track `beta`, Play's open testing, which the release workflow uploads to ([Releases]), to all its testers at once. [store-listing.md](store-listing.md#testing-and-production) has the track's settings. The maintainer, with the permissions of [part 3](#3-the-play-developer-account):

1. **Before the first upload:** the listing, its screenshots and every App content form, Data safety included, as [part 4](#4-the-play-app) says. **Why:** Play counts the open track like production ([testing tracks][play-tracks]).
2. **The track** (before the first upload): anyone can join, without a list; the feedback channel is `hello@vikunja.io`, which the opt-in page shows; countries as for production. **Why:** the opt-in page shows the feedback channel to every tester, and a tester outside the track's countries cannot join.
3. **The first beta:** the bundle of `v1.0.0-beta.1` comes from the release run ([part 9](#9-cutting-beta1)). Allow some days before it is available: Google may review the release first. **Why:** the invitation waits until testers can install it.
4. **The opt-in link,** `https://play.google.com/apps/testing/io.vikunja.app`, then [the invitation](#the-invitation), once the release is available. **Why:** testers join only through that link.
5. **The old app's testers:** look in the Play Console whether the track still has testers of the old app's beta. They get beta.1 as an update over the old app. **Why:** that is the update path of [The previous app] on real devices, so their reports come first. [uncertain: whether the track has testers; the Play Console shows it]

The production release of 1.0.0 is the release run's staged rollout ([cutting 1.0.0](#cutting-100)); Google may review it first (up to 7 days).

## TestFlight

[releasing.md](releasing.md#each-testflight-build) covers the build and its upload; [store-listing.md](store-listing.md#app-store-connect) the test information.

- **Internal testers** (up to 100 users of the App Store Connect team, the maintainer among them) install a build as soon as it is processed, without a review ([TestFlight overview][tf-overview]).
- **External testers** come through a group with a public link: set the link's criteria (iPhone and iPad, iOS 15 or later) and a tester limit, for example 100, raised when needed ([external testers][tf-external]).
- **Beta App Review** checks the first build of each version that goes to external testers; later builds of the same version might not need a full review, only one build of a version can be in review at a time, and at most six builds go to review in 24 hours. Every 1.0.0 beta has the iOS version 1.0.0, so beta.1 is the one that waits.
- **Test information** ([test information][tf-info]): the beta app description and feedback email of [store-listing.md](store-listing.md#app-store-connect); for Beta App Review the contact (name, phone, email), sign-in required with `demo` and `demo` in the sign-in fields, never in the notes, and `fastlane/metadata/review_information/notes.txt` as the notes.
- **What to Test** for each build, in the dialog that opens when the build is added to the external group, in English and German ([beta.1's](#what-to-test-for-beta1)).
- **Builds expire after 90 days;** a beta that runs longer needs a new build before then.

## Texts for testers

The feedback address in these texts is `hello@vikunja.io` ([Releases]).

### The invitation

> **Test the new Vikunja app before its release**
>
> The new Vikunja app is coming to Android, iPhone and iPad: the app for Vikunja, the open-source task manager that people run on their own servers. It is open source (MIT License): https://github.com/go-vikunja/app
>
> Before version 1.0.0 I am looking for testers. You need:
>
> - an account on a Vikunja server, version 2.3.0 or newer: your own, your organization's, or Vikunja's public demo (tap "Try the public demo" in the app; the demo account is shared and reset now and then, so keep real data out of it);
> - an Android phone or tablet with Android 7.0 or newer and a Google account, or an iPhone or iPad with iOS 15 or newer.
>
> **Android (Google Play):**
>
> 1. Open https://play.google.com/apps/testing/io.vikunja.app with the Google account you use in Play and join the test.
> 2. Install or update Vikunja from Google Play. If you have the earlier Vikunja app, the beta replaces it and takes over your server.
>
> **iPhone and iPad (TestFlight):** install TestFlight from the App Store, then open [the public TestFlight link] on your device and accept.
>
> **Reporting a problem or an idea:**
>
> - in the app: Account tab, the version at the very bottom, then "Help and bug reports";
> - by email to [the feedback address], with the app's version, your device and system version, your Vikunja server's version and the steps that show the problem; the row "Support details" after "Help and bug reports" shows these and more and shares them when you tap Share, without your tasks, names or passwords;
> - on Android as private feedback on the app's page in Google Play; on iPhone and iPad through TestFlight: take a screenshot in the app and share it as beta feedback, or send feedback from the app's page in the TestFlight app.
>
> Please leave passwords and tokens out of every report, and report a security problem privately to security@vikunja.io, not in a public issue.
>
> Thank you for helping!

### Die Einladung

> **Teste die neue Vikunja-App vor der Veröffentlichung**
>
> Die neue Vikunja-App kommt für Android, iPhone und iPad: die App für Vikunja, die Open-Source-Aufgabenverwaltung, die man auf dem eigenen Server betreibt. Sie ist Open Source (MIT-Lizenz): https://github.com/go-vikunja/app
>
> Vor Version 1.0.0 suche ich Testerinnen und Tester. Du brauchst:
>
> - einen Account auf einem Vikunja-Server ab Version 2.3.0: deinem eigenen, dem deiner Organisation oder der öffentlichen Demo von Vikunja (in der App „Öffentliche Demo ausprobieren“; den Demo-Account teilen sich alle, und er wird ab und zu zurückgesetzt, also gib dort keine echten Daten ein);
> - ein Android-Smartphone oder -Tablet ab Android 7.0 mit einem Google-Konto oder ein iPhone oder iPad ab iOS 15.
>
> **Android (Google Play):**
>
> 1. Öffne mit dem Google-Konto, das du in Play nutzt, https://play.google.com/apps/testing/io.vikunja.app und nimm am Test teil.
> 2. Installiere oder aktualisiere Vikunja aus Google Play. Hast du die bisherige Vikunja-App, ersetzt die Beta sie und übernimmt deinen Server.
>
> **iPhone und iPad (TestFlight):** Installiere TestFlight aus dem App Store, öffne dann [den öffentlichen TestFlight-Link] auf deinem Gerät und nimm die Einladung an.
>
> **Fehler oder Ideen melden:**
>
> - in der App: Tippe im Tab „Account“ ganz unten auf die Version, dann auf „Hilfe und Fehler melden“;
> - per E-Mail an [die Feedback-Adresse], mit der Version der App, deinem Gerät und seiner Systemversion, der Version deines Vikunja-Servers und den Schritten, die den Fehler zeigen; die Zeile „Support-Details“ nach „Hilfe und Fehler melden“ zeigt das und mehr und teilt es, wenn du auf „Teilen“ tippst, ohne deine Aufgaben, Namen oder Passwörter;
> - unter Android als privates Feedback auf der Seite der App in Google Play; auf iPhone und iPad über TestFlight: Mach in der App einen Screenshot und teile ihn als Beta-Feedback, oder sende Feedback von der Seite der App in der TestFlight-App.
>
> Lass Passwörter und Tokens bitte aus jeder Meldung heraus, und melde ein Sicherheitsproblem vertraulich an security@vikunja.io, nicht öffentlich.
>
> Danke, dass du hilfst!

### What to Test for beta.1

TestFlight's What to Test for the first build, with Apple's names (Home Screen, Home-Bildschirm, Mitteilungen). A beta on Play can be announced with the same text and Android's names: home screen, Startbildschirm, Benachrichtigungen.

> Vikunja app 1.0.0-beta.1 is the first beta. Please use it for your tasks as you would every day, and try in particular:
>
> - signing in to your Vikunja server, or "Try the public demo", and the first sync; a second account if you have one;
> - the Overview, Upcoming and search;
> - your projects in the List, Kanban, Table and Gantt views: creating, checking off, moving and reordering tasks;
> - "New task" with Quick Add Magic: dates, labels and the project typed into the title ("How Quick Add Magic works" explains it);
> - a task's details: dates, reminders, repeating, labels, assignees, the description with a checklist, comments and attachments;
> - offline: change something without a connection; the app sends it when you are back online;
> - reminders as notifications, also with the app closed, and the notification's Done and Snooze buttons;
> - the widgets on your Home Screen;
> - the app lock: Account tab, App lock and privacy;
> - the app in English and in German.
>
> Tell me about anything that crashes, looks wrong, is slow, is hard to use or is missing: in the app with Help and bug reports on the About page (Account tab, the version at the bottom), through TestFlight's feedback, or by email to [the feedback address]. The row Support details on the same page gives you what to add to a report.

### Was du in beta.1 testen kannst

> Vikunja-App 1.0.0-beta.1 ist die erste Beta. Nutze sie bitte für deine Aufgaben wie sonst auch, und probier vor allem aus:
>
> - die Anmeldung auf deinem Vikunja-Server oder „Öffentliche Demo ausprobieren“ und die erste Synchronisierung; einen zweiten Account, wenn du einen hast;
> - „Überblick“, „Anstehend“ und die Suche;
> - deine Projekte in den Ansichten Liste, Kanban, Tabelle und Gantt: Aufgaben erstellen, abhaken, verschieben und umsortieren;
> - „Neue Aufgabe“ mit Quick Add Magic: Datum, Labels und Projekt direkt im Titel („So funktioniert Quick Add Magic“ erklärt es);
> - die Details einer Aufgabe: Termine, Erinnerungen, Wiederholung, Labels, zugewiesene Personen, die Beschreibung mit einer Checkliste, Kommentare und Anhänge;
> - offline: Ändere etwas ohne Verbindung; die App sendet es, sobald du wieder online bist;
> - Erinnerungen als Mitteilungen, auch wenn die App geschlossen ist, und die Tasten „Erledigt“ und „… später“ in der Mitteilung;
> - die Widgets auf deinem Home-Bildschirm;
> - die App-Sperre: im Tab „Account“ unter „App-Sperre und Privatsphäre“;
> - die App auf Deutsch und auf Englisch.
>
> Schreib mir zu allem, was abstürzt, falsch aussieht, langsam ist, schwer zu bedienen ist oder fehlt: in der App mit „Hilfe und Fehler melden“ auf der Seite „Über die App“ (im Tab „Account“ ganz unten auf die Version tippen), über das Feedback von TestFlight oder per E-Mail an [die Feedback-Adresse]. Die Zeile „Support-Details“ auf derselben Seite gibt dir, was du einer Meldung beilegen kannst.

## During the beta

- **Where reports land:** the inbox of the feedback address, `hello@vikunja.io` (also the replies to TestFlight's invitations and the address on Play's opt-in page); Play's private feedback from testers in the Play Console [uncertain: where the Console lists it]; TestFlight's feedback with screenshots and its crash reports in App Store Connect under TestFlight; the issues of go-vikunja/app, through its bug and feature forms. A security problem goes privately by email to security@vikunja.io, with the PGP key on [vikunja.io/security](https://vikunja.io/security/), never into a public issue ([SECURITY.md](../SECURITY.md)).
- **The beta log:** for each report its date, channel, platform and version, what happened, and the fix with its beta.N, without testers' names or addresses. It goes into the [Releases] decision.
- **Each fix ships as the next `v1.0.0-beta.N`,** never as a moved tag ([releasing.md](releasing.md#cutting-a-release)): a commit on `main` with its green CI, then the tag, whose release run uploads the bundle to Play's `beta` track, once a reviewer of the environment `release` approves it. Its What's new on Play is the committed `fastlane/metadata/android/<language>/changelogs/<versionCode>.txt`, written in the release commit ([Releases](decisions.md#releases)); the iOS build goes to TestFlight with its What to Test.
- **Crash data** comes from Play vitals, TestFlight's crash reports and, from the testers who allow them, the app's own crash reports in Vikunja's Sentry ([Diagnostics](decisions.md#diagnostics)), in the old app's project, once the maintainer has set its key ([part 1](#1-the-repository-and-ci)); a build without the key has none. Release builds print nothing. A tester's report can carry the support details ([Diagnostics](decisions.md#diagnostics)): the versions, the background state, the queue's counts and failure kinds, the last session end and the app's redacted diagnostics log of the last 7 days.
- **The privacy page for the app** describes the testers, the stores' statistics and the downloads before any of them existed: read those statements again once the beta has started ([upstream-drafts.md](upstream-drafts.md#the-pages-on-vikunjaio)).

## Before 1.0.0

In any order unless a step says otherwise, before the tag `v1.0.0`:

1. **The iOS device test** (the maintainer, on an iPhone or iPad, before the App Store submission): [the list below](#the-ios-device-test); the results go into the [Releases] decision. **Why:** the iOS checks so far ran on the simulator, so what only a device and App Store Connect show is untested until then.
2. **TalkBack, Switch Access and VoiceOver** (the maintainer at the controls, in the device phase): the manual passes of [accessibility-checklist.md](accessibility-checklist.md#2-manual-on-android), with VoiceOver from the device test; the Accessibility Scanner is not used ([Accessibility](decisions.md#accessibility)); the checklist's 15 flows take about two to three hours. **Why:** no automated test hears what a screen reader says or moves through the app by switch.
3. **The threat model again** (the maintainer, on the tree to be released; [section 9](threat-model.md#9-review-cadence)): 8.1, 8.2 again for what changed since the beta's sign-off, 8.3 from the device test, and a new row in [section 8.4](threat-model.md#84-sign-off). **Why:** 1.0.0 reaches every user of the old app through production, and section 9 asks for the review before each store release.
4. **The public demo** (the maintainer asks the Vikunja maintainers): whether the testers and the stores' reviewers may use try.vikunja.io with the demo account (the review notes ask the reviewers not to delete it) and whether there are times it should not be used ([Releases]), or whether the reviewers can have an account of their own on a server that is not reset. **Why:** App Review signs in with it, and a deleted or reset account during a review fails the review.
5. **The written offer's wording** for desugar_jdk_libs (kolaente confirms it; [what kolaente does](#3-outside-github) step 23; the text is in `app/assets/legal/android.md`, [Releases]). **Why:** Play and dl.vikunja.io rely on it for the library's source.
6. **The privacy page's open points** ([upstream-drafts.md](upstream-drafts.md#the-pages-on-vikunjaio)): the legal bases and periods that kolaente checks, what App Store Connect shows of the testers, and the statements about the stores' statistics and the testers, which the maintainer reads again once the beta has started. **Why:** those statements were written before any tester or download existed, and the policy must describe what actually happens.
7. **France** (open; the maintainer, before the App Store submission): Apple's [export compliance table][apple-export] asks for a French encryption declaration for an industry-standard algorithm that the operating system does not provide, and the app's `dart:io` TLS uses BoringSSL from the Flutter engine. The choices: file the declaration with the ANSSI, find an exemption that covers it, or leave France out of the App Store's availability. **Why:** App Store Connect's availability includes France unless it is left out, and the declaration is Apple's condition for it.
8. **The iOS widgets** (the maintainer, after the device test): accepted or reopened; it is still in review. **Why:** its device checks are part of the device test.
9. **Accessibility Nutrition Labels** (the maintainer, in App Store Connect): blank unless the passes of step 2 and the device test confirm a feature ([store-listing.md](store-listing.md#app-store-connect)); once the TalkBack and VoiceOver passes confirm it, the README's "Accessible and adaptive" may say "made for TalkBack and VoiceOver" again. **Why:** a label is a public claim of support, and an unchecked one would be false; the README makes the same kind of claim.
10. **The App Store's screenshots** (the maintainer, on the simulators), then `python3 -I tool/check_store_metadata.py --strict`, merged, and the workflow "Store listing" with the store `app-store` before the submission ([store-listing.md](store-listing.md#screenshots), [releasing.md](releasing.md#the-workflow-store-listing)). **Why:** the check fails while a store's minimum set of screenshots is missing, the submission needs them, and the workflow puts them and the texts into the version.
11. **Large screens and colors on Android devices** (the maintainer): back swipes in the task pane on a tablet, a foldable (the pane unfolded, none in tabletop posture), and the widgets' colors in light and dark ([Look and layout]). **Why:** none of them was checked on a device.
12. **The emulator accessibility scan** (on an emulator, with the release build signed in): `tool/e2e/accessibility_scan.sh` through all its screens at 100 % and at the largest font, the Kanban board and the home-screen widgets among them ([development.md](development.md#accessibility-scan-on-an-emulator)); each finding is fixed or becomes a deviation in [Accessibility](decisions.md#accessibility). **Why:** the scan of the release build ran at 100 % font only and left out the Kanban board.

No US export report is due: since BIS's rule of 29 March 2021 ([86 FR 16482][bis-rule]) the annual self-classification report covers only mass-market components and executable software ([15 CFR 740.17(e)(3)][cfr-740-17]), not an end-user app with standard encryption only ([releasing.md](releasing.md#export-compliance)).

### The iOS device test

The list gathers the iOS phase's known gaps ([Releases]), section [8.3](threat-model.md#83-final-ios-phase) of the threat model and the device notes on the App language row and the maintainer's UI review ([Languages], [Look and layout]). It runs on the maintainer's iPhone or iPad with Xcode 27.2 (27B52; the iOS phase's simulator checks used 27.1), and the results go into the [Releases] decision.

- [ ] The first signed build and its TestFlight upload: App Store Connect's processing passes, the real test of the privacy manifests and the required-reason APIs.
- [ ] Whether a release build needs `DEAD_CODE_STRIPPING=NO` for the lock-screen widgets.
- [ ] The sensitive clipboard (8.3 #3): a new API token and a share link copy, do not reach a Mac through Universal Clipboard, and the pasteboard is empty after two minutes.
- [ ] Widget links and notification taps (8.3 #4, #5): rows carry the key, another account's widget row and notification switch accounts, the same link from Safari or Notes does not.
- [ ] Widgets (8.3 #6): rows, titles and their VoiceOver labels redacted on the Lock Screen and in StandBy; Done from a widget asks for the unlock; the project picker with two signed-in accounts; after a Done on a row the widget redraws at once (in the simulator it took up to 20 seconds). The setup fields, the project picker of one account, placed widgets and "+N more" passed in the simulator.
- [ ] Widgets in the signed build: the setup fields on the device, the app and the extension sharing the App Group, and the extension seeing the placed widgets, so a project, label or saved filter widget keeps being written (the request markers of every widget the system lists).
- [ ] Widgets after midnight and Done: with the app closed and no background run, after midnight the rows show dates instead of Today or Tomorrow, VoiceOver reads them, VoiceOver says Overdue for a row shown overdue, and the medium and larger widgets show "Open Vikunja to update". Done on a widget row takes away the task's pending reminder and one already shown in Notification Center at once, before the app runs (the extension reaches the app's notifications); a Snooze on another task's notification does not bring them back. If the extension cannot reach them, record it as a limit in [Notifications and widgets].
- [ ] Widgets after a restart: with a Tasks widget set to an account and a Quick add widget set to a project, on the Lock Screen and the Home Screen, restart the device. Before the first unlock and after it no widget says "Account removed"; within 15 minutes of the first unlock the Tasks widget shows its list again, and Quick add its project. Record whether the widgets were drawn at all before the first unlock.
- [ ] The app lock (8.3 #7): the passcode fallback, the lockout, Done in a locked notification (`task_locked`) asks for the unlock.
- [ ] Snooze-only reminders: a reminder of a task in a read-only or archived project (`task_snooze`) offers 10 minutes, 1 hour and Tomorrow and no Done, also while the app lock is on.
- [ ] App lock and a clock set back: with the lock on and 1 minute, turn off Set Automatically, leave the app for 2 minutes or more, set the time back to just after leaving and return: Face ID asks; a return within the minute opens without a visible delay.
- [ ] The connection settings under SecTrust (8.3 #8): handshake pinning, a PKCS#12 client certificate, CA trust under the 825-day rule, access headers through NSURLSession, ASWebAuthenticationSession's warning for a pinned server.
- [ ] A restore (8.3 #9): an encrypted backup restored to another device brings back no tokens, connection secrets, databases or widget files.
- [ ] The capture cover (8.3 #11) in a real screen recording, AirPlay or mirrored display.
- [ ] Photo locations (8.3 #12): a photo from Photos, a photo and a video taken with the camera, and a drone picture picked in Files, each without its location on the server.
- [ ] The XCTests (8.3 #14): `xcodebuild test -scheme RunnerTests` on a simulator passes its 46 tests, the HEIC one run (they passed on the iOS 27 simulator; once more on the tree being released).
- [ ] A Done or Snooze while the app is not running (8.3 #16): with the app swiped away, Done on a reminder marks the task done on the server and takes its notifications away, Snooze brings the reminder back at its new time, also with the app lock on; a tap on the notification body still opens the task; Done with the app open or in the background runs once.
- [ ] Widgets with the app closed (8.3 #17): an Overdue widget takes in a task due later today at its due time, with the new count read by VoiceOver, without the app or a background run; a project widget removed and placed again keeps getting the project's new tasks (both passed in the simulator; VoiceOver's count waits for the device).
- [ ] The held iOS plugins ([releasing.md](releasing.md#held-ios-plugins)): a build with the newest `file_selector_ios`, `image_picker_ios` and `webview_flutter_wkwebview` runs the file and photo pickers, the photo-location check above and the description editor; if they pass, one commit lifts the three pins.
- [ ] Background refresh through BGTaskScheduler (`io.vikunja.app.sync`).
- [ ] An account's online flows (the simulator checks had only an expired session).
- [ ] Increase Contrast, Bold Text, Reduce Motion and VoiceOver: [accessibility-checklist.md](accessibility-checklist.md#3-final-ios-phase) section 3.
- [ ] iPad: the wheel popups as cards, an iPad mini and an 11-inch iPad, Split View and Slide Over.
- [ ] The task pane and the colors ([Look and layout]): a back swipe in the task pane on an iPad goes back one task, and the widgets' folders show their shifted colors in light and dark.
- [ ] The iOS parts of the maintainer's UI review ([Look and layout]): the help button, the new-task sheet above the home indicator, the Cupertino Theme control on the Account tab, the project folder in light, dark and tinted rendering.
- [ ] The App language row ([Languages]): the Language entry in Settings with one and with two preferred languages.
- [ ] The About page's "Help and bug reports" row opens the help page on vikunja.io.
- [ ] The support details ([threat model 8.3](threat-model.md#83-final-ios-phase) #13): the Runner builds with the device channel's `backgroundState`, the page's Background App Refresh and Low Power Mode lines follow the settings, and Share opens the share sheet from its button on an iPad.
- [ ] iOS 15 to 17.3 (8.3 #10): the sign-in fallback below iOS 17.4 and the system SQLite on iOS 15, if a device is at hand. Otherwise the maintainer decides: accept it untested, borrow a device (Xcode 27 is reported to debug only on iOS 17 or later, so such a device may take TestFlight builds only [unverified]), or raise the minimum.

## Cutting 1.0.0

Once everything [before 1.0.0](#before-100) is done (the app is in production on Play already, so no production access is applied for), the maintainer:

1. **The release** as [releasing.md](releasing.md#cutting-a-release) says: `app/pubspec.yaml` to `version: 1.0.0+1`, Cronet checked, both dry runs, a green CI run, the tag `v1.0.0` (version code and iOS build 1000099), the approval by a reviewer of the environment `release`, the GitHub release and dl.vikunja.io checked. **Why:** it is the first release to production, which reaches every user of the old app.
2. **Google Play:** the release run uploads the bundle to production as a staged rollout, to the share `VIKUNJA_APP_PLAY_ROLLOUT` (0.1 when unset); raise or complete it in the Play Console as [the rollout](releasing.md#the-rollout) says, with its abort thresholds. Google may review the production release first (up to 7 days). **Why:** the workflow never changes a rollout after its upload, and a halted stage keeps a regression to the users who have it.
3. **The App Store:** approve the job `publish-ios` of `v1.0.0`'s release run ([releasing.md](releasing.md#each-testflight-build)); in App Store Connect add the build to version 1.0.0 with the version's texts and screenshots, the App Review information (the sign-in information in its fields, the notes, the maintainers' answer if Apple asks for it) and France as [releasing.md](releasing.md#export-compliance) decides, choose the 7-day phased release ([the rollout](releasing.md#the-rollout)), then submit it for review. Once 1.0.0 is released it takes no more builds; fixes go into 1.0.1. **Why:** the App Store has no rollback, so the phased release is the only way to slow a regression.
4. **Afterwards:** the store links and the GitHub release in the README and on the help page on vikunja.io (kolaente publishes it: the notice that the app is not released yet goes, the store links come), the [Releases] decision completed, and the beta and 1.0.0 row closed in the roadmap. **Why:** until then the README and the help page send people to the beta.

## Sources


[play-app-signing]: https://support.google.com/googleplay/android-developer/answer/9842756
[android-verification]: https://developer.android.com/developer-verification/guides
[play-device]: https://support.google.com/googleplay/android-developer/answer/14316361
[play-testing-14]: https://support.google.com/googleplay/android-developer/answer/14151465
[play-tracks]: https://support.google.com/googleplay/android-developer/answer/9845334
[tf-overview]: https://developer.apple.com/help/app-store-connect/test-a-beta-version/testflight-overview/
[tf-external]: https://developer.apple.com/help/app-store-connect/test-a-beta-version/invite-external-testers/
[tf-info]: https://developer.apple.com/help/app-store-connect/test-a-beta-version/provide-test-information/
[apple-complete-review]: https://developer.apple.com/help/app-review/before-submitting-for-review/complete-review/
[apple-export]: https://developer.apple.com/help/app-store-connect/reference/app-information/export-compliance-documentation-for-encryption/
[bis-rule]: https://www.federalregister.gov/documents/2021/03/29/2021-05481/export-administration-regulations-implementation-of-wassenaar-arrangement-2019-plenary-decisions
[cfr-740-17]: https://www.law.cornell.edu/cfr/text/15/740.17
[vikunja-contact]: https://vikunja.io/contact/
[crowdin-cli-sources]: https://crowdin.github.io/crowdin-cli/commands/crowdin-upload-sources
[crowdin-cli-translations]: https://crowdin.github.io/crowdin-cli/commands/crowdin-upload-translations
[crowdin-config]: https://support.crowdin.com/developer/configuration-file/
[crowdin-github]: https://support.crowdin.com/github-integration/
[gh-token]: https://docs.github.com/en/actions/concepts/security/github_token
[gh-approve]: https://docs.github.com/en/actions/how-tos/manage-workflow-runs/approve-runs-from-forks
[gh-environments]: https://docs.github.com/en/actions/how-tos/deploy/configure-and-manage-deployments/manage-environments
[gh-actions-settings]: https://docs.github.com/en/repositories/managing-your-repositorys-settings-and-features/enabling-features-for-your-repository/managing-github-actions-settings-for-a-repository
[crowdin-cli-release]: https://github.com/crowdin/crowdin-cli/releases/tag/5.6.0
[crowdin-cli-download]: https://crowdin.github.io/crowdin-cli/commands/crowdin-download-translations
[gh-roles]: https://docs.github.com/en/organizations/managing-user-access-to-your-organizations-repositories/managing-repository-roles/repository-roles-for-an-organization
[gh-secrets]: https://docs.github.com/en/actions/how-tos/write-workflows/choose-what-workflows-do/use-secrets
[gh-ruleset-bypass]: https://docs.github.com/en/repositories/configuring-branches-and-merges-in-your-repository/managing-rulesets/creating-rulesets-for-a-repository#granting-bypass-permissions-for-your-branch-or-tag-ruleset
[gh-required-reviews]: https://docs.github.com/en/pull-requests/collaborating-with-pull-requests/reviewing-changes-in-pull-requests/approving-a-pull-request-with-required-reviews

- Google Play and Android: [Play App Signing][play-app-signing], [developer verification][android-verification], [device verification for new personal accounts][play-device], [testing requirements for new personal accounts][play-testing-14], [testing tracks][play-tracks]
- Apple: [TestFlight overview][tf-overview], [external testers][tf-external], [test information][tf-info], [complete review][apple-complete-review], [export compliance documentation][apple-export]
- US export: [86 FR 16482][bis-rule], [15 CFR 740.17][cfr-740-17]
- Vikunja: [contact][vikunja-contact]
- Crowdin, read on 2026-11-16 for [the translations on Crowdin](#the-translations-on-crowdin): [the CLI's source upload][crowdin-cli-sources] and [translation upload][crowdin-cli-translations], [the configuration file][crowdin-config], [the GitHub integration][crowdin-github]
- GitHub and Crowdin, read on 2026-11-22 for the workflow "Crowdin": [the workflow's token and the pull requests it opens][gh-token], [approving workflow runs][gh-approve], [environments][gh-environments], [the Actions settings][gh-actions-settings], [Crowdin CLI 5.6.0][crowdin-cli-release], [the CLI's translation download][crowdin-cli-download]
- GitHub, read on 2026-11-22 for [who does what on GitHub](#who-does-what-on-github): [repository roles][gh-roles], [secrets and variables][gh-secrets], [bypass lists of rulesets][gh-ruleset-bypass], [required reviews][gh-required-reviews]

[Identity and scope]: decisions.md#identity-and-scope
[Notifications and widgets]: decisions.md#notifications-and-widgets
[Diagnostics]: decisions.md#diagnostics
[Look and layout]: decisions.md#look-and-layout
[Languages]: decisions.md#languages
[The previous app]: decisions.md#the-previous-app
[Releases]: decisions.md#releases
