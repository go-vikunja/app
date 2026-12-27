# Decision log

This log holds the app's important decisions by topic, each with its reason ("why: ...") as it holds in the finished app. A decision belongs here when it changes how the app or its release works, is a rule that keeps users, data or security safe, records a server, store or platform behavior the code cannot show, or is a deliberate choice someone could reverse by accident. How the code carries a decision out, with the reasons that belong to the mechanism, is in [architecture.md](architecture.md), each topic naming its sections; work still to do in [roadmap.md](roadmap.md), [beta.md](beta.md) and [releasing.md](releasing.md); fixes, review notes, step records and history stay in git. Each topic's Limits list the known gaps of the app as it is, each marked by its kind: *Server:* (only a change in Vikunja's server can fix it; drafts of those changes are in [upstream-drafts.md](upstream-drafts.md)), *Platform:* (the OS, a store, a browser, or a plugin or library outside the app), *App:* (the app itself could change it) or *Not built:* (a feature left out on purpose). A decision is not reversed without discussing it first. The background for some topics is in [research/](research/README.md).

How to cite it: in code comments, tests and tool messages, `(decision log: <Title>)` with the topic's heading exactly as written, at the end of the sentence, such as `(decision log: Sessions)` or, for two topics, `(decision log: Sync, Outbox)`; a deviation of quick add from the web as `QA-<n>` alone, such as `QA-8`. Docs link the heading's anchor: `[Sessions](decisions.md#sessions)` from `docs/`, `[Sessions](docs/decisions.md#sessions)` from the repository root. A heading is renamed only together with its citations.

The earlier numbered log (D1 to D118) is in git: `git show ae594a5:docs/decisions.md`.

## Topics

- [Identity and scope](#identity-and-scope): the official app, its ids, name, icon and license.
- [Stack and structure](#stack-and-structure): Flutter, the workspace, the libraries and the code rules the code cannot state by itself.
- [Servers](#servers): probing and capabilities, the support floor 2.3.0, Vikunja 2.8.0 and the contract tests.
- [Connections](#connections): the transport, unencrypted connections, connection settings per server, the probe and realtime.
- [Accounts and sign-in](#accounts-and-sign-in): browser sign-in, several accounts, account settings and link-share guests.
- [Sessions](#sessions): the server's session facts and how the app keeps every session alive.
- [Sync](#sync): the local database, full and incremental sync, background runs and realtime.
- [Outbox](#outbox): how local changes reach the server, and which writes stay online.
- [Tasks](#tasks): lists, search and filters, opening and editing a task, swipes and selection, the trash.
- [Projects](#projects): the Projects tab, views, Kanban, manual order, Table and Gantt, labels, teams and sharing.
- [Quick add](#quick-add): Quick Add Magic's grammar, its deviations QA-1 to QA-21, adding and the composer.
- [Descriptions, comments, attachments](#descriptions-comments-attachments): rich text as hostile input, the editor, comments, attachments and offline details.
- [Notifications and widgets](#notifications-and-widgets): which tasks notify, local scheduling, actions, activity and home-screen widgets.
- [Security and privacy](#security-and-privacy): the threat model, the app lock, screens and notifications, data on the device, errors and other apps.
- [Diagnostics](#diagnostics): the support details, the diagnostics log and opt-in crash reports.
- [Look and layout](#look-and-layout): design and color, device settings and the shell, large screens, the screens in the maintainer's order.
- [Accessibility](#accessibility): WCAG 2.2 AA as the yardstick, the deviations accepted on purpose and the guards.
- [Languages](#languages): US English as the base, Crowdin and German, language and region on the device.
- [The previous app](#the-previous-app): the first start after the update of the old Android app, and what it clears and keeps.
- [Releases](#releases): channels and versions, CI, signing and publishing, iOS, stores and pages.

## Identity and scope

How the code carries this out: [architecture 2](architecture.md#2-the-repository).

### The official app

- The app is the official Vikunja mobile app, in https://github.com/go-vikunja/app. No file names a maintainer, except the commit authorship.
- **Ids:** `io.vikunja.app` on Android and iOS, permanent once signing keys or store listings exist. On Android the app ships as an update in the old app's listing in Vikunja's Play account, signed with Vikunja's upload key (why: the old app's installs keep updating; [The previous app](#the-previous-app)).
  - Derived: `io.vikunja.app.widgets` and the App Group `group.io.vikunja.app`. The app scheme and the OAuth `client_id` are one value, `vikunja-io.vikunja.app`, as the maintainer chose ([Accounts and sign-in](#accounts-and-sign-in)).
  - `User-Agent`: `Vikunja-App/<version>[+<build>] (<system> <version>)` (why: `Vikunja/…` could read as the server's own requests).
  - No `applicationIdSuffix` for debug builds (why: two installs would share the sign-in scheme, and the browser could hand the sign-in to the wrong one).
- **Name and icon:** **Vikunja** in both stores and languages, never called unofficial, with an icon derived from Vikunja's logo and the old official app's icons as the look to follow. The only icon source is Vikunja's `logo.svg`, copied byte for byte ([branding/README.md](../branding/README.md)).
  - The name and the logo belong to the Vikunja project and are not under the MIT License; the logo is used with the project's permission, and a fork that distributes its own build uses its own name and logo.
- **No former name:** no file's text or path names the app's former development name or the one proposed before it; the git history keeps them. Test data carries the new names, the E2E users `vikunja-app-e2e` and `vikunja-app-e2e-2` included. No guard tests for names, ids or license texts.

### License and contributions

- **MIT,** with the line `Copyright (c) Vikunja and contributors`, exactly so, without a year. Third-party material in old commits keeps its own license; test files with vectors from Vikunja's tests stay AGPL-3.0-or-later and never ship.
- **Nothing of Vikunja's ships but its logo** (why: Vikunja's server and web are AGPL-3.0-or-later, which the MIT-licensed app cannot take in): the app reads the web for behavior and writes its own code and texts ([Languages](#languages)), and the editor keeps only what the stored HTML needs.
- **Vikunja's contribution rules** apply, the app's code rules in `CONTRIBUTING.md`: no CLA and no DCO; translations only through Crowdin; security reports privately to security@vikunja.io. Not added: `AGENTS.md`, `CLAUDE.md`, `CODEOWNERS`, `FUNDING.yml`, a GitLab CI.
- **Source and offer:** only release builds link the source, the tree at the release's tag, which must open signed out (why: every release links its source for everyone; [Releases](#releases)). The Vikunja project makes the written offer for the desugar_jdk_libs source (GPL-2.0 with the Classpath exception) through hello@vikunja.io, which Google Play and dl.vikunja.io rely on; GitHub releases carry the source itself.

## Stack and structure

How the code carries this out: [architecture 2](architecture.md#2-the-repository), [3](architecture.md#3-inside-the-app), [4.3](architecture.md#43-network) and [9](architecture.md#9-tests).

- **Flutter** is pinned by version and SHA-256 in `tool/ci/pins.sh`, and the same version is used locally (why: what the release job builds is what was tested).
- **One pub workspace** with a single `pubspec.lock`; `flutter pub get` runs only at the root.
  - `packages/*/lib` stays free of Flutter (why: this code must also run on the plain Dart VM).
  - The pure packages test with `flutter_test` and `flutter test`, never `package:test` (why: in the shared resolution it conflicts with the `test_api` that `flutter_test` pins).
- **material_ui and cupertino_ui,** never `package:flutter/material.dart` or `cupertino.dart` (why: the SDK's Material library is being decoupled and deprecated, so there is no migration later).
- **Riverpod 3 with code generation,** and a headless `ProviderContainer` for the non-UI isolates (why: background runs, notification actions and widget callbacks build the same object graph without a widget tree).
- **go_router** for every route (why: owned by flutter.dev, works with material_ui, and `StatefulShellRoute` gives the shell its per-tab stacks).
- **dio everywhere;** the packages receive a configured `Dio` and never pick a transport (why: the interceptors for auth, retry and redacted logging are shared, while the app picks the stack per server, [Connections](#connections)).
- **Hand-written v1 and v2 adapters** over one shared DTO layer (why: both versions share the server's models, v1 has no usable spec, and the app needs a fraction of the operations); swagger_parser with retrofit stays the fallback if v2 grows faster than the adapters can follow.
- **Screens only through repository interfaces** and domain types, never DTOs or ports (why: an implementation can change without touching a screen, and widget tests use fakes).
- **Lists read whole** outside the sync stop after 200 pages (10,000 items). Kept apart on purpose: the sync's walks, which never cut ([Sync](#sync)), reads of a bounded window, and the outbox's label search by title, which reads to the end.
- **Deep task comparison** (`vikunja_domain`'s `deepTaskEquals`) deduplicates the lists of a filter evaluated on the device, and any new code that deduplicates tasks uses it (why: a renamed label or a local change leaves `updated` alone); `Task ==` stays shallow (why: the sync and the outbox rely on it leaving out the reminders).
- **package:html is held at exactly 0.15.7** (why: the bounded HTML parser subclasses its internals to count its work, [Descriptions, comments, attachments](#descriptions-comments-attachments)); an upgrade is a change of its own that rereads those internals against the budgets.
- **Checked layers:** `core/` imports nothing of the app but itself and the localizations, and `bootstrap/` is imported only by itself and `main.dart`; an exception needs an entry with its reason, and the only one is the home-screen widgets' code in `core/widgets/`. A screen's code (`features/*/presentation/`) names neither the database nor an account's clients nor a DAO.
- **The parity suite** runs one body of cases through the app's sync, outbox and repositories against the unit tests' fakes and against the test server over v1 and v2 (why: a fake that drifts from the server shows); cases match failures by kind, never by code.
- **Rejected:** a key prefix `account.<id>.` for per-account preferences, and one stored shape for the user settings and the wire's (why: each needs a migration of every install; the account wipe test gives the guarantee without one, [Security and privacy](#security-and-privacy)).

Limits:
- *Platform:* `webview_flutter`, `flutter_riverpod`, `sentry_flutter` and `file_selector_android` import the SDK's legacy libraries internally.
- *App:* No check of the DTOs against the server's OpenAPI spec.
- *App:* The parity suite has no Kanban case and no second user.

## Servers

How the code carries this out: [architecture 4.1](architecture.md#41-connecting), [4.3](architecture.md#43-network) and [9](architecture.md#9-tests).

### What the app reads of a server

- **Probing:** `/api/v2/info` and `/api/v1/info`, each counting only as a 200 with a JSON body whose `version` is a string, and every API version that counts is recorded (why: `/api/v2` exists only from 2.4.0, and proxies can hide it). The probe follows at most one redirect, never one from `https` to `http`.
- **Capabilities, never version strings alone:** features check what the API versions, version thresholds, `/info` flags and `enabled_pro_features` allow (why: development builds report `dev` or `unstable`, and admins and licenses switch features).
- **Addresses in `/info`** (`frontend_url`, the legal links, the OpenID providers') count only as `http(s)` with a host and without user info (why: the app shows and opens them, and user info makes one host read like another, as in a shared link).
- **`/info` is read again while signed in,** for the active account in front, at most every 6 hours, and at once, at most every 5 minutes per account, when a task named by its index is not found on an account stored as 2.3; the task is read once more when the server now has the by-index route (why: until the next read in front, an upgraded server stored as 2.3 keeps the filtered read, which does not follow v2's 307 to a task moved to another project). An answer from another root or an unsupported server is not stored, and an API version the account has is only ever added, never dropped (why: a timed-out `/api/v1/info` would otherwise move attachment previews to v2). A changed server or API version rebuilds the account's API clients and sync engine, as a new sign-in does, but its sync status goes on (why: a status that started over would send the router to the first-sync screen, over whatever the user was editing).

### The support floor

- **Vikunja 2.3.0 and newer,** 2.4.0 and newer with a reachable `/api/v2` first-class (why: browser sign-in, the only sign-in, needs the OAuth 2.0 + PKCE endpoints, which exist from 2.3.0; the old app required 2.3.0 too). The floor stays: what older servers get wrong is fixed in the app, and the v1 adapter stays for 2.3.x and for proxies that hide `/api/v2`. An older server gets a blocking banner and nothing to sign in with, and a shared link to it, or a guest's link opened again there, says so in the overview's words before the link is sent (why: a guest runs on the same adapters and sync, and what older servers do differently is answered only from 2.3.0).
- **What older servers do differently, and the app's answer:**
  - Below 2.5 on v2, every merge-patch or full PUT of a task or project the user follows fails with 422: the app adds `"subscription": null` to those patches, which 2.4.0 to 2.8.0 accept, keeping the follow.
  - Before 2.6 every link-share guest is listed with read permission: the app reads the shared project itself ([Accounts and sign-in](#accounts-and-sign-in)).
  - Before 2.7 a deleted link share's token gets a codeless 500 on v1: a token renewal, at most every 5 minutes, tells a gone share from a server error.
  - 2.3 has no task-by-index route, and its 404 looks like an unknown project's: below 2.4 the task is read by filtering the project's tasks by `index`.
  - 2.3 keeps project identifiers in their typed case, unique only in exact case: an identifier names the exact match, else the only match ignoring case.
  - Before 2.6 the server refuses to unfollow what a followed project covers (403): such a follow shows as fixed, naming the project to unfollow.
  - Before 2.5 the server keeps a deleted done or default column: the app reads the board first and clears it ([Projects](#projects)).
  - Before 2.9 the server ignores a saved filter's stored search (`s`, where the web keeps plain words): the device applies it to the filter's tasks only from 2.9.
  - Before 2.9 a search that is only a number finds only the texts that hold it; from 2.9 also the tasks with that index or id. A stored search follows the server's version, while the app's own searches find those tasks on every server ([Tasks](#tasks)).
  - Before 2.9 a link share takes a password of under 8 bytes and answers one of over 72 with a 500: the app holds 2.9's limits on every server ([Projects](#projects)).
  - Before 2.9 the server cuts `max_file_size` to whole MiB, and one under 1 MiB counts as 20 MiB; from 2.9 it holds to the byte. The app reads the limit the same way, on an unknown version as on 2.9.
  - Before 2.9 a project identifier is unique on the whole server; from 2.9 only among the projects the user or the project's owner can access, so two of the user's projects can share one. A link that names several is left to the server, which takes the user's own project, else the oldest.
  - From 2.9 a server without password sign-in refuses the account password to CalDAV apps too: there the CalDAV page names only a token and leaves out the lockout. An unknown version counts as 2.9.
  - Before 2.9 a project move removes nobody's data, and v2 refuses the question a move can ask from 2.9 (`ask_before_access_loss`, 422): the app asks only on v2 from 2.9, and pulls a moved project's tasks whole only from 2.9 ([Projects](#projects), [Sync](#sync)).
  - Before 2.9 v2 ignores what removing a share, a team member or a team says about webhooks and share links: the app offers the choice only on v2 from 2.9, never on an unknown version ([Projects](#projects)).
  - An unknown version (only possible with `/api/v2`) counts as new for the subscription patch, the by-index route, the unfollow, a saved filter's search, a stored search that is only a number, a move's whole pull and a move's question about lost access, which a 422 refusing it sends again without, and as old for the guest's permission and the column check.
- **Accepted as they are:** on 2.3 and from 2.9 a project identifier the user cannot read is not found rather than forbidden, and the v1 previews on 2.4 to 2.6 stay out of the gone-share check. Differences that change only an order or what a view shows stay, and their tests skip.

### Vikunja 2.8.0

- **The app follows 2.8.0:** the trash and accent-free search ([Tasks](#tasks)), reminders that follow subscriptions ([Notifications and widgets](#notifications-and-widgets)), the Okabe–Ito palette ([Look and layout](#look-and-layout)), the lockout hints ([Accounts and sign-in](#accounts-and-sign-in)) and the legal links.
- **Gone stays gone:** a task is gone on 4002 or 4040 (in the trash), a project on 3001 or 3018; deletes complete on either code, queued ones too.
- **Its limits hold on every server** (why: far beyond use, and one rule keeps the outbox from producing a refusal anywhere): titles of at most 1000 code points, a longer pasted or quick-added text cut at the last space that fits, the rest starting the description; at most 100 reminders; business-day offsets in a filter up to 10000.
- **U+0000 is removed from every JSON write** (why: 2.8.0 refuses such a body with 400), and the outbox's lookups compare without it, so a pasted NUL neither duplicates a task nor fails a write for good.
- **Legal links:** every one the server lists with a text and an address that counts shows, in the server's order, on the server overview and in the Account tab; "Imprint" and "Privacy Policy" in the app's words, every other text as its admin wrote it. A relative address counts once resolved against the server's web frontend, as on the web's sign-in page (why: the web shows it).

### Contract tests

- **Per-push CI runs the latest release,** pinned by tag and the digest of its multi-platform index (why: the pin then also holds on CI's amd64).
- **The contract matrix** runs the contract tests beside CI against the newest release of each minor line from the floor, 2.3.0 to 2.9.1, 2.5.0 and 2.6.0 included: nightly in go-vikunja/app, on every `v*` tag and by hand. Before a release is approved, what fails in the tag's run is fixed or recorded in this log ([releasing.md](releasing.md#cutting-a-release)).
- **Version-aware tests:** a behavior that differs between releases is asserted from its first release, skipped or asserted the old way before it; each gate is proven by flipping it one release lower.
- **The test server listens on `127.0.0.1` only,** in CI too (why: open registration with a public JWT secret).
- **Server facts the test servers rely on:** the sign-in limit cannot be turned off, so they raise it from 10 to 1000 a minute. SQLite runs with immediate transactions, set through the database path (why: parallel writes then wait instead of failing with "database is locked"), which relies on the server appending its options after a `?`. Releases before 2.7 can hang under immediate transactions, so 2.3.0 runs without them.

Limits:
- *App:* The older releases run only at night and on tags; the matrix is no required check and holds a release only through its reviewer.

## Connections

How the code carries this out: [architecture 4.3](architecture.md#43-network).

### The transport

- **Platform stacks:** Cronet on Android and NSURLSession on iOS, through native_dio_adapter (why: on Android `dart:io` ignores user-installed CAs and system proxies, dart-lang/sdk#50435). `dart:io` only for a server with a pin, a trusted CA or a client certificate (why: only it pins in the handshake or presents a client certificate, but it lacks the OS proxy and the user CAs).
- **Embedded Cronet, never Play services' Cronet or any Play services library** (why: it works on every device, user CAs and proxies included, the app holds no proprietary code, and F-Droid stays possible).
- **No HTTP flags, no telemetry** in Cronet (why: a flags file from a system-image package could change its features or swap in the platform's `HttpEngine`).
- **Body caps:** 64 MiB per answer, 2 MiB for avatars, 25 MiB for attachments read into memory (why: one endless answer from a hostile server would take the app's memory); the `/info` probe cuts its own body, and an upload's check after a lost answer reads no further than the file's length. A download to a file stops past the attachment's listed size (why: the file would be refused anyway) and at 1 GiB in any case, before the request when the listed size is larger (why: the server lists the size it likes and could fill the device's storage; 1 GiB is about 20 times the largest upload the app sends and 50 times Vikunja's default `files.maxsize`). A realtime message past 4 MiB ends the socket like a dropped connection (why: it carries one notification, and one cut off comes with the inbox's catch-up after the reconnect).
- **Cronet's security fixes come only with an app update,** so a newer `cronet-bundled` is looked for at each Chrome stable release that fixes `net/`, BoringSSL or QUICHE and before each release ([releasing.md](releasing.md#raising-cronet)).

### Unencrypted connections

- **The OS allows cleartext** (Android's network security config, iOS's `NSAllowsArbitraryLoads`) so home-LAN `http://` servers can be reached; ATS exceptions and Android's per-domain rules are fixed at build time, so the in-app consent is the actual control. Never `NSAllowsLocalNetworking` or the web-content and media variants (iOS fact: iOS then ignores `NSAllowsArbitraryLoads` and blocks confirmed `http` to fully qualified hosts, such as split-DNS names, `*.ts.net` and VPN hosts).
- **`https` first:** `http` only when no scheme was typed and every `https` candidate failed to connect; a rejected certificate does not count (why: a TLS server answered, so the user is pointed at the certificate, never at cleartext).
- **"Connect without encryption?"** is asked once per origin, revocable, and enforced in the transport for requests and `ws://`; only the bare `GET` of `/info` passes without it. A browser sign-in to an `http` server without it, never given or revoked, asks it before the browser opens, and so do the web's settings pages that ask for the password (why: the password typed there would otherwise travel in clear text, for a sign-in the transport then refuses). No stack follows a redirect (why: an `https` origin could hand the request to an `http` one past the consent, and `dart:io` would copy access headers to another origin).
- **"Use unencrypted http:// instead?"** is asked every time an address typed without a scheme reached `http` only because `https` failed, consent or not (why: a network that blocks port 443 looks like an `http` server, and the consent is for the server, not for a network taking `https` away).
- **No `http` account is upgraded to `https`** (why: the account id derives from the root, [Accounts and sign-in](#accounts-and-sign-in)). The app offers a new account over `https` and, once the same user is signed in there, the removal of the `http` one, naming its unsent changes (why: with both, every reminder comes twice). Signing that account out forgets the offer (why: its id would stay in the backed-up preferences).
- **An address beside its twin over the other scheme shows the scheme,** as the maintainer chose: an account or a server whose host another account, or another of "Your servers", has over the other scheme, such as an `http` account kept beside its `https` one, shows its `http://` or `https://`, in the account switcher and its button's label, the Accounts list, the Account tab's header, the account choice for a link or a share, a widget's account choice, the Share to Vikunja sheet, the removal question and "Your servers" (why: the two would read alike, and only the scheme says which one is unencrypted; elsewhere it would only add noise).

### Connection settings per server

- **Per origin** (scheme, lower-case host, effective port): a pin or a trusted CA, a client certificate, access headers and the consent. No header value reaches an interceptor, and access headers go only to their own origin, never under a name the stack, Vikunja or the socket set.
- **Pin:** the SHA-256 of the leaf's DER, checked in the handshake before any HTTP byte, never by dio's `validateCertificate` (why: it runs after the request was sent); trust on first use, and a changed certificate stops every request until the user accepts it.
- **CA:** on iOS the leaf must name the server and be valid for at most 825 days (Apple's rule). A pin and a CA exclude each other (why: the CA would verify the chain before the pin is asked).
- **Client certificate:** a `.p12` or `.pfx` with its password (why: `dart:io` needs it for every context); a private-CA server then needs its CA or a pin in the app (why: device-installed certificates do not reach `dart:io`). Platform fact: under TLS 1.3 `dart:io` reports a refused certificate only at the first read, and `SSLV3_ALERT_HANDSHAKE_FAILURE` comes with any mismatch, so it never counts as a refusal.
- **nginx refuses over HTTP:** it finishes the handshake without the client certificate it asked for, or with one it cannot verify, and refuses with an HTTP answer: its 495 and 496 count as a refused certificate, and so does a 400 or 403 HTML page that names a certificate, nginx's own or a server's `error_page` (why: a page of another status that mentions a certificate is too likely something else).
- **Secrets** (header values, the PKCS#12 file and its password) in secure storage, the rest in the preferences, so settings without secrets work before the first unlock.
- **Fail closed, and no outage:** no request leaves without its origin's settings, and one they stopped never counts as a connection failure: nothing falls back to `http`, queued writes stay queued, no offline state shows, and the pages that read the server themselves offer the settings (why: retrying does not help; a change of the settings does, or the device's unlock).
- **No secret in a message:** an error quoting a stored header value or password of 8 characters or more loses its text (why: shorter values turn up by chance in ports and host names).
- **Before every browser sign-in** a dialog names what the browser meets that the settings do not cover (why: the browser does not use them): the fingerprint to compare, a CA warning, the client certificate needed in the device settings, the access login, another sign-in host.

### Probe and realtime

- **The `/info` probe** runs before any trust check, so it reads at most 256 KiB (why: enough to classify login pages) and ends after 10 s (why: the connector's bound of 17.5 s then holds for every adapter).
- **The realtime socket** runs on `dart:io` with the origin's settings; user CAs are trusted for every server ([threat model](threat-model.md) R8). A settings failure ends it until the next resume or edit, and polling stays ([Sync](#sync)).

Limits:
- *Platform:* The browser legs do not use the settings: a pinned or private-CA server shows the browser's warning at every sign-in, the password typed there is protected only by the user's check, and an access proxy shows its own login every time.
- *Platform:* Chromium's network stack lags Chrome stable by weeks ([threat model](threat-model.md) R34), and no lockfile names the protobuf shaded into Cronet, so no scan sees it.
- *Platform:* `NSAllowsArbitraryLoads` also drops ATS's TLS 1.2 and forward-secrecy minimums for `https`.
- *App:* An `http` account's unsent changes go with it unless sent before it is removed.
- *App:* nginx's refusal of a client certificate reads as another answer, such as no Vikunja server, an access proxy or a refused request, when it comes with a status other than 400, 403, 495 or 496 (such as an `error_page` that redirects or sets another status), when its 400 or 403 is no HTML page (a body that does not begin with `<`, such as the text or JSON a `return` sends), or when its page does not name a certificate in its first 64 KiB the way English, German, Dutch or a Romance language spells it (`certifica…`, `Zertifikat`), such as nginx's own 403 page for a `return 403;` behind `ssl_verify_client optional`; at the probe, a 403 with a challenge or a page with a password field reads as an access proxy first.
- *Not built:* SPKI pins, `Proxy-Authorization`, client certificates from the OS key store, a SOCKS proxy.

## Accounts and sign-in

How the code carries this out: [architecture 4.2](architecture.md#42-accounts-and-tokens).

### Signing in

- **Browser sign-in only:** OAuth 2.0 with PKCE in the system browser; no password or TOTP in the app, no API-token login, no OIDC in an embedded WebView (why: Vikunja plans to remove password login, and from 2.3.0 the web's login page covers local, LDAP, OIDC and TOTP).
- Client id and redirect scheme `vikunja-io.vikunja.app` (server facts: no client registry, the id need only match between the authorize and the token call, the scheme must start with `vikunja-`).
- **The browser session is ephemeral,** and a sign-in page on another origin than the server root is named first, "Sign in at {host}?", except for "Sign in again" at the origin the account last signed in at (why: with no consent screen and no RFC 9207 `iss`, a server could send the sheet to another server's sign-in page and redeem the code of the account signed in there). No request carrying a token follows redirects.
- **The callback must match** the redirect URI and the state, and "Sign in again" takes only the account's own user: another is refused before anything is stored, and its session logged out (why: an account's data and queued changes belong to its user).
- Create account is the normal browser sign-in; Forgot password and invite links open the web in the external browser (why: the web drops the app's sign-in on an invite registration).
- A shared text with an admin's invite asks first, naming the host, as a project's link does, and while signed in can still become a task; the invite is checked only after Open invitation (why: the check sends its token to the link's host, and the text may only mention the link).
- **iOS 15.0 is the minimum** (why: below 17.4 flutter_web_auth_2 falls back to the older ASWebAuthenticationSession initializer, which handles the custom scheme; only `https` callbacks need 17.4).

### Several accounts

- **Several accounts:** a server plus a user, or a link-share guest, each with its own tokens, database, outbox and sync state; one is active in the UI, background sync and reminders cover all.
- **The registry** holds no secrets, and no write may bring back a removed account or lose one this build cannot decode.
- **Account id:** 32 hex digits of `sha256("${serverRoot}|${userId}")`, a guest's of `"${serverRoot}|share|${shareId}"`, so one server under two addresses is two accounts ([Connections](#connections)).
- **No screen reads another account's database:** a switch closes what is over the shell and resets the tabs; one from outside (a link, a notification or widget tap, a share) first lets open pages go as Back would, and Keep editing refuses it.
- Inactive accounts' outboxes drain in the foreground, but only the active account syncs there (why: queued changes are what cannot wait); their server notifications are pulled there too, at most every 5 min ([Activity](#activity)).
- **Removal is a full sign-out** (server logout, tokens, registry entry, database, notifications) and crash-safe: what failed is tried again at the next start (why: a reminder with a task title, a widget's content or an unsent comment must not outlive its account). A failed removal says so, and the account stays, marked to sign in again (why: its session was retired already).
- **Signing straight back in** waits for a wipe of the account still running (why: the same id would attach to the old database isolate and work on deleted files).

### Account settings

- Saved online at once. **Writes never wipe the web's settings** (why: v1 `POST` and v2 `PUT` replace everything, and an omitted `frontend_settings` wipes every web setting): from 2.7.0 a merge-patch of the changed fields, before that a full write from a fresh raw read that keeps unknown keys.
- **What needs a password or code is on the web:** password, email, two-factor, data export, account deletion and its cancel; no password field, QR code or two-factor secret in the app. Returning from there checks the session at once.
- Two-factor status is not read over `http` before 2.7 (why: the answer carries the secret).
- **Delete account on every server** (why: Apple Guideline 5.1.1(v) and Play require it where accounts are created); where the server does not allow it, the app says whoever runs the server can.
- API tokens always expire (30, 60, 90 days or a picked day); on 2.8.0 the Task and Project management presets include the trash's permissions, as on the web.
- **Lockout hints:** 2.8.0 locks a local account at the tenth wrong password, from any device or CalDAV app, until a password reset; there every "The web asks for your password." adds the lockout sentence, and the CalDAV page recommends a CalDAV token. A scheduled deletion says on every server that the web asks for the password.

### Link-share guests

- **Kept in the official app.** A guest may do what the web's interface offers a link share of its permission and the server accepts (not what the web reaches only by a typed address), plus editing its own comments and assigning people already on the device; a write guest gets less than the web only in the column guard ([Projects](#projects)). No QR scanner.
- A guest's permission is the stored project permission, never the token's claim (why: the server reads the share on every request).
- **Secrets:** the JWT and the hash in secure storage; the share's password only when "Remember the password on this device" is ticked, off by default (why: a renewed token never expires, and the password guards someone else's project).
- **Opening a link** stores a guest whole or not at all (why: a guest stored halfway would leave its secrets behind), and "Open link again" leaves a switch or removal made meanwhile standing.
- **Session:** the 72 h token from `POST /shares/{hash}/auth` is renewed, an expired one replaced by signing in with the hash; a 429 waits for `Retry-After`, and an OS-started container tries once (why: a password share must not spend the shared rate limit every half hour).
- **A gone share** ends the session only on the server's own answer, in the shape every release from 2.3.0 gives it (why: a proxy or access gate may send a JSON object of its own): v1's 400 code 13003; v2's codeless 401 on a link-share request as its own problem+json (`$schema` naming `VikunjaErrorModel.json`, no `message`); 404 code 3006 at the share endpoints, but not to a renewal on v1 from 2.9, which answers a live share so too (a server stored as older is asked for its `/info` again first); and the sign-in's 404 `{"message":"Not Found"}`, its route gone with link sharing off, once `/info` says link sharing is off (why: any proxy may send that body too). The check reads `GET /user` (why: `/token/test` passes a deleted share's token). Any other 404 or 401 (a proxy's page during a restart, an access gate) keeps the token, and the request fails as the server being unavailable (why: the guest syncs again once the server is back, instead of being asked to open the link again; its own 404 would read as a missing feature, and fail a queued upload as attachments being off). Older servers: [Servers](#servers).
- **A share that asks for its password** when the hash signs in again on its own (412 code 13001, none remembered; 403 code 13002, the remembered one refused) ends the session as "password needed", never as gone, and a refused password is forgotten (why: only the user can give it, opening the link again asks for it, and the share still exists).
- **Closed by default:** a guest reaches only the routes listed as open to it, and a new user-only action fails a test until it is listed with its reason.
- **Where a link and its password go:** without asking only to a stored server on the link's own origin whose web frontend is the link's base; else the base is probed, and a Vikunja server answering there wins; a stored server that only claims the base gets them after Continue on a card naming both hosts (why: any added server can name another's web host in `/info`, and the hash is a long-lived secret). Links with user info are refused.

Limits:
- *Server:* Without `iss` or a consent screen the sign-in mix-up stays possible; whether a named host belongs to the server is left to the user.
- *Server:* Any app with a `vikunja-…` scheme can get a token from a web login in the system browser.
- *Platform:* Browsers the plugin takes to lack ephemeral sessions (Chrome and Edge before 141, Samsung Internet before 28, Firefox before 143) can reuse a web login, which signing out of the app does not end.
- *Platform:* iOS has deprecated ASWebAuthenticationSession for `http://` pages.
- *App:* A user who continues past the link card unread, or a look-alike host, still sends the link and its password (the threat model's [R41](threat-model.md#7-residual-and-accepted-risks)).
- *Server:* 2.9 answers the renewal of a live link's token on v1 with 404 code 3006, as for a deleted share (the web renews over v2): a guest on v1 behind a proxy that hides `/api/v2` keeps its token until it expires, then the hash signs in again, so one whose share needs a password the device does not remember opens the link again every 72 h.
- *App:* With link sharing turned off, v1 answers a guest's every request with a 500 on every release and, before 2.9, still renews its token (from 2.9 it refuses every share's renewal alike): a guest on v1 (2.3.x, or behind a proxy that hides `/api/v2`) learns that its access ended only once its token has expired unrenewed and the hash signs in again; until then every sync and queued change fails as a server error.

## Sessions

A live session must never be lost to the app's own mistakes. The server facts it rests on:
- OAuth sessions never "stay signed in": they end 72 h after the last refresh (`service.jwtttl`, sliding, reported nowhere); access tokens live 600 s.
- Vikunja rotates the refresh token on every refresh, without grace, and commits before it answers: a rotated token gives 401 code 16002 and the session is lost; the loser of a concurrent rotation gets 16004, on SQLite servers a 500 and then 16002. From 2.7.0 every refusal carries a code.

How the code carries this out: [architecture 4.2](architecture.md#42-accounts-and-tokens) and [6.2](architecture.md#62-background-sync-and-the-inbox).

### Keeping sessions alive

- **Background runs keep every signed-in account alive:** their first request refreshes the expired access token, which slides the 72 h window ([Sync](#sync)). Opening or resuming the app checks the active session with `GET /user`.
- An ended session marks the account `needsReauth`: its data stays, its outbox pauses, and a "Sign in again" notification is posted. Until the next sign-in the Account tab carries a dot, and a strip on every tab, in the offline banner's place, opens that tab rather than the sign-in, as the maintainer chose (why: the other tabs show only saved data, which may be days old, while the outbox waits; the Account tab's banner tells when and why a user's session ended before the sign-in).
- **"Background sync is limited"** shows while a user account is signed in and the platform blocks background runs (Background App Refresh off or restricted, an Android background restriction), not for battery saving.
- **The session reminder,** per user account, 12 h before the session would end, at 21:00 when due at night, holds no task data and never comes for a guest (why: a guest signs in again with its hash).

### Storage

- **Tokens only in secure storage, readable after the first unlock** (why: background runs, notification actions and the widget worker use them while the device is locked); before it nothing refreshes, and a locked store counts as a network error. They stay out of backups and device transfers ([Security and privacy](#security-and-privacy)).
- **Storage never resets itself** (`resetOnError: false` on Android), and only a sign-in's last write may reset it to repair a lost key (why: a reset deletes every account's tokens, also after a passing Keystore failure in a background engine).
- **A failed token read is transient:** the tokens are kept; only reads failing at app starts for 24 h with no good read between ask for a new sign-in, judged at the app's start only (why: a background engine's first Keystore read is where passing failures show).
- **A sign-in that cannot register its account** takes back what it stored (why: nothing may stay of an account the app does not list), except for an account already on the device or one whose storage held tokens or a link before (why: its entry, or one this build cannot read, names them); a guest's link, token and remembered password go after any failure (why: the link never expires on its own).
- **After an iOS reinstall** the first start wipes secure storage once (why: the Keychain survives deleting the app, the preferences do not); a wipe that fails, or hangs, is tried at the next start and leaves the previous app's session untried.

### Refreshes

- **Only the session manager refreshes,** one refresh per account and isolate at a time, adopting tokens another isolate stored. Rotated tokens are stored before the new access token is used, never over newer ones (why: storage would otherwise hold the dead refresh token for a sibling isolate).
- **Races are no end:** after 16002 or 16004 storage is re-read, and a sign of a lost race defers the call so a later one adopts the winner's tokens; a token already refused is never sent again.
- **Failure classes:** network errors, a 5xx, a 429, unreadable storage, a missing or unreadable registry connection and, from 2.7.0, a codeless 401 keep the tokens; 16002 without a race, 16003, and 412 code 1020 or 1040 end the session. Those two end it only where the request is about the user's own account, a refresh or `GET /user` (server fact: any request that loads a disabled or locked account, such as a new assignee's or the project owner's, is refused with the same codes and does not say whose it is).
- **Retirement:** sign-out, removal and a new sign-in retire the account's manager for good: no token, not even from a refresh still running, and no write; a refresh's answer never recreates credentials that sign-out deleted. A call meeting a retirement gets "no token yet" after a new sign-in and goes out with the new session, "session ended" after sign-out or removal (why: after a sign-in nothing marks the account, so "session ended" would pause its outbox for as long as the app runs).
- **Short-lived isolates never refresh** (notification actions, the widget worker): they use a valid stored access token or fail as rejected. Background runs refresh only while the answer can arrive before their deadline (why: a rotation whose answer is never stored ends the session).
- **No token is no outage:** a request that got no token never left the device, so it shows no offline state and counts as not sent in the outbox.
- **Rejected:** a full lifecycle state machine for the manager; its stop state and per-send note are sealed types with pure, table-tested decisions.

### Why a session ended

- **A restore** is tried for a user account in `needsReauth` whose end was refused with another refresh token than the stored one, or whose storage could not be read, never while storage holds a token a refresh rotated away (why: the server refuses that one too).
- **A record per account,** without secrets, of why and when the session ended; a session the server still lists is an orphan and revoked. Only for registered accounts, forgotten at sign-out (why: account ids repeat). Tokens only as SHA-256 prefixes, which [Diagnostics](#diagnostics) never prints. The reauth banner and the Account tab tell when and why.

Limits:
- *Server:* An answer lost after the server rotated still ends the session; only a short grace period on the server for the previous refresh token would prevent it.
- *Server:* The session reminder assumes the default `jwtttl`, which the server reports nowhere.
- *Platform:* On iOS a session ends when the app is neither opened nor woken for 72 h, as the OS may run the background job rarely or never.
- *Platform:* On Android a force stop drops the background job and the session reminder until the next start.
- *Platform:* A passing Keystore failure that lasts to a sign-in's third write wipes every account's tokens (the plugin's lost-key detection, read from its source only).
- *Platform:* On Android, after a sign-in repaired the key, the open app keeps the plugin's reset until it is closed, as the plugin keeps the options its storage was first opened with: a token it cannot decrypt, which in practice only a background run still holding the old key writes, is deleted as if missing, so a user account must sign in again at once instead of being retried for a day; no later start could decrypt it either.
- *Platform:* iOS warns before it ends a background run, but workmanager_apple only logs that, so an early expiry can still drop a refresh in flight unnoted.
- *App:* A key lost for good keeps the account failing for up to a day of app starts.
- *App:* Retirement is per isolate.
- *App:* The start waits up to 5 s for the saved accounts before drawing Flutter, then shows progress and Retry.

## Sync

How the code carries this out: [architecture 5.1](architecture.md#51-database), [5.2](architecture.md#52-sync), [6.2](architecture.md#62-background-sync-and-the-inbox) and [6.3](architecture.md#63-realtime).

### The local database
- **One SQLite file per account** (why: no account column is needed, and a switch never shows another account's rows), never in the iOS App Group; the widget extension never opens it.
- **Not encrypted** (why: it holds no secrets, and an encrypted file would need its key in every background isolate); out of backups and device transfer, see [Security and privacy](#security-and-privacy).
- **Keys are the server's ids,** negative temporary ids for unsent creates; no foreign key on a task's project or a relation's other task (why: either may arrive later or be unreadable).
- **The schema counts from version 1, and every version stays;** no downgrade runs.
- **Sign-out and removal delete the file;** an account that needs a sign-in keeps its data. Signing straight back in: [Accounts and sign-in](#accounts-and-sign-in).

### Runs
- **Runs of an account are serialized.** Automatic triggers join a run under way; a refresh the user starts, the outbox's after sending and the realtime socket's wait and run their own (why: a joined run may have read the server before the web's change or the sender's write, and could store the old row over the answer).
- **Keyset paging by id, never page numbers** (why: those are neither resumable nor stable while data changes), at the page size the server returns (server fact: it caps `per_page` silently).
- **Purges only at the end, never on a doubt:** an interrupted run deletes nothing; rows other writes stored during the run stay (why: a create's answer or a restore must survive); a page or walk that may have skipped an item fails the run or is walked again first (why: the item would be purged silently, with its tasks and the unsent edits that name them).
- **A stopped full run resumes** from its checkpoint unless it began over 24 h ago.
- **Archived projects' tasks are read through their project** (server fact: `GET /tasks` leaves them out): each one in a full run, and as a delta of their own in an incremental run.

### Incremental sync
- **The delta** asks for tasks `updated` after a watermark the run itself read, with 120 s of overlap (server facts: a date filter compares as if just above its second, so `>=` acts like `>`; `updated` has second precision and, before 2.9, is bumped late for comments, attachments, relations and assignees).
- **Projects and labels are read whole every run,** diffed by value (server fact: a favorite toggle bumps no `updated`). A project that becomes live (new, un-archived, restored, duplicated), is archived elsewhere or, from 2.9, moves to another parent, here or elsewhere, itself or through a parent, has its tasks pulled whole and stored as a full run stores them (why: they may be older than the watermark, and neither archiving nor the assignments the server removes from 2.9 for people who lose access through a move bump a task's `updated`).
- **Deletes are found by counts** (server fact: a deleted task leaves no trace): each project whose server total differs from the local count is walked and purged. A count the server did not report is a mismatch, never remembered, so on such a server every run reads each live project whole (why: a guessed count hides deletes).
- **A project whose task request answers "not found" or "forbidden" with any Vikunja code** (such as 3001, 3018 from the trash or 7003 for lost access) is purged with its tasks and the run goes on; a 404 without a code is a missing route and fails the run (why: with a code the server says the project was deleted, trashed or unshared after the run read the list, and a full run failing there would fail at it on every resume; a route an older server or a proxy lacks says nothing about the project).
- **A daily full resync** in the app when the last is older than 24 h, missing or seemingly in the future (why: it catches position and bucket moves, which bump no `updated`, and counts equal by chance). Headless engines and the user's refreshes stay incremental.

### Background runs
- **One periodic job for all accounts** (why: Vikunja has no push channel): Android every 30 min with a network and a battery not low, iOS `io.vikunja.app.sync`, 30 min at the earliest; skipped while the app is in front. No foreground service, battery exemption, exact alarm or expedited work (why: no special Play declaration).
- **Deadlines** 9 min on Android (WorkManager stops at 10), 20 s on iOS, as the maintainer chose (why: with up to 5 s more for token answers and the engine's start, which the run does not count, it stays under the about 30 s iOS grants); a run always reports success (why: a failure adds WorkManager's backoff).
- **Queues first:** the widgets' Done taps, then every account's queued changes, before any account syncs (why: the user's changes matter more than fresh data when the OS ends a run early); then the accounts, the longest waiting first, so none starves.
- **An unreachable server skips the account's other network steps** (why: each would wait for its own timeout), and so does a proxy's 502, 503 or 504 on the sync (why: the activity would get the same answer). One on a queued change does not skip the sync (why: the sync shows whether the server is up, and the time it stores lets the change's next attempt count, [Outbox](#outbox)).
- **One sync per account at a time** across isolates, through a lease; a run that no longer holds its lease deletes nothing (why: another run may have taken it, marked rows and let go, and a stalled run's lists can be older than the server's, so it could drop a project or label that is back, with the unsent edits that point to it).
- **A background Done whose token was rejected** gets a one-off drain on Android with a network constraint, also on a low battery (why: it sends what the user just did), which then plans the notifications from what it stored (why: a repeating task its Done moved on would otherwise ring for its next occurrence only after the next periodic run or the app's start).

### Realtime
- **One WebSocket for the active account** while the app is in front, after its first sync; never in the background, for a guest or while a sign-in is needed.
- **A hint, never a source** (server fact: only `notification.created` exists): a task or project notification requests an incremental sync and an inbox catch-up (why: events while disconnected are lost); it never replaces the timer or the inbox poll.
- **Failures fall back to polling quietly,** and repeated ones stop the socket (why: the upgrade shares the server's limit of 10 logins a minute per IP).

Limits:
- *Server:* Until the daily full resync the delta misses position and bucket moves; a server clock that steps back more than 119 s hides the edits in that gap.
- *Platform:* iOS may run the background job rarely or never (after a force quit, in Low Power Mode, without Background App Refresh); Doze stretches Android's runs.
- *App:* An automatic refresh during a run joins it, so a change made after the run read its delta comes with the next run.
- *App:* A project archived, un-archived or restored during a full run can miss tasks until the next incremental run brings them back.
- *App:* A favorite deleted in an archived project stays until a full resync, and a task whose edit failed because the web deleted it stays until its sync problem is discarded: no walk settles them.
- *App:* The lease's takeover assumes one process, as the outbox's claim does: an `android:process` or an iOS extension opening the database would let a second run sync the account, and the run it displaced stops without deleting at its next lease check. A lease left by an isolate that ended while its process lives on holds the next run for up to 3 minutes.
- *Not built:* Comments, attachments and boards are not synced, only stored as last read ([Descriptions, comments, attachments](#descriptions-comments-attachments), [Projects](#projects)).

## Outbox

How the code carries this out: [architecture 5.3](architecture.md#53-outbox) and [5.4](architecture.md#54-online-only-areas).

### Queueing
- **Local-first:** a task write changes the local row and queues the server call together; it never fails for network reasons and shows at once (why: the lists work offline, and notification actions and widgets need the same queue). A confirmation or Undo comes only once the change is stored (why: a message claiming a change the device does not hold is worse than none).
- **No 3-way merge; last write wins per field** (server facts: no precondition, `If-Match` is ignored, and v2 merges per field itself); the description is the exception ([Descriptions, comments, attachments](#descriptions-comments-attachments)).
- **v2 gets a merge-patch of only the set fields, and v1 emulates it** by read, overlay and write-back (server facts: v1's update replaces the whole task; v2 clears a date with `0001-01-01T00:00:00Z` and answers an unknown key with 422).
- **Coalescing:** no two ops of a task go out in either order, and a Retry never overwrites a newer edit; an update that may have reached the server is not folded (why: the next attempt may leave out the body it once sent).
- **Deletes are queued on every server** and can be taken back while queued. The sync never purges a row with a queued op and overlays pending changes on what it reads ([Sync](#sync)).

### Sending
- **One serial sender per account,** oldest op first, each op sent by one isolate only. It lives as long as the account's database, so a changed server or API version rebuilds the clients and sync engine but not the sender (why: a rebuilt sender left the answer to the change on its way unstored, held the queue for 5 minutes and sent the change again, a new task twice).
- **After sending, a sync run of its own follows** (why: server-computed fields arrive, and a run that read before the write cannot store the old row over the answer). The app's queue goes on meanwhile (why: a run that waits behind the daily full run can take minutes, and every later change would wait for it).
- **A repeating task's Done is applied once** (server fact: the server moves its dates and reminders on every Done it gets). Queued dates, reminders and a repeat go in a request of their own before it, and what that stored leaves the queue at once (server fact: with a Done in the same request the server moves on what it had stored and drops the edits). An edit made before the Done was first sent counts for the occurrence it marks done (why: the app shows it there); one made after that goes out after it. Where the server completed the occurrence already, its dates and reminders stand, and queued schedule edits not reflected there become a sync problem, never sent against the next occurrence; after a lost answer, so do differing edits of fields without a conflict check of their own (why: our write may have landed and been changed on the web since). Keep my version queues the held values again, never the dates and reminders (why: they belong to the previous occurrence) nor a field changed since the notice, here or on the web (why: the notice keeps the server's values from when it was made to compare).
- **Retries by what a retry can change:** what concerns the network or the session waits without counting; a 5xx, a 3xx, a 404 or 401 without a Vikunja code, a 407, or a 408 without a Vikunja code is counted and fails the op after about 107 min of backoff (why: that rides out a short outage the server answers itself, an access gate refusing so after its header expired or was rotated can be fixed in time, and a proxy that gave up on a slow request may let the next one through, while a change the server never takes holds the queue back no longer), an upload sooner (why: once its answer may have been lost, each attempt is a lookup that may download the whole file again), and its lookup's download counts too when it breaks off or times out after the server answered, while one that got no answer waits (why: a network that resets long transfers must not download up to 50 MiB again at every backoff, often over mobile data, without a sync problem ever showing); a create that may have reached the server is never sent again blindly ([Creates](#creates)); everything else fails at once (why: a retry would only repeat it).
- **A proxy's 502, 503 or 504 without a Vikunja code waits while nothing else got through** since the op's previous attempt (why: a restart or upgrade behind the proxy may take hours). Once a sync of any run or isolate, another op or the read before a create got through, it counts like any 5xx (why: the server is up, and an op it fails behind the proxy must not hold the queue forever). A wait keeps the op's count in a row (why: 502s between 500s would otherwise spare the op).
- **An ended session pauses the sender** until the next sign-in, so a session's end never loses an edit. A change refused for a disabled or locked account (412 code 1020 or 1040; before 2.7.0 a locked one answers 1026, which is a sync problem like any other refusal) pauses it only once `GET /user` shows that the account is the user's own; another person's is a sync problem of that change alone (why: the queue would otherwise stand still over someone else's account, with nothing to sign in to). Signing out or removing an account first names the queued changes it would lose, uploads held for an Undo included, warns when their count is unknown, and asks again if more would be lost.
- **Sync problems** are listed on the Account tab with Discard, and Retry where another attempt can help, never for an unconfirmed task create (why: it cannot be checked again, [Creates](#creates)). Discarding an update or a delete reads the task from the server first, and a failed read changes nothing (why: an edit is never lost offline). Discarding a task create asks first, as deleting the task does (why: the task goes for good with everything typed into it).

### Creates
- **A create stores its row under a negative id, never reused,** and nothing goes out under it before the create is through (why: the server assigns ids and has no idempotency key).
- **A date only when set, the project only in the path;** labels, assignees and placements follow as an update (server facts: an omitted date is stored as the zero date, and a v1 body's `project_id` would override the path).
- **A lost answer is never guessed:** the create cannot be told from an unrelated task, so it becomes an unconfirmed create in Sync problems, keeping the draft and the ops behind it, never adopting a title match or resending blindly. A connect timeout, which proves nothing was sent, and a captive portal's page are retried.
- **An unsent create first checks that the server answers,** unless it did within the last 30 s, and stays unsent on a failure it would wait for (platform fact: Cronet and NSURLSession fold the connect phase into one timeout, so on Android and iOS a server that drops connection attempts would otherwise strand every create as unconfirmed).

### Sets, relations, positions, labels
- **Labels and assignees change as id deltas** inside the update, only what differs from a fresh read (why: the bulk endpoints and the v1 body replace the whole set, dropping what the web added meanwhile). Answers saying the change is there already (8001, 4021, a 403 for a label no longer attached) count as done.
- **Reminders go as the task's whole list** ([Tasks](#tasks) for equal instants).
- **The cover is a field of the update,** set and cleared offline too and shown at once (why: v1 writes the whole task back, so a cover sent beside an edit on its way put one of them back). A queued cover whose attachment the server no longer has is left out of the update, and a cover the server still names after its attachment was deleted is cleared with the next update (server fact: the server refuses every update of a task that names a deleted attachment).
- **Relations ride the update as edge deltas,** and the app writes the inverse rows itself (server fact: the server keeps the inverse edge but bumps `updated` only on the task the request named).
- **Kanban placements and manual list positions are fields of the update** (why: they ride the queue's ordering, failures and sync problems), and none sets back a later project move or done change. The bucket move goes before the position (server facts: neither bumps `updated`, and a move keeps the old position). A new task is placed by a placement, never `bucket_id` on the create (why: that applies to one view and would change the lost-answer match).
- **Labels are created offline too,** under a negative id like tasks; a lost answer adopts only this user's label of exactly that title made around the attempt.
- **Uploads go through a lane of their own** (why: a large file would hold every edit back for minutes), one file per request (why: per-file errors carry no name). After a lost answer an upload is never sent again blindly: its local copy goes only once the server's file is verified byte for byte, else it stays a sync problem whose Retry only looks again. Background runs leave uploads alone.

### What stays online
Applied at once on success, nothing queued, a message offline:
- Kanban columns, projects and views ([Projects](#projects) says why).
- Deleting a project, which drops queued work only for what the server confirms gone; a create that may already have made its task in a surviving project stays, and moved or unverified tasks keep their queued edits and uploads. Queued moves are sent first, and while one cannot go, its sync problem included, the server is asked where it has the task: the delete is refused if that is the project or a subproject, or if the server gives no answer; archiving does the same (why: the server would delete those tasks with the project, before 2.8 for good, or refuse their moves once it is archived; the device cannot tell where a task is after a move without an answer).
- Duplicating a task, after draining its queued ops (why: the server copies its own state, and a lost answer could not be told apart).
- Comments and reactions (why: the server orders the thread and gives a comment its id; the kept draft loses nothing).
- Following a task or project; unfollowing one that a followed project covers stores an opt-out from Vikunja 2.6.0 on ([Servers](#servers) for older ones).
- Changes to labels the server has, attachment deletes, teams and shares. Deleting the cover's attachment sends the task's queued cover change first and clears the cover through the queue, and is refused while that cannot go (why: the server would keep naming the deleted attachment and refuse every later edit of the task).

Limits:
- *Server:* Repeatable writes are at least once: an op whose answer could not be applied locally may be sent again, and a failed op that may have reached the server, retried after a newer edit, can overwrite that edit's fields when its own body never arrived.
- *Server:* The requests of one update are not atomic; Retry sends only what is missing.
- *Server:* A task create answered with a 5xx, or cut off between the server check and the create, becomes an unconfirmed sync problem at once, which no retry resends.
- *Server:* Label recovery matches title, creator and time, so it can adopt a label made elsewhere within the lookup window.
- *App:* An edge or label naming a waiting create holds the task's later edits back.
- *App:* A done column chosen on the web after a card move was queued on that board is known only after a sync; a Done sent before then is undone by the move.
- *App:* An outage over one to two hours that the server answers itself with a 5xx turns the queued ops into sync problems one after another ("Try all again" resends them, but only looks up an upload that may have reached the server). A proxy answering everything with a 502, 503 or 504, or with a 2xx page, holds the queue as long as that lasts.
- *App:* The claim rule assumes one process: an `android:process` or an iOS extension opening the database would send an op twice.
- *App:* A repeating task marked done offline leaves the lists and the widgets, and its next reminder is not scheduled, until its Done is sent and the sync after it brings the next occurrence, which only the server works out ([Sending](#sending)); with the app closed, iOS may hold that back until the app's next start ([Sync](#sync)).

## Tasks

How the code carries this out: [architecture 3](architecture.md#3-inside-the-app), [4.3](architecture.md#43-network) and [5.2](architecture.md#52-sync).

### Lists and search

- **Lists come from the local database through the device's filter engine,** so a change shows at once, offline too. Positions come from per-view snapshots downloaded when a list opens (older than 5 min), when a subproject joins it or on pull, never in the sync (why: positions are per view and never bump `updated`).
- **Lists by due date follow the web's Overview of 2.9 on every server:** nearest due date first, tasks without one last, then the highest priority, then newest first; so the Overview, Upcoming, Favorites, a label's and a saved filter's list and the widgets.
- **The subtask tree follows the web's of 2.8.0 on every server:** rows at depths 0 to 5, a task expanded only where it first appears.
- **A row with subtasks collapses,** an app addition, as the web's List view always shows them: a button at its end hides them, remembered per list on the device and open by default, and Select all leaves the hidden rows out (why: a long subtree pushes the other tasks off a phone's screen, and the server keeps no such state).
- **Show done,** an app addition, shows a `done = false` view's done tasks in a Done part, per view, off by default.
- **Upcoming pins every overdue open task in an Overdue part,** on by default (why: what is late shows at a glance; the web drops the lower bound). A custom range starts at its first day's midnight, the presets keep the web's exclusive bounds (why: a task due at 00:00 of the first chosen day belongs to it).
- **A saved filter's own list shows the done tasks it matches** unless its text says `done = false` (why: the web writes "Show done tasks" into the filter text), at most the 100 most recently done (why: a filter can match a whole history, and loading it on every change makes the list stutter).
- **The filter engine** (`vikunja_logic`) implements the server's grammar, translated from its fexpr reader (BSD 3-Clause) and go-datemath (ISC), notices in `packages/vikunja_logic/THIRD_PARTY_NOTICES.md`. Filters the server answers with a 500 are refused with 4019; one the engine refuses, or one naming `bucket_id`, falls back to the server's list with a notice. A date equal to a bound matches as written, where the server on SQLite is off by one. Dates use the user's timezone setting, else the device's zone, on the device and in what the app asks the server for, as the maintainer chose (why: a filter-column board and a List view of one project must agree; server fact: a filter stores none).
- **The filter builder is a text field in the web's syntax** with suggestions (why: it keeps every filter the web can write).
- **Search ignores case and accents on every server,** in the global search and every field that filters on the device; `like` filters and stored searches are not folded, as the server applies them (why: the device would otherwise find tasks the server does not).
- **Accents go as PostgreSQL's unaccent drops them,** with which 2.8.0 searches: the Latin and Greek letters lose theirs and ё becomes е, while й and the other Cyrillic letters but ё keep their marks, as do other scripts (why: folding more would find tasks the server does not).
- **Text comparison is SQLite's, documented rather than matched** (why: the server leaves it to its database, which no answer names, and matching another database would be wrong on SQLite servers, the default).

### Opening a task

- **One opener serves every task tap and link:** it waits for start-up and the app lock and lets what covers its target go as Back would, so what asks on Back asks first and can drop the opening ([architecture 3](architecture.md#3-inside-the-app)). It **asks before a link switches accounts** (why: anyone can make a link). No link is logged.
- **No App Links or Universal Links** (why: self-hosted domains cannot be verified).
- **No task identifier is shown or spoken anywhere,** the task detail included; deep links, search by `#12`, `12` or `PROJ-12`, `+project` and filters still use identifiers.

### Editing

- **Due date, priority, reminders and labels change in place** in the task detail, through the outbox, offline too; the other fields stay on the edit page.
- **Editing needs** write permission, a project that is not archived and a task row on this device (why: a change for a task without one would be dropped), also while the edit page or the description editor is open: once a sync archives the project or stores a read-only share, the edit page turns Save and the description off under the note the project's list shows, and the editor refuses to save with that note and keeps the text (why: the server would refuse the change, which would end as a sync problem).
- **Copy link and Share work for every task the server knows:** `{web frontend}tasks/{id}`, never `http` for an `https` server, on the plain clipboard (why: it carries no secret, and only members can open it).
- **One reminder per moment,** as the server keeps: the editor never adds an equal one, and a due date that would put two reminders on one moment asks first (why: one would be lost unasked).
- **Dates and reminders set on the device are stored in whole seconds,** as the server keeps them (why: a finer instant reads as moved once the server's copy syncs, and its reminder is withdrawn or ignored).
- **Date rules follow the web:** a day without a time takes `default_due_time` from the web's `frontend_settings`, else the next of 9, 12, 15, 18 and 21 o'clock, and the default relation kind comes from there too; a date shortcut on a day other than today takes `default_due_time` or 9:00, as on the web; a default time today that has passed becomes 23:59 ([QA-8](#quick-add)), and Today is no shortcut from 21:00; repeats over the server's 10 years are refused.
- **Undo after Done** in the detail passes to the screen below or beside it when the detail goes: a sheet closes, or the pane closes or shows another task (why: in a list of open tasks the row has already left). Beside the pane it waits for what the list shows there (why: that may be newer).
- **Reopening a task whose Undo is still up is that Undo,** in a list and in the detail (why: a bare not-done after a Done already sent leaves a repeating task on its next occurrence). An Undo puts back what the server changed with the Done, the column its card was in and, for a repeating task, the dates and reminders it moved and the checklist ticks it cleared, but nothing a queued edit made since (why: what the user set last stands). While the Done has not left the device it changed nothing there, and the Undo only queues a card move again that had given way to it. The ticks go as taps (why: a description changed on the web meanwhile keeps its text).
- **Leaving the New task sheet with a title or description typed asks "Discard the new task?"** on every way out, also before a notification, widget, link or share opens something in the active account; Keep editing keeps the sheet and its text and drops that opening (why: an opening from outside comes unasked, and what was typed would be gone without a word).

### Swipes and selection

- **They follow the common practice of task apps, not a design of the app's own:** a swipe toward the end marks done or not done, with Undo, one toward the start opens the due-date choices; selecting starts by a long press or Select, with the actions in a bottom bar.
- **No delete by swipe** (why: a swipe is easy to make by mistake).
- In a list sorted by hand, a long press held still selects and one followed by a drag moves the row.
- **On Android, Back ends a selection first,** also on the first tab (why: with predictive back, Android closed the app there). On iOS the edge swipe goes back and ends the selection (why: holding Back would turn the swipe off).
- **Each action writes one queued change per task,** with Undo, never through the server's bulk endpoints (why: one refused task fails them all). The Undo of a move also puts each task back into its columns and its places in the lists of its project and those above it (server fact: a change of project drops them all).
- **Reschedule** on the Overdue heading gives every overdue task the user may change a new due date, as the selection's Due date does.

### The trash (Vikunja 2.8.0)

- **The trash needs API v2 and 2.8.0 or newer** (server facts in [research/trash.md](research/trash.md): `/api/v2` routes only, no flag in `/info`, 30 days). The trash page, closed to guests, is online only.
- **Delete confirmations stay, with trash wording,** although the 2.8.0 web dropped the task's; they promise the trash only when the task is surely on the server.
- **Undo is offered only on servers with the trash,** for 10 s, or under a screen reader until it is closed (why: elsewhere a delete cannot be taken back once sent): it takes the delete out of the queue, or restores the task from the trash once the delete was sent, and then queues again the task's files that had not reached the server (why: an Undo that brought the task back without them would lose them unseen); once the Undo is gone, or at the next start, they are dropped.
- **"In the trash"** appears only where the user acts on the trashed thing; elsewhere the text says "no longer exists".
- **A restored project shows at once,** as the maintainer chose, stored from the server's answer and marked to be pulled whole; its tasks and the projects below it come with a sync run in the background (why: waiting for that run would keep the trash busy long after the server answered, on a large project or a slow connection for many seconds).

Limits:
- *Server:* On PostgreSQL or MySQL a text filter can match differently on the device than on the server, as no answer names the server's database.
- *App:* Tasks more than five levels deep are missing from the List view, as on the web.
- *App:* Upcoming uses the phone's zone, which can differ from the account's timezone setting.
- *App:* Search does not write out the symbols and letter forms that unaccent does, such as “ ” as ", – as - or fullwidth letters as plain ones, so the web on a server with it can find a task by them that the device does not.
- *App:* A trash list shows at most 200 pages (10,000 items at the server's default page size), the most recently deleted, and says so below its last row; older items show only once newer ones have left the trash.
- *App:* An Undo knows a task's columns and list places only from what the board or list last downloaded here, and never those in a saved filter's list; without them the task stays where the server put it, and so it does when the server refuses the old place, as the column is gone or full (why: a sync problem over a place the user did not choose now helps nobody), and when the answer to the Done of a task that does not repeat, or to the move, was lost.
- *App:* What is typed in the New task sheet or on the edit page is lost when Android ends the app in the background; only descriptions and comments keep drafts ([The editor](#the-editor), [Comments](#comments)).
- *Not built:* The server's full-text search; searching comments and attachments; selecting on a board, in the timeline or in search.

## Projects

How the code carries this out: [architecture 5.6](architecture.md#56-projects-and-boards).

- **The Projects tab** lists Favorites, All projects (the tree) and Saved filters.
- **Archived projects, and those below an archived one,** are read-only and stay out of pickers, defaults, quick add, the share sheet and the widgets' Add (why for those below: servers before 2.6 let a subproject be unarchived while its parent stays archived).
- **A project opens on the view it was last left in,** per account; a view the route names, as a guest's link does, wins and is not saved.

### The stored permission

- **Each project's permission comes with the sync's project list** (why: no extra request) and is compared on every sync (why: a permission change alone does not move `updated`). While it is unknown, the app offers the change and words the refusal. A guest's is read from the shared project, never from the token's claim.
- **It gates every screen as the server does:** write for editing a project and its tasks, manual order and board moves; admin for Views, Delete, the done and default column and a project's parent, and on the new parent too (why: every server from 2.3.0 asks for admin on both); read for Duplicate. Read-only projects are in no project picker and no `+project`.
- **The Overview, Upcoming and saved filters offer New task, and the launcher its shortcut, only while a project takes new tasks,** for guests and users alike, as the widgets' Add (why: the sheet could only refuse).

### Projects and views

- **Managed online and applied locally at once** (why: temporary project ids would have to flow into tasks, views, columns and the outbox, and deletes and duplicates need the server's answer); offline or refused, nothing changes.
- **View and saved filter edits send only what the user changed** (why: a change made elsewhere since the last sync stays, another admin's or the user's own): a filter only its changed keys, so its search and sort stay, and never the description.
- **The user's default project** cannot be archived or deleted.
- **Delete counts every task it deletes,** subprojects included (why: the web's count of direct children understates a recursive delete).
- **An identifier change rewrites the stored task identifiers** (why: the server changes them without bumping the tasks' `updated`).
- **A view that includes subprojects** (Vikunja 2.9, set on the web): its List, Table and Gantt, its widget and its filter's count also list the tasks of every project below it that is not archived itself, as the server does; never a board (why: the server ignores the setting there). New tasks still go to the project. Edits keep the setting: the app never sends it, merges the filter into the server's on v1 too, and keeps an empty filter rather than none when the text is cleared (why: 2.4 to 2.8 refuse the key in a view's body with 422, and no filter at all drops it).

### Kanban

- **Boards come from per-view snapshots,** downloaded when a board opens (older than 5 min) or on pull, never in the sync (why: a request per view and run, for data needed only while the board is open).
- **Card moves and a new task's column go through the outbox** ([Outbox](#outbox)). A drop into the done bucket marks the task done; a repeating one is only marked done and goes to the default bucket.
- **An empty column's first card gets position 65536** (why: 0 makes the server recalculate the whole view).
- **Columns are managed online** (why: they need server ids, change where queued moves land, and are rare) and move by Move left and Move right, never by drag (why: on a phone that competes with dragging cards). An update always sends title, limit and position (why: the server replaces all three, a missing one becoming 0).
- **A guard keeps tasks from being orphaned** (why: deleting the column tasks fall back to leaves them in no column): before that column is deleted while it holds tasks, the leftmost remaining one becomes the default. Below admin, Delete is off for the leftmost column while it holds tasks and no other is the default (why: the guard needs a new default, which the server refuses below admin), the one place where a write member or guest gets less than on the web.

### Manual order

- **Lists sorted "Manually" are reordered through the outbox,** the position a field of its own in the task update (why: positions bump no `updated`, and their own field avoids the board's column rules).
- **Tasks of subprojects in a list that includes them move like the project's own** (why: from 2.9 the server keeps their position in that view); those of a project below an archived one stay where they are. While the download has none of a subproject's tasks, the list is not reordered (why: their places are made up, and one move would queue a position for each over the server's order).
- **Projects are reordered and nested online;** without admin a project moves only among its siblings.
- **A move to another parent asks first where the server can** ([Servers](#servers)), as the web does: when people who lose access through it own webhooks or created share links in what moves, a question names how many and that the server also deletes their task assignments and subscriptions there, with Delete their webhooks checked (kept ones become the mover's, or are turned off where the mover cannot write after the move; the mover's own go anyway where the mover loses access) and Delete the share links they created unchecked; Cancel changes nothing. Drags, a screen reader's Move into and Move out, and the edit page's parent ask alike (server facts: asked first, the server changes nothing, and it asks only about webhooks and share links, so a move that costs only assignments goes through unasked).
- **No project position below 0.1** (why: below it the server renumbers siblings, before 2.8.0 every one, at the top level every user's): such a move is refused with a message, and the app never moves the first project to make room (why: it would be a second online write). A stored project below 0.1 is lifted to at least 0.1 with its next update.

### Table and Gantt

- **Both read the local list,** offline and without a request.
- **The Table keeps its columns under the web's keys** (why: the web keeps one choice for every table), without a task number column.
- **Gantt is a read-only timeline** ([Identity and scope](#identity-and-scope)); dates change on the edit page. It copies the web's range filter for which tasks show, not the web's drawing mistakes.

### Labels, teams and sharing

- **Labels, Teams and the Trash** open from the Account tab's Organize section, never for guests.
- **Labels are managed online,** created offline too ([Outbox](#outbox)). A v1 change goes on a fresh read (why: another client's color or description survives); only the creator's labels offer Edit and Delete (why: lists carry no permission).
- **Teams are online only and never stored** (why: membership changes bump neither `updated` nor, before 2.9, the ETag), with guards the server lacks: nobody demotes or removes themselves; the only admin of a team with other members makes someone else admin first; Make admin and Make member send the server's toggle only while a fresh read shows the role still differs (why: the server only toggles, so a stale page would demote).
- **A team create that may have reached the server looks for its team** (the outbox's rule, [Sending](#sending)): the user's one team of exactly that name and public flag that a list read just before the request did not hold is taken for it; none or several show the failure. A later create of the same team while the app runs and the account stays signed in looks first: it takes the one it finds, sends when it finds none and shows the failure again when it finds several (why: the server has no idempotency key and allows teams of the same name, and only the read before tells an older team apart, as the server's clock and the device's differ).
- **Sharing is offered** for every project that is not archived, never to guests; Read only by default, link shares for admins only.
- **Lowering a share that gives the user access asks first, and removing it says they lose access too,** their own or that of a team they are in, unless they own the project; afterwards the share page says their access is gone, not the project (why: they may lose the right to undo it).
- **Removing a share, a team member or a team offers the same choice as [a move](#manual-order) where the server takes it** (v2 from 2.9), as the web does: Delete their webhooks checked and Delete the share links they created unchecked. A user who gives up their own access, leaving a team included, is offered only their own share links (server fact: their own webhooks always go). The question names no numbers (server fact: only a move can be asked first). On a v2 server whose version cannot be read there is no choice (why: an older server ignores it without a word and deletes webhooks the user chose to keep).
- **A share's hash shows only** in the link on screen, its QR code, the share sheet and the sensitive clipboard, its password only in its field and the create request; neither is logged, put in a route or stored. Screenshots stay possible there (why: the link is meant to be shared).
- **A link share's password is none or 8 to 72 bytes,** counted in UTF-8 as the server counts, on every server (why: 2.9 refuses any other, older releases answer a longer one with a 500, and one rule needs no version check); opening a shared link takes any password (why: the server checks only new shares).

Limits:
- *App:* Moving a card within its column, a task in a manual list or a project among its siblings takes a drag or a screen reader's actions ([Accessibility](#accessibility)).
- *Server:* An assignee removed by the server's access cleanup after a share or team change, or after a move of a parent project the user cannot see, stays on the device until the daily full resync (why: the removal bumps no `updated`).
- *Server:* A 2.9 server behind a proxy that hides `/api/v2` cannot be asked (v1): a move to another parent deletes the webhooks of people who lose access without a question and keeps their share links; removing a share, a team member or a team offers no choice, and its question lists their webhooks as deleted.
- *App:* After a restart or a sign-out, or with its public flag changed, creating a team whose earlier create was lost and not found makes a second team if the first reached the server (why: teams are never stored, a sign-out leaves nothing of the account, and the lookup matches the flag asked for).
- *Server:* Team recovery can take a team of that name the user made elsewhere meanwhile, and a lost create's team that the server stores only after a later create looked for it is made twice.
- *Not built:* Managing projects, views or columns offline; Kanban views of saved filters; ordering favorites; turning a view's subprojects on or off; changing a view's or saved filter's stored search; backgrounds and webhooks, which stay on the web.

## Quick add

How the code carries this out: [architecture 5.7](architecture.md#57-quick-add).

- **Quick Add Magic keeps the web's grammar** ([research/client-logic.md](research/client-logic.md) §1.2–§1.8): the prefix modes (`vikunja`: `*` label, `+` project, `!` priority, `@` assignee; `todoist`: `@`, `#`, `!`, `+`; `disabled`), quoted items, priorities 0–5, repeats and dates with `at`/`@`. The maintainer chose it with its parser bugs fixed, first QA-1, QA-2, QA-3 and QA-5; the deviations below are marked `QA-n` in the code and tests.
- **The parser** in the pure package `vikunja_logic` re-expresses the web's behavior without its code (why: the web frontend is AGPL, [Identity and scope](#identity-and-scope)); the web's test vectors are ported.
- **English keywords only,** as the maintainer chose (why: the web has none translated, and mixed languages would be ambiguous): a German date word without a parsed date, or a time after a date without `at`, gets a hint under the title, and the help says date words are English.
- **One tokenizer** for the parser, the composer and Add splits prefixed items exactly as the web does (why: highlighting and chips then follow the parser in the edge cases).

### Deviations from the web

- **QA-1 Repeats in months and years.** Web: `every N months` (N ≠ 1), `every year`, `yearly`, `biannually` give no repeat. App: N months is N × 30 days, `every month`/`monthly` the monthly mode, N years, `yearly`, `annually` N × 365 days, `biannually`/`semiannually` 180, `biennially` 730. Why: the user asked for a repeat and silently got none.
- **QA-2 Keywords in any case.** Web before 2.9: `Daily` and `Every Day` repeat hourly. App: as lower case. Why: lines often start with a capital.
- **QA-3 Date keywords end at a word boundary.** Web before 2.9: `todays`, `next weekend` parse as `today`, `next week`. App: they stay text. Why: a word that only starts with a keyword is no date.
- **QA-4 An apostrophe and a letter end no keyword.** Web: `Fix today's build today` gives `Fix 's build`. App: `today's`, `may's` stay text; a closing quote (`today'`) still ends one. Why: the web cuts text out of a word.
- **QA-5 Day and month as whole words.** Web: `12 decorations` is 12 December. App: text; `12 dec` parses. Why: as QA-3.
- **QA-6 Whole words elsewhere.** Web: `in …` matches inside words before 2.8 (`within 2 days`) and needs a space or the end after the unit; phrases and month words are cut out of longer words (`fri frisbee` gives `sbee`); `dec 45` is dropped. App: `in …` needs a space or the line start before it and takes digits, `a`/`an` and one to twelve, repeats eleven and twelve too, Vikunja 2.8.0's phrases; a word boundary ends the unit, so `in 2 days,` is a date, and a weekday or repeat word followed by QA-19's punctuation other than quote marks counts too, so `Call Bob friday.` and `Water plants daily.` set theirs, though only where no other date or repeat was found (`Dinner Fri, Dec 17` is 17 December), while `mon-fri` stays text; an apostrophe keeps it text (`in a day's work`) as on the web; phrases go only as whole words; `dec 45`, amounts over 100000 and `in …` dates past the year 9999 stay text. Why: typed text must not be eaten.
- **QA-7 The default time, not the clock time of now.** Web: weekday and ordinal dates without a `default_due_time` keep the clock time of typing, and a date shortcut takes `default_due_time` or 9:00, Today too. App: a date without a time takes `default_due_time` (two-digit `HH:MM`, as the web reads it), else the next of 9, 12, 15, 18, 21 o'clock, also for a dateless repeat; `tonight` is 21:00, and an hour from 1 to 11 without am or pm with it is in the evening (`tonight at 8` is 20:00); `at …` wins; `in N …` still adds to now, in whole seconds; the Today shortcut takes this time too, the other shortcuts `default_due_time` or 9:00, as on the web. Why: a time taken from the moment of typing is arbitrary, and 9:00 today has passed for most of the day.
- **QA-8 A passed default time on today becomes 23:59**. Web: keeps the passed time, so the task is overdue at once. App: 23:59 of today, in quick add, the pickers' date-only pick, the Today shortcut (also in Reschedule), a canceled clock and Upcoming's preset day, each dated when the choice is made or the task added, not when its sheet or dialog opened; a typed or picked time stays, other days keep the default time, and a shortcut passes on only a time the task came with or one picked on the clock, so 23:59 does not move to another day. Why: a task set for today should not start overdue.
- **QA-9 Calendar dates.** Web: today's date moves to next year, absolute dates without a `default_due_time` get 00:00, `Release 1.2` is 1 February. App: today's date is today, absolute dates take the default time, and a number after `v`, `version`, `release`, `build`, `update`, `patch`, `rc`, `beta` or `alpha` without a year is no date, also with a final dot (`Release 2.`). Why: such numbers are common in titles.
- **QA-10 An ordinal joins only the month beside it.** Web: takes a month word from anywhere and keeps passed dates. App: `5th may`, `may 5th`, today or ahead, else next year. Why: a past due date is never meant.
- **QA-11 A day the month never has is no date.** Web: `apr 31` rolls over to 1 May. App: no date; `29 February` without a year is the next leap year's. Why: a typo must not move the task to another day.
- **QA-12 `next <weekday>` on that weekday.** Web: today. App: quick add goes a week ahead, a bare weekday that is today is today; the date shortcuts' day interval keeps the web's rule. Why: "next Monday" said on a Monday means the coming one.
- **QA-13 German short dates**. Web: its `D.M` pattern takes no final dot, so `17.12.` is no date. App: `17.12.` and `17.12.2026.` are dates; a lone `am` right before one goes with it, unless it is a time's suffix (`at 9 am 17.12.`); Kapitel, Abschnitt, Seite, Folie, Teil and Nr. join QA-9's words, so `Kapitel 3.2` stays text. Why: German users write dates so, while keywords stay English.
- **QA-14 A time is a clock time.** Web: `Meet at 221B Baker street` gives `Meet1B Baker street` at 22:00. App: after `at`/`@` the number must end there and be 0–23, or 1–12 with am/pm, with two-digit minutes; else it stays text, and a later valid time still counts. Why: the web eats text and invents a time.
- **QA-15 An unmatched `+project` stays in the title.** Web: drops it and silently uses another project. App: it stays; archived and read-only projects are not matched. Why: a typo must not file the task elsewhere unseen.
- **QA-16 Whole tokens.** Web: a doubled prefix leaves one behind (`**bike`), and before 2.9 removing `*bug` cuts into `*bugfix`. App: labels, projects and priorities leave the title only as whole tokens with every repeated prefix. Why: as QA-4.
- **QA-17 A priority is a whole number from 0 to 5.** Web: `parseInt`, so `!2fa` is 2. App: `!2fa` is none, `!03` is 3. Why: `!2fa` is text.
- **QA-18 Lines that are only magic never get labels created.** Web: a multi-line add creates them. App: none. Why: such a line keeps its raw title, so its labels are text.
- **QA-19 No space before punctuation**. Web: `Call back tomorrow.` gives `Call back .`. App: a date or time removed before `.,;:!?…)]}"”»` takes the spaces before it (`Call back.`), and a date or repeat that starts the line takes the punctuation and spaces after it (`Mon: standup` gives `standup`); typed spaces stay. Why: the title reads as typed.
- **QA-20 A date before tokens at the line's end**. Web: a day number (`5th`, `17.`) or a numeric date counts only at the very end of the line, so `Arzt 17.12. @anna` and, before 2.9, `Pay rent 5th *bills` get no date. App: where the web's rule finds no date, labels, projects, priorities, assignees and typed spaces after a day number, and assignees and typed spaces after a numeric date, count as the end, and assignees between a date and its `at` time or month are passed over, in both prefix modes; an unmatched `+project` left in the title (QA-15) still keeps the date as text. Why: the user typed a date and silently got none.
- **QA-21 A repeat over the server's 10 years stays text.** Web: `every 4000 days` goes to the server, which refuses the task (code 4029). App: a repeat over 3650 days, the repeat editor's limit, with QA-1's months of 30 days and years of 365 (`every 11 years`, `every 122 months`, any amount over 100000), stays in the title and sets no repeat, while the line's other parts still count. As the line's repeat phrase it ends the search, so a later phrase and one before punctuation (QA-6) stay text too; one before punctuation is looked for only where no phrase ends at a space or the line's end, so in `every 11 years. Water daily` the `daily` counts. A hint under the title names the first such repeat of all the lines and why, unless the first line has one of the date hints under English keywords only, which goes first. Why: the app adds through the outbox, where the refusal would come later as a sync problem.

The rest follows the web: a magic-only line keeps its raw title; a text quoted whole is literal; assignees stay in the title until resolved; a dateless repeat is due today; default reminders need a due date; a numeric date range (`31.12.2026 - 01.01.2027`) stays in the title and gives no date.

### Planning and adding

- **Planning needs no request** and feeds both preview and Add. Without a date or `!n` in the line, the sheet's date and priority apply; the sheet sets a priority in every mode.
- **Each line becomes a create** with its label and assignee update behind it, through the outbox in input order ([Outbox](#outbox)); indented lines become subtasks by the web's rules, in the parent's project. Titles and reminders keep the limits of [Vikunja 2.8.0](#vikunja-280); lines not created after a failure stay in the composer.
- **Names are looked up on the server,** resolved ones too (why: a known person may lack access to the project). A search the server did not answer keeps the plan, asked once per Add; any other refusal, a codeless 403 included, is the server's answer ([architecture 5.7](architecture.md#57-quick-add) lists what counts as no answer).
- **Missing labels are created once** across all lines, offline too, the server's label of that title ignoring case taken first; one that cannot be (over 250 code points, or a guest's) stays at the end of the title.
- **The project:** the matched `+project`, the screen's, `default_project_id`, the one titled Inbox, the tree's first, each only among projects the user may add to. Mode, default reminders and default project come from `GET /user`, an odd or missing field taking the web's default.

### The composer

- **The New task sheet's title field** highlights by color and weight, never color alone, shows what the text sets as removable chips, and suggests labels, writable projects and people, ignoring case and accents; a tap writes a token that reads back as exactly that label or project.
- **A `?` help button** unless the mode is `disabled`, and no `* + @ !` prefix toolbar.
- **Pasted lines** become several tasks without their common indent and list markers.

Limits:
- *App:* A label not created stays at the end of the title, not where typed (why: labels are created at Add, after the title was worked out).
- *App:* A label whose title holds a space before the label prefix, or both kinds of quote together with a space or a leading quote, cannot be written as a token, so it is not suggested; the sheet's label picker still takes it.
- *App:* A name resolved later, or a quoted label or project, can still leave a space before punctuation, as on the web.
- *App:* The range rule follows the web's example, not its code (an em dash and `to` are no range); a dotted date mid-title without `at` after it (`Am 17.12. Zahnarzt`) is no date, as the web's boundary rule stays apart from QA-20.
- *App:* While the first line shows a date hint, a repeat over the server's 10 years in any line gets no hint and only stays unhighlighted in its title, so Add can create that task without a repeat unnoticed.
- *App:* A repeat over the server's 10 years before punctuation stays in its title without a hint where a later repeat of its line ends at a space or the line's end and counts instead (`every 11 years. Water daily`).

## Descriptions, comments, attachments

The server stores the HTML of descriptions, comments and titles unsanitized, so the app is the only defense: it treats the server's rich text and files as hostile input.

How the code carries this out: [architecture 5.4](architecture.md#54-online-only-areas), [5.5](architecture.md#55-images), [5.8](architecture.md#58-attachments-and-shares) and [7](architecture.md#7-description-editor).

### Rich text

- **The app has its own parser and a native renderer** (why: the HTML widget packages applied inline styles, loaded images without the token or made `javascript:` links tappable): only the web editor's schema and allowed links come out, and reading uses no WebView.
- **Parsing and drawing have budgets:** work budgets for parsing (why: package:html, pinned in [Stack and structure](#stack-and-structure), has paths whose time grows with the square of the input, tens of seconds for under 1 MB); at most 5,000 elements and 100,000 characters drawn per text (why: a text is drawn all at once, and tens of thousands of short paragraphs, well within the parsing budgets, froze the task sheet). A text past a budget is cut and ends in `…`; the plain text behind search, the inbox, notifications and the edit pages is never cut.
- **A link that may mislead asks before it opens:** its text begins with a web address on another host, holds a bidirectional control character, or has user info (why: a text that reads like one address could open another). Other schemes go through the external opener's allowlist.
- **Images** above 25 MB or 40 megapixels are refused before decoding, SVG is never decoded, and an external image only opens in the browser on a tap.
- **Attachment images load by themselves at most 10 per text, 3 at a time across the app** (why: anyone who can write in the project can name any number of the server's files, each fetched with the user's session), the others on a tap. Without a server preview, the original loads by itself only as an image of at most 8 MiB that the task's attachment list names (why: an original can be 25 MB); a file the list names as no image is never asked for.

### The editor

- **TipTap in a WebView edits; native widgets render** (why: descriptions are HTML written by the web's TipTap, and Markdown editing would be lossy and is impossible on v1 servers).
- **The app bundles the web's TipTap packages itself** with its own configuration (why: the web frontend's code is AGPL, which the MIT-licensed app cannot take in); the web's outputs come out byte for byte, as 2.9 writes them (a fixed `rel` on links, no default `colspan` and `rowspan`), and `tool/build_editor.sh --check` fails in CI on any difference.
- **The page is locked down** (why: the JavaScript channel has no origin or frame check, [threat model](threat-model.md) R30): its content security policy allows no network, so no token reaches it; every navigation is refused; messages carry a per-load token both ways.
- **Attachment images reach the editor as `data:` URLs** (why: the page has no session and no network), at most 16 MiB per page load.
- **Save is explicit** (why: it fits the app's edit pages and avoids writes while typing offline).
- **Drafts** are written while the user types and at once when the app goes to the background (why: when the WebView's renderer goes, Android ends the whole app), kept per account and description, out of backups, and discarded at sign-out. "Restore unsaved changes?" takes only Discard or Restore (why: a tap beside it or Back would discard a draft the user never saw).
- **No silent overwrite** (why: a tick on the phone must not erase a paragraph written on the web): a queued description change is checked against the server's text first; if that text changed, queued checklist ticks alone are applied to it again, and an edit becomes a sync problem with Compare versions, Keep my version and Use the web version.
- **Checklist items are ticked in place,** one at a time, through the outbox, offline too.
- **`@` suggests people only in a task's description and in comments,** as on the web (why: the server notifies no other mention, and the web's project info drops it); a mention already stored elsewhere stays.

### Comments

- **Comments are written online, and the composer's draft is kept** (why: the server orders the thread and gives each comment its id, and a kept draft loses nothing).
- **The app sends the web's HTML byte for byte.** A reply's quote is rebuilt from what the editor schema keeps (why: a quoted comment's hostile markup is not posted again).
- **Reactions are not synced** (why: they never bump `updated`).
- **The unread dot clears only once the server took the mark.**

### Attachments

- **Uploads go through the outbox's own lane** ([Outbox](#outbox)), at most 50 MiB or the server's `max_file_size` per file, and give up sooner than other changes (why: each try sends the whole file again, often over mobile data).
- **Photo and video locations are removed before queueing** on iOS and Android, also from pictures picked as files and, on Android, from files shared to the app; iOS takes IPTC's location structures out whole, their place names with them.
- **"Upload with location?"**: a file whose location could not be removed goes up only when the user chooses Upload; Skip, the default, deletes the copy.
- **Downloads** send the token only to the account's own server; a file is handed on only at the attachment's listed size, when it has one, and resumed only after a check (why: a captive portal's or a proxy's page in the file's place would otherwise be opened, shared or saved under the attachment's name).
- **Share to Vikunja on Android** uses a pass-through activity of the app's own (why: the share plugins use names the sending app chooses and read `file://` paths) and reads only another app's `content://` files, refusing one whose provider cannot be looked up (why: that provider could be the app's own). When the user picks the app in the share sheet of its own Share, it says to use Save to device instead (why: the refusal would otherwise look like nothing happened). A sending app gets time limits, and Cancel or removing the row ends a copy at once (why: any app can share to the app, and a provider that never answers would hold every later share). iOS: [Identity and scope](#identity-and-scope).
- **The Android Files picker shows while it describes and copies the picked files** ("Preparing files…" under a task's attachments, "Preparing the image…" in the description editor, each with Cancel) and calls each provider on a thread of its own, with the share target's limits on describing and on a copy where nothing arrives, but none on opening a file (why: a file kept online may download for minutes before it opens, and a provider that never answers would hold every later pick).
- **Open on Android goes by the type of the file's name,** not the server's, and a web page, XML or SVG file is offered for saving or sharing instead of opening; attachment names show as the file on the device is named, without control and direction characters (why: the server types an upload by its content, which the uploader controls, and a browser would run such a file; a right-to-left override can make `x.html` read as a PDF).

### Offline

- **The task details last read are stored** and shown when a read fails for a reason that may pass (why: a boarding pass behind an airport's login portal still shows); offline, the sheet says "Offline — showing saved data".
- **Images are kept on disk** per account, at most 100 MB, out of backups.

Limits:
- *App:* A document past a budget shows only its beginning, and its later checklist items cannot be ticked.
- *Server:* Before 2.7.1, an image a server cannot preview, such as WebP or HEIC, still comes whole in place of its preview, up to 25 MB, within the 10 per text.
- *Server:* On v2 a web change that lands between the check and the write is still overwritten; the server offers no preconditions.
- *App:* A misleading link whose text does not read like an address opens on a tap ([threat model](threat-model.md) R31).
- *Server:* Attachment lists are not synced (why: before 2.7.1 an upload does not bump `updated`).
- *App:* Location removal misses some places, such as place names (on iOS those outside IPTC's location structures), maker notes, a video's GPS track, and what follows the start of a JPEG's scan, further images among it; videos picked as files keep their location. On iOS the location of a raw photo, a TIFF or a Photoshop file is found but not removed, so the app asks; a JPEG segment or PNG chunk whose location Image I/O does not show goes whole, without changing the others, and the app asks where one cannot be read.
- *Platform:* An Android share or picker provider that never answers keeps its thread until its process ends; while all four of the picker's calls are held so, a picked file fails at once.
- *Not built:* Image paste, Markdown paste, collaborative editing, images and attachments in comments.

## Notifications and widgets

How the code carries this out: [architecture 6.1](architecture.md#61-local-notifications), [6.2](architecture.md#62-background-sync-and-the-inbox) and [6.4](architecture.md#64-home-screen-widgets).

### Which tasks notify

- **Only undone tasks notify,** at each reminder's time and, with a due date, at the exact due time; a reminder at the due instant rings once, as "Due now". A due date back from a snooze says "Overdue" (why: it would otherwise claim the task is due now). On Android an on-time or late due-date notification shows the task's due time as its time (why: a late one would otherwise claim the task is due now), a snoozed one the time it comes back (why: an old time stops a returning snooze from showing as a heads-up). A late one keeps "Due now" (why: a text that changed at the instant would show a deferred alarm early).
- **On Vikunja 2.8.0 and later, the tasks the user follows notify,** reminders and due dates alike, so unfollowing a task silences it on the phone too (why: the server reminds only a task's subscribers); on older servers and for link-share guests the tasks the user created or is assigned to. Tasks seen only through shares get none.
- **The gate is the server version alone,** development builds included (why: the server routes reminders whatever API the app speaks); server behavior in [research/subscriptions.md](research/subscriptions.md).
- **The follow state costs no extra request:** a project's comes with the project lists, a task's only with its own read (server fact), so syncs never overwrite it. An opt-out never notifies (server fact: it holds through assignments and moves).
- **An unfollow is recorded before its read-back** (why: a failed read-back must not keep the task ringing); a follow waits for its read-back (why: its 412 may mean the follow comes through a parent).

### Local scheduling

- **Notifications are scheduled on the device** (why: the server pushes nothing, and its own reminders reach a phone only by a poll, after the fact), by one scheduler per signed-in account from the local database and the account's Reminders and Due dates switches.
- **A rolling window of each account's soonest entries,** shared evenly among the signed-in accounts (why: an even share needs nothing shared across isolates): 60 on iOS (why: iOS holds at most 64 pending and drops the rest, whatever the account), 480 on Android, at most 100 each (why: once the app holds 500 alarms Android refuses every new one, even a replacement under its id, so every account's schedules and the widget's redraw alarm would fail; more than 100 gains nothing). Of the snoozed entries beyond the window, the first is scheduled at once, in the room each share keeps for it (why: it then rings even when no run refills the window in time), and the later ones stay in the table, parked, until the window reaches them (why: the row is all that remembers a snooze).
- **A changed entry is scheduled again under its id, never canceled first** (why: on Android a cancel also takes what the tray shows); the tray loses what is done, gone or past.
- **After a force stop the whole window is scheduled again** (why: a force stop drops the alarms but not the plugin's pending list), verified on Android 16 only, so [releasing.md](releasing.md#cutting-a-release) checks it before every release. Instants up to 3 h past stay in the plan and are never scheduled anew (why: Android defers inexact alarms by up to an hour, and a fired one must not show twice).
- **Exact alarms are asked for at the onboarding** with the notification permission; without them Android falls back to inexact alarms, up to an hour late, which the app says. Never `USE_EXACT_ALARM` (why: Play reserves it for alarm, timer and calendar apps).
- **A muted Reminders channel counts as off in the app** while the scheduler keeps scheduling (why: turning it on then works at once).
- **Sign-out cancels every notification of the account** before its database goes, also those only the OS lists as pending (why: another isolate's snooze is recorded only in the database). Session reminders are [Sessions](#sessions)'s, hidden texts and the lock's effects [Security and privacy](#security-and-privacy)'s.
- **A background run, notification action or widget worker stops for an account the app has removed:** it cancels everything the account holds, as sign-out does, and each start cancels what the OS still holds pending or shows for an account the registry does not know (why: a sign-out's message reaches at most a background run's next step, never a step under way, a notification action or the widget worker, so their schedules can land after the app's wipe). A registry that cannot be read removes nothing (why: it must never silence an account still signed in).

### Actions

- **Snooze is local only** (why: a server change would move the task for everyone, and the web has no snooze): 10 minutes, 1 hour, or Tomorrow at the user's default due time, else 9:00. Android shows Done, 1 hour and Tomorrow, as it shows at most three actions; iOS all four.
- **A task the user may not change** (its project read-only or archived, also through a parent) gets only the snoozes, as its widget row gets no Done: on Android 1 hour and Tomorrow, with no 10 minutes in Done's place, on iOS all three (why: the server refuses that Done, and the phone would show the task done with a sync problem until the change is discarded). A permission or archive change plans the entries again, an unknown permission keeps Done ([Projects](#projects)), and a Done tapped on a notification shown before such a change is ignored.
- **Done and Snooze work while the app is not running,** each exactly once. Done runs in a background isolate through the outbox without a token refresh (why: a lost refresh race ends the session) and withdraws the task's notifications at once (why: iOS may suspend the isolate). On Android a WorkManager worker holds the process until the action is through, at most 60 s (why: the plugin's receiver returns before the action runs, and Android freezes or kills an idle process within seconds), expedited only from Android 12 (why: below it expedited work runs as a foreground service with a notification of its own).
- **A Done or Snooze for an occurrence the task has passed is ignored** (why: a repeating task moves on with each Done, so a second Done would skip the next occurrence).
- **A tap opens the task after the lock,** in the payload's account; a silent account switch needs the install's link key ([Security and privacy](#security-and-privacy)).

### Activity

- **Server notifications are pulled per account:** the active account's on start, resume and every 5 min in front, the other accounts' on start and at most every 5 min in front, resumes included (why: the background job is skipped while the app is in front, and each pull costs every other server a request), every account's in each background run. An account's first pull stores everything as handled (why: a sign-in never floods the shade).
- **Comments, assignments, mentions and similar news show** while the Activity switch is on, 10 per account in the tray (why: Android drops posts beyond 50 per app); never `task.reminder` (why: the local one fired on time), nor the active account's while the app is in front.
- **Only the inbox's Mark all read goes out as one "mark all read" request,** and only while nothing unread arrived since the user chose it (why: the server marks every notification read, older ones the phone does not keep included); every other mark goes out on its own, even one that leaves nothing unread on the phone.

### Home-screen widgets

- **The app writes, the widgets only draw:** one versioned snapshot per shown list, at most 30 rows plus a count, valid until midnight at the latest. Nothing native talks to the server or holds a token (why: access tokens live 600 s, and an extension must never refresh). Dart formats every text; due labels are never relative (why: they would go stale between updates).
- **A task joining an Overdue or Upcoming list shows with the app closed:** on Android the widget worker writes the list again; on iOS the snapshot already carries the tasks that join before midnight (why: iOS draws a snapshot past its end as stale until a background run or the app writes it, and nothing writes it at a join while the app is closed).
- **Every sync, background runs included, downloads the open tasks of the saved filters on placed widgets that only the server can evaluate** (why: a widget would show what the filter's page last downloaded, and nothing before it was opened): mostly one more request per filter, none for the one the Overview shows too. A failed download keeps the last one; a widget whose filter was never downloaded says so instead of "No open tasks", except in the sizes with only a count, which show 0. A project's widget needs none of this (server fact: `bucket_id` in a List view's filter matches only that view's own buckets, and a list has none).
- **Done is exactly once** (why: a repeating task must never move twice): a tap is acknowledged only once its Done is queued, and a tap whose task is done or has moved on queues nothing.
- **No widget link writes** (why: any app, and on iOS any web page, can open the app scheme); links switch accounts without asking only with the install's key.
- **The widget kinds never change after the first release** (why: a placed widget refers to its kind, so a rename removes it); `app/test/app/widget_kinds_test.dart` checks both sides.
- **Android (Glance):** Done is a button ([Accessibility](#accessibility)); the configure activity opens in the app's own task (why: no second Flutter engine on the same databases); `androidx.work` at 2.11.2 or later (why: below it R8 strips Glance's RemoteViews translator). Old widgets: [The previous app](#the-previous-app).
- **iOS (WidgetKit):** an App Intent requiring authentication writes one file per tap into the App Group, with no network, keychain or database, and removes the task's notifications; the app imports taps before the reconcile at its start, on a return from the background and after a permission change (why: the scheduler would schedule their reminders again).
- **No widgets below iOS 17,** as the maintainer chose (why: the extension needs iOS 17, so no Vikunja widget appears there): the app shows no Home screen section and no switch for task titles in widgets and writes no widget files, and the App Store descriptions say "iOS 17 or later".

Limits:
- *Platform:* While the app is closed only background runs refill the window, and a reminder due during a force stop is lost unless due less than 3 h before the next start.
- *Server:* A follow change made on the web reaches the phone only with the next read of the task; until then it may ring once more or stay silent.
- *App:* Reminders that a background run, notification action or widget worker schedules for an account removed at that moment stay, and can ring, until the app's next start when the OS ends that isolate before it looks at the registry again.
- *Platform:* iOS widgets refresh with the app closed only through background runs; until then a time-zone change leaves their times and day words in the old zone (why: the extension only draws the texts the app wrote).
- *Platform:* From a restart until the first unlock, iOS widgets cannot read the app's files, which stay protected until then (why: unprotected, the tasks could be read from a device not unlocked since its restart); a Tasks widget says "Open Vikunja to load your tasks", never "Account removed", a Quick add widget set to an account or a project only opens the app, and both look again every 15 minutes.
- *App:* An iOS widget's Done reaches the server only at the app's next start, resume, background run or notification action (why: the extension holds no token).
- *Platform:* On Android a notification action's hold begins only once its Dart code runs, and a worker past its expedited quota may start late; a process ended before then loses a Done or Snooze not yet written, its notification already gone.
- *App:* The widget host can act as the app through Glance's list template and sees the link key ([R17](threat-model.md#7-residual-and-accepted-risks)); accepted. A fixed list with "+N more" or an own list behind a checking trampoline would close it.
- *Not built:* A daily overdue digest.

## Security and privacy

How the code carries this out: [architecture 8](architecture.md#8-cross-cutting).

- The threat model is [threat-model.md](threat-model.md); its residual and accepted risks ([§7](threat-model.md#7-residual-and-accepted-risks)) are the list of known gaps, and its rules for a diagnostics log ([§10](threat-model.md#10-rules-for-the-diagnostics-log)) bind [Diagnostics](#diagnostics).

### The app lock

- **A gate over the UI, not encryption:** data at rest stays as [Sessions](#sessions) and [Sync](#sync) store it, so nothing without a UI waits for the lock (the OAuth callback, notification actions, the widget worker, background runs).
- **Device settings,** the same for every account and kept at sign-out: the app lock (off), lock after (Immediately, 1 minute by default, 5 or 15 minutes, 1 hour), Block screenshots, notification content, task titles in widgets.
- **Fail closed:** unreadable settings take their most private values for that launch, without writing back (why: the user may have chosen any of them).
- **Unlock by biometrics or the device credential** (why: the screen lock stays a way in when biometrics lock out). It locks at every cold start and after the chosen time out of sight, by the wall clock or a clock that counts sleep and cannot be set, whichever passes first; a time it cannot be sure of counts as passed (why: a clock set back to just after the hide would otherwise open the app without a prompt). Without a device screen lock it turns itself off, saying so (why: removing the screen lock already needs the credential, and failing closed would leave only a reinstall).
- **Bounded excursions:** the app's own round trips (pickers, the share sheet, the browser sign-in) do not relock within the lock's time, never over 10 minutes, 30 s with "Immediately" (why: otherwise every round trip would end in a lock).
- **A cover, never a redirect** (why: a redirect would replace the pages below and lose unsaved edits); links and taps wait for the unlock.

### Screens and notifications

- **Block screenshots** is Android only, a switch of its own not tied to the lock. **On iOS screenshots stay possible;** one-time secrets hide while the screen is recorded or mirrored and when the app leaves the foreground, and show if that channel fails (why: a token shown only once must not be lost).
- **With the lock on, the app switcher shows no content** and the app is covered whenever it goes out of sight (why: back under a translucent sheet left in its task, Android draws a frame before the lock is checked).
- **Notification content:** show everything (default), hide on the lock screen (Android posts as `secret`, why: `private` still shows the title), or never show task titles; a change that shows less withdraws what is delivered. The session notices of user accounts ignore it ([threat model](threat-model.md) R12); a guest's notice of its ended access follows it (why: it names the shared project) and, while still shown, is posted again in the new form.
- **Background runs, the widget worker and notification actions read the privacy settings anew** for every reminder run, widget build and activity notification (why: nothing tells them of a change made in the app).
- **No Done on Android while the lock is on,** only Snooze (why: the notification plugin cannot ask for the unlock per action, so Done would run from the secure lock screen); on iOS Done asks for the unlock. Turning the lock on withdraws the notifications showing.
- **A new API token is shown once,** only on the page that created it, never stored, logged or put in a route; leaving without copying asks once. One-time secrets and copied share links go through the sensitive clipboard (on iOS local only, expiring after 120 s).

### Data on the device

- **No backups or device transfers:** on Android `allowBackup="false"` plus extraction rules excluding every domain (why: from Android 12 `allowBackup="false"` stops only cloud backup, and on some devices not a device transfer); on iOS the accounts folder (databases, queued uploads, drafts) and the App Group's `widgets/` folder, marked again at every UI start (why: a restore or a move can clear the mark).
- **Secrets live only in the Keychain or the Keystore,** with no keychain access group; headless containers (extensions, widgets, notification actions) never refresh user tokens.
- **A file shared to another app** (Android) goes at the sign-out or removal of any account, whichever it came from (why: the receiving app may still read it after the share sheet closes, and the share plugin keeps only the last share's copy until the next share). iOS shares the downloaded file itself, which goes with the downloads.
- **A sign-out leaves nothing that names the account** but its widgets' "Account removed" (`app/test/security/account_wipe_test.dart`).

### Errors and logs

- **Error hooks in all four entry points,** installed before anything else the app runs there, and an error listener on every database isolate the app starts, in every build (why: Flutter's default handler and the engine print error details unredacted, in release builds too).
- **Redaction** covers tokens, e-mail addresses, invite and share tokens, URL fragments and the widget-link key. No log call interpolates a secret, content, a link or a person; Kotlin logs failure types only, Swift nothing.

### Other apps

- **The widget-link key** is in every widget link (why: any app, and on iOS any web page, can send one, so a link alone must not switch accounts). Without it a task link asks before it switches, and other links act only in the active account.
- **Notification taps carry the key too** (why: any Android app can send `MainActivity` a made-up tap); without it a tap never switches accounts or marks anything read.
- **Only app-scheme links become routes;** anything else the platform pushes is dropped (why: the exported `MainActivity` pushes the data of any intent that reaches it as a route).
- **No replay after a restore:** a start from Recents or after Android ended the process does not act on the launch intent's notification tap, shortcut, link or share again (why: the plugins would read it again and switch accounts or open the sheet once more); a relaunch for a configuration change does (why: Dart may not have read the tap yet).
- **One UI engine (R33):** a second `MainActivity`, started in another app's task or added in the app's own task over the running one, never runs Dart; it hands its intent to the app's own task and finishes (why: else another app gets a second engine on the same data). **Rejected:** `singleTask` (why: it would clear the sign-in's Custom Tab).
- **Launch extras:** the window is always opaque, and a hand-over starts Flutter without the caller's extras (why: Flutter reads its launch configuration, unchecked, from extras any app can set, and a bad one ends the app's process or makes the window translucent).
- **CI checks** hold the release manifest's exported components, permissions, required features and backup rules to an allowlist, scan every lockfile with OSV, also weekly, accepting an advisory only with a reason and an expiry, and verify every file Gradle fetches.

Limits:
- *App:* iOS backups still hold the preferences: the registry, connection metadata, privacy settings, the widget-link key (R21 to R23).
- *Platform:* Restored to the same device from an encrypted backup, the this-device-only Keychain items return too (R21).
- *App:* Links without the key still act in the active account.
- *App:* A caller that adds `MULTIPLE_TASK` or `NEW_DOCUMENT`, or finishes its own activity first, still gets a second engine (R33).
- *Platform:* On Android, Snooze still runs from the lock screen, as the notification plugin cannot ask for the unlock per action.
- *App:* On iOS, Snooze runs from the lock screen without the unlock.
- *Not built:* Per-account privacy settings; a PIN of the app's own.
- *App:* A database isolate's uncaught error reaches only the isolate that started it, by its stack without the error's type, and is lost once that isolate has ended (R24).
- *Platform:* In a notification action's engine, the plugin's own code before it first calls the app stays outside the error hooks (R24).
- *Platform:* Plugins' prints and native logs stay outside the error hooks (R24).
- *Platform:* Native code no lockfile describes (SQLite, the Flutter engine, Cronet) is seen by no scan and followed by hand (R26).
- *Platform:* The widget host's mutable intent (R17), in [Notifications and widgets](#notifications-and-widgets).

## Diagnostics

Problems reach the developer only through the user: no SDK that sends data apart from Sentry's for opt-in crash reports (why: the privacy manifests and store declarations stay simple), and release builds log nothing to the console.

How the code carries this out: [architecture 8](architecture.md#8-cross-cutting).

### Support details

- **Support details** come from the About page's row, also signed out and for guests: built when tapped, shown first, kept only while the page is open, sent only through the share sheet (why no Copy button: the share sheet offers Copy on both platforms).
- **One exception:** the release error screen's "Copy support details" copies them, servers hidden, without the preview (why: the copy is deliberate, the text redacted, and it works when the router itself failed, where a button to the page would not).
- **They hold** the app's state and per account the server's version and features, the last syncs, the queue's counts and failure kinds, and the last session end, also after a new sign-in (why: it answers why the account was signed out), with [Sessions](#sessions)' record of the end but never its token fingerprints; then the diagnostics log of the last 7 days. They are English in every app language (why: reports compare).
- **Never in them:** tokens, hashes, passwords, failure messages, names, e-mail addresses, ids of accounts, users, shares and projects, titles, payloads, user settings. Servers read `<server-N>` and accounts `<account-N>` unless "Show server addresses" is on, which is off at every opening.

### The diagnostics log

- **WARNING and up,** in every build and every part of the app, redacted when made: one line of at most 300 characters, an error by its type only, a stack by the app's own frames only. Kept in the cache folder (why: backups and device transfers leave it out), at most 200 records and 64 KB per isolate, for 7 days; no export of its own ([Identity and scope](#identity-and-scope)).

### Crash reports

- **Opt-in crash reports through Vikunja's Sentry,** in the old app's existing project, the new app's told apart by their release, `io.vikunja.app@<version>+<build>`. The project's settings (IP addresses not stored, scrubbers, spike protection or a rate limit, retention) and its region are the Vikunja project's.
- **The DSN** is the repository variable `VIKUNJA_APP_SENTRY_DSN` of go-vikunja/app, not a secret or an environment's variable (why: the build job has no environment, and every build carries the DSN anyway). Without it the feature is absent: no question, no switch, no SDK start. Both release scripts refuse anything but an https DSN on `sentry.io` or a subdomain, without printing it (why: the network security config covers only `sentry.io`).
- **Consent:** off by default, asked once after the first successful sign-in, and a switch under "App lock and privacy"; turning it off takes effect at once and deletes the unsent reports. A device setting kept at sign-out; unreadable counts as declined. "No thanks" and "Allow" look alike, neither is the default, and the question promises no more than the scrubbers remove.
- **Scope:** crashes and the app's redacted error log, SEVERE records as reports and WARNING records as breadcrumbs. The old app's "Enable Sentry" is not carried over.
- **A report holds** the error, how it was caught, up to 50 of the app's warnings before it, the release, the device model and the system, Dart and Flutter versions. **Never:** any id of user, account, device or installation, requests, server names and addresses, IP addresses, file paths, tokens, tasks, titles, names, e-mail addresses, the device's name, state and settings, screenshots, sessions, traces or Sentry's automatic breadcrumbs.
- **Scrubbed on the device, by allowlists:** contexts and integrations are allowlists, so what a new SDK version adds stays off until looked at; exception texts stay only for known types without data; frames lose the folder names picked per install (why: they would link one install's reports). Dropped: a report whose scrubbing fails, a repeat within 10 minutes, and any report past an isolate run's 20th.
- **On Android the app starts Sentry's native SDK itself** (why: every collecting option is then the app's, and the scrubber is in place before an earlier run's ANR goes out) and reports no exit from before the user allowed reports (why: Sentry would otherwise report the latest ANR in the history, the old app's included, from before the consent).
- **`sentry.io` over https on system CAs only** (why: a CA a user or device policy installed for a server must not read the reports), and no Sentry component or setting in the manifest; a CI check enforces both.
- **iOS native reports are off** (why: sentry-cocoa builds them with its installation id and unscrubbed texts); only Dart's errors go.
- **Background isolates re-read the choice** before every report (why: a notification action's engine lives as long as the process).

Limits:
- *App:* Texts are scrubbed by patterns, so what no rule recognizes can pass (the threat model's [R43](threat-model.md#7-residual-and-accepted-risks)).
- *App:* Android's NDK reports keep system libraries' load addresses, which can link reports of one boot.
- *Platform:* The DSN is public, so anyone can send events, and Sentry sees the sender's IP address; only the project's settings (a rate limit, spike protection, not storing IP addresses) limit that.
- *App:* iOS sends no native crash report.
- *Platform:* Background isolates send through `dart:io`, which ignores Android's network security config.
- *Not built:* Mapping and symbol uploads, which would need a Sentry auth token as a secret of the environment `release`; Java frames of classes R8 renamed arrive obfuscated, native frames without symbols.

## Look and layout

How the code carries this out: [architecture 3](architecture.md#3-inside-the-app).

### Design and color

- **The maintainer's mockups** set the look in spirit; the app stays a typical Flutter app on material_ui and cupertino_ui. Not copied: a Teams tab; an inline Quick Add field and a project grid on the Overview; checkboxes on Kanban cards; the detail as a full page; the task identifier ([Tasks](#tasks)); a project's color dot; the new-task sheet's row of reminder, repeat and attachment buttons. Kept although the mockups lack it: the favorite star on rows.
- **Brand colors by default:** a tonal scheme from the Vikunja web's blue `#1973FF`, for app and widgets, also on installs that never touched the switch (why: the wallpaper's palette left Vikunja's blue only in the logo). "Use system colors" (Android 12 and later, where a palette exists) is an opt-in that replaces the whole scheme; iOS always uses the brand scheme.
- **Urgent and Do now** take a fixed orange, shifted to 3:1 for the flag and 4.5:1 for the name (4.5:1 and 7:1 under high contrast), widgets included, while red stays for overdue; every other component reads scheme roles (why: Urgent looked overdue, and a role harmonized to the blue primary turns red again).
- **Legible colors:** folders, task color dots, Gantt bars and the widgets' folders keep the stored hue and chroma, their lightness (Oklch) shifted to 3:1 against their surface (why: dark colors vanished in dark mode, pale ones in light); the stored value and the pickers keep the color as set.
- **Color rows offer the Okabe–Ito palette** without black (why: a black label or folder disappears in the dark theme), after "No color"; a color set elsewhere shows as chosen and stays choosable until the page is left.
- **Every project is a folder** in its color wherever it appears, the native widgets included; a color dot is only ever a task's own color.
- **One task row serves every list,** and new screens build on the shared widgets. Lists sit in section cards, except a project's List and Table views, whose rows run flat and full width between dividers (why: more rows on screen for long project lists).

### Device settings and the shell

- **The theme is a setting of this device:** Light, Dark or System (the default), for every account and guest, offline too (why: the app's look is chosen on the device, independent of the web). The account's `color_schema` is never read or written, so the web's choice survives.
- **The web's display settings apply only once set** (why: the web's defaults `relative` and `24h` would change the app for everyone who never opened them); until then the device's formats apply. A week start of 0 keeps the locale's (why: the server cannot tell 0 from never set).
- **Default project and view titles** (`Inbox`, `My Open Tasks`, the four default views) are translated for display only; storage and matching keep the server's.
- **Shell:** on Android a navigation rail from 600 dp; on iOS the bottom tab bar at every width, the iPad included. Re-selecting a tab pops to its root, an account switch resets the tabs, Back ends on the first tab.
- **The shell's offline banner** follows the active account's sync runs: offline after one fails with a network failure, online after one gets through (why: no connectivity plugin can tell whether the server is reachable; the last sync can). While the active account's session has ended, the session strip takes its place ([Sessions](#sessions)).

### Large screens

- **Widths are capped only on windows** at least 480 dp high and at least 840 dp wide or 900 dp high, so never on phones (why: every large phone in landscape is at least 840 dp wide but under 480 dp high): lists to 840 dp; forms, the description and comment editors, sheets, settings pages and snackbars to 640 dp (why for snackbars: they fit every band without a wrapper per page); dialogs to 560 dp, except Flutter's date and time pickers, which need more.
- **Centred single-purpose pages keep a 480 dp column on every window,** as the maintainer chose: Connect and Add account, the first sync, notification setup and the app lock, an exception to the caps (why: a centred column of one purpose reads best narrow on any window).
- **No golden images:** layouts are checked by geometry in widget tests (why: CI renders on Linux, development on macOS).
- **The task pane beside the list** on windows at least 840 × 480 dp, not in tabletop posture, for tasks opened in a tab other than Account; elsewhere the sheet. One pane per tab, at most 10 tasks deep, 40 % of the content within 360–480 dp.
- **No predictive back preview on Android for pages inside a tab** (why: the detector took swipes for routes in covered navigators and popped the wrong page on Android 14 and later).
- **The project tree beside the project:** in the Projects tab from 1,120 dp beside the rail (every iPad in landscape), tree, project and task pane side by side. The window sets the gate, not the content (why: the content changes with the rail's labels, so it would flip with language and text size); no tree for guests (why: it would hold only the open project).

### Screens

- **The new-task sheet:** headline, title, Quick Add preview, project, then due date and priority as two chip rows that scroll sideways, both in view above the keyboard on a 360 × 740 phone; its date and priority are fallbacks in every mode that a line's own date or `!n` overrides. More options expands the sheet in place; nothing, new labels included, is created before Add. Its bottom clears the system bars, and the keyboard while it shows.
- **The pin "Keep open after adding"** empties title and description after an add (why a mode: Enter adds, so only a mode lets the keyboard add task after task). Leaving with text typed asks first ([Tasks](#tasks)).
- **The edit page** takes the sheet's form, with one priority row starting at Unset so a priority can be cleared.
- **The task detail header** shows the project chip with its parents, on a line of their own when they do not fit beside the buttons. The chip keeps one line and fades out what does not fit; screen readers read the whole name.
- **The task sheet's header stays at its top** while the content scrolls, as in the pane, unless it would take more than half the list's height, as in landscape with the keyboard up (why: Edit, More and Close stay in reach while reading comments).
- **Under the task detail's title** the state word shows only for a done task, one not synced yet and one the user may not change, which has no done button; the reaction row shows once the task has a reaction, and until then Add reaction is in the More menu (why: "Open" repeated the done button, and with a lone reaction button it pushed the due date and the other fields down on a phone).
- **The Account tab's order:** banners and header; Account settings, Organize, Accounts; Sync; Home screen, Notifications, Privacy, Appearance; Server; Sign out; the About row above the version line.
- **Appearance** holds Theme, "Use system colors" and App language, with "On this device" at the end of its header like Home screen, Notifications and Privacy (why: the same mark as the other sections kept on the device, once per section instead of under every row).
- **"Show saved filters"** in the Projects tab's menu is on by default, per account, not offered to guests.
- **Selecting on the Overview** is by long press alone, with no header menu ([Tasks](#tasks)).

Limits:
- *Platform:* Below Android 12 and on iOS the native launch screen follows the system's dark mode, not the app's theme, until the first frame, as neither lets an app choose it while it runs; on Android 12 and later only [the first start after the update](#the-first-start-after-the-update) does, before the app has handed the system its theme, and the first start after a device restart that came before the system saved that theme, which it holds in memory until it saves its package settings for some other change.
- *App:* The account's `language` and `timezone` are not used for display; the device's are.
- *App:* Windows 600–839 dp wide and 480–899 dp high (split screens in portrait) get no caps.
- *App:* Pages over the shell cover the rail or the tab bar and get no pane.
- *App:* On iOS the New task sheet is a Material bottom sheet under the Cupertino sheets it opens (why: its swipe guard, which brings it back up and asks before a swipe down drops what was typed, drives the bottom sheet's animation controller).
- *Not built:* An option to hide the project tree.

## Accessibility

How the code carries this out: [architecture 3](architecture.md#3-inside-the-app) and [9](architecture.md#9-tests).

- **WCAG 2.2 AA is the internal yardstick,** with the deviations below and no public conformance claim.
- **Headings:** screen and sheet titles are level 1, section headers level 2; every `header: true` names its `headingLevel`.
- **One announcer makes every announcement** (why: Android's engine reports no announce support, so there a live region above every sheet and dialog speaks).
- **High-contrast themes** apply whenever the platform reports high contrast.
- **Reduce Motion** is read from the platform when needed (why: `MediaQueryData` does not carry it).
- **Text size has no global clamp.** iOS text up to 3.12× (AX5) works on the six core screens: the Overview, a project list, the task sheet, the edit page, the New task sheet and the Account tab. Navigation labels stop at 1.15× on Android (why: the bold selected label must fit in German at 200 % text) and at 1.3× on iOS and the rail; past that, a long press shows the label at full size, like UIKit's large content viewer.
- **Overdue is not shown by color alone:** an error icon replaces the calendar, and the row says "Overdue".
- **Refresh buttons** sit in the session, API token and CalDAV lists (why: many screen-reader and switch users cannot pull to refresh).
- **Toggles keep their names** and say their state (why: a name that changes with the state sounds like two controls).
- **A button that shows or hides something is named by what a tap does,** such as "Hide subtasks of …" or "Show password", where a switch or chip keeps its name; one that shows or hides rows or options also says expanded or collapsed, which Android 16 and later read (why: iOS reads no expanded state, so a fixed name would not tell VoiceOver users what a tap does).
- **Targets are 48 dp:** chips take the standard density (why: the compact density shrinks a chip's tap target); the Tasks widget's Done is a 48 dp button named after its task (why: Glance's own checkbox is 32 dp and has no name).
- **Single-pointer ways** exist to move a card to another column, move a column, change a project's parent or a task's project, and frame the avatar's crop (zoom and arrow buttons beside dragging and pinching).
- **On iOS a date with a time is picked on date wheels, then on a time wheel,** Cancel at the time keeping the day ([QA-8](#quick-add)) (why: one wheel of days with their times never shows the year and moves one day per VoiceOver swipe).

### Deviations from WCAG 2.2 AA

- **1.4.4 Resize Text:** below 200 % for the navigation labels, the inbox badge, the offline banner, the session strip and Upcoming's date column (1.3×), Upcoming's day strip and the Gantt header (1.5×), and Flutter's app bar title (1.34×). Avatar initials, reaction emoji and inline pills do not scale. The task sheet's project chip keeps one line and fades out a name that does not fit. The selection bar's labels and the section headers' titles shrink only as far as their longest word needs to fit their button or line, so that no word breaks inside.
- **2.5.7 Dragging Movements:** moving a card within its column, a task in a manually sorted list or a project among its siblings takes a drag or a screen reader's actions.
- **1.4.11 Non-text Contrast:** the light brand scheme's amber highlight is about 1.82:1; it only supplements the star's outline and the priority's name.
- **1.4.3 on iOS alerts:** Apple's system colors measure 2.86 to 4.40:1; under Increase Contrast the insecure-connection alerts' confirm buttons, "Connect" and "Use http://", stay at 4.23:1.
- **Platform target sizes:** the Material date picker's day cells are 43.4 × 48 dp on a 360 dp phone, and Cupertino's segmented control is 28 pt.
- **Read-only selectable text,** such as the server's message, has no minimum target size: 2.5.8's inline exception, as its line height sets its size and selecting is a text function.
- **Two headings are also buttons:** the Account tab's heading, the signed-in account, opens its settings, and the task sheet's title opens the edit page where the task can be changed.
- **A sheet's barrier and drag handle** both read "Dismiss" and both close the sheet, so the name keeps one purpose (3.2.4); only Android tells them apart.
- **2.3.3 (beyond AA):** under iOS Reduce Motion, page and sheet transitions still slide.
- **Flutter's `LicensePage`** marks its titles as level-0 headers.
- **On Android,** a new field error with a helper text may be spoken twice.
- **Dynamic color schemes** are not checked for contrast.

### The guards

- **The route sweep** (`app/test/a11y/`, run in CI) is the guard: every route needs a scenario, and every dialog, sheet, menu, picker and page route an overlay scenario or an exemption with its reason. No check is relaxed without a reason in the test and an entry among the deviations above.
- **What a scroll edge or a pinned header cuts, or a floating button covers,** the sweep checks at the next scroll stop, which shows it whole; text a floating button still covers at the end of its list is checked there (why: the checks measure the whole box, and the covered part shows something else). It is no deviation, as nothing goes unchecked.
- **An emulator scan of the release build replaces the Accessibility Scanner,** on a device too (why: the Scanner needs a Google sign-in).
- **The manual TalkBack, Switch Access and VoiceOver pass** ([accessibility checklist](accessibility-checklist.md)) needs a person on a device (why: TalkBack ignores the input an agent sends over adb).

Limits:
- *App:* The sweep sees only what its scenarios show.
- *App:* Nothing checks the contrast of the home-screen widgets, which the sweep does not render.

## Languages

How the code carries this out: [architecture 8](architecture.md#8-cross-cutting).

- **US English is the base,** as on the Vikunja web: `app_en.arb` is the template, and the ARB descriptions and store texts follow it; keys, identifiers, comments, logs and test names keep British spelling (why: renaming keys touches hundreds of call sites for nothing a user sees). Every string is in `app_en.arb`, and every message with a placeholder or plural has a description (why: it is the translators' only context on Crowdin).
- **Every language comes through Vikunja's Crowdin project, German included,** so pull requests change only the English and German may lag on `main` (why: Crowdin's export writes whole files and would overwrite German changed in a pull request). The one exception, which the maintainer chose: a pull request that removes or renames an English text, or changes its placeholders, also deletes it from every other language file, as Crowdin's next export would (why: the translation checks fail on a key or placeholder English lacks, and English stands in until the export).
- **A release needs German complete;** both release scripts refuse otherwise. Only a patch release may go without it, while the repository variable `VIKUNJA_APP_ALLOW_INCOMPLETE_GERMAN` equals its tag (why: a value naming the tag cannot carry over to the next release), never an `x.y.0` or its betas.
- **Which languages ship:** English, German and any other once 50 % of the app's file is translated and approved, as on Vikunja's web; only those in `shipped_locales.dart` show. The maintainer chose that **the Crowdin pull request ships a language itself** (`tool/l10n_ship.py`), for a maintainer to review with its translations (why: a language should not wait for someone to notice the share). A language that falls below 50 % stays, and the Android release build only warns (why: English grows, so a share falls without anyone touching it). Swiss German comes only as `app_gsw.arb`, through a language mapping in the Crowdin project, and the sync leaves it out until then (why: its custom code may be `de`, which would overwrite German); Norwegian as `nb`, what Norwegian devices report, not Crowdin's `no`.
- **No web texts are copied,** error texts are our own words, and pre-translation from the web's translations needs the Vikunja project's agreement (why: the web is under the AGPL, the app under the MIT License).
- **Terms:** [glossary.md](glossary.md) for both languages. German says du and follows Vikunja's German translation instructions: "Account", never „Konto“; „Anmeldename“, never „Benutzername“; „Gerät“, never „Handy“, store texts and native strings included. The app is "Vikunja" where it names itself on the device (launcher, notifications, widgets), "the app" where the sentence also names a server, syncing, the license or data handling, and "Vikunja app {version}" before a version (why: there "Vikunja" reads as the server, "Vikunja 1.0.0" as a server version).
- **Texts change only when inconsistent, wrong, unclear or misspelled,** never for taste; the support details stay English in every language, so reports compare.
- **Plurals:** every English plural has a `one{…}` branch that shows its number, never `=1{…}` (why: some languages use the one form for 21 or 31, French for 0, and translators copy the English).
- **The generated l10n code is not in git** (why: Crowdin's pull requests change only ARB files and would fail a check for stale generated code).

### Crowdin

- **The sync is the workflow `crowdin.yaml`,** nightly and by hand on `main` of go-vikunja/app, not Crowdin's GitHub integration (why: that authorizes through a person's OAuth, reaching all their repositories, and needs admin on the repository). Its token is a secret of the environment `crowdin`, which deploys from `main` only, with no repository or organization copy, which a first job checks before each sync (why: any workflow on any branch can read such a copy). Only approved translations come down, in one build per run of every language but Swiss German (why: Crowdin hands back its last build while nothing changed there, so a second build for German alone came back as the next run's export of every language; Swiss German would export as `app_de.arb` without the project's mapping).
- **The translations arrive as one pull request** from the branch `crowdin`, whose checks run once a maintainer approves them (why: GitHub starts no checks of a pull request opened with `GITHUB_TOKEN`).
- **One source for every release line:** `/app/app_en.arb` in the project's folder `app`, without a version branch, beside the old app's root file `/app_en.arb`, so the old translations do not carry over; a hotfix of an older line takes the keys it needs from `main` ([a hotfix](releasing.md#a-hotfix)).

### On the device

- **The locale is resolved over the shipped languages only,** so the system's texts match the UI, in the region of the device's first locale of that language, which sets dates, numbers, the first weekday and date input. The clock follows the device's 24-hour switch while the account sets no time format (why: the switch already follows the region unless the user set it).
- **The app's own Material delegate** adds the region's formats to the language's texts (why: Flutter's regional classes would mix British spelling, de_CH's all-caps buttons and English into the app).
- **A language change needs no restart:** the UI, notifications, widgets and the lock prompt follow it.
- **The App language row opens the system's page** (why: the system setting stays the one source of truth), hidden on Android 12 and older; the account's language setting never changes the app's.
- **Server errors:** an unmapped code shows a localized sentence with the server's detail (why: for an unknown code the detail is the only clue).

Limits:
- *Platform:* Crowdin leaves the translations of a changed English text unapproved and its export drops them, so after every English change a maintainer re-approves or retranslates its German on Crowdin, or the next Crowdin pull request lacks it and a release refuses.
- *App:* An untranslated message shows in English, so a language at 50 % is half English.
- *App:* The native strings (the Android widgets', iOS's) are English and German only, outside Crowdin; other languages show them in English.
- *App:* Only the Android release build warns about a shipped language below 50 %.
- *App:* Right-to-left languages do not ship: the layout has had no right-to-left pass.
- *Platform:* Esperanto does not ship: Material has no texts for it.

## The previous app

On Android the app ships as an update of the old official app ([Identity and scope](#identity-and-scope)), so its first start finds the old app's data in the same sandbox. iOS has nothing to take over; the old app was never in the App Store.

How the code carries this out: [architecture 4.4](architecture.md#44-the-previous-app) and [9](architecture.md#9-tests).

### The first start after the update

- **It takes over** the server, the session, the theme, "Use system colors" and the language, clears the old app's leftovers and keeps its placed widgets; the note "This is the new Vikunja app" says so, once; with the session kept, the first-sync screen keeps it after the sync until Continue, as the maintainer chose (why: a short first sync would otherwise take it away before it can be read). It runs before anything reads the account registry (why: that read runs the first-start wipe of secure storage, which would delete the old entries, [Sessions](#sessions)), never reads the old access token and keeps only a record without secrets (servers, number of placed widgets).
- **The session is tried once,** and only for an HTTPS server address the old app explicitly stored, a discovered token endpoint of the same origin and a server at or above the support floor, so neither a recent server nor a cross-origin discovery result ever receives the legacy token. The refresh goes without a client id, which the server's refresh grant does not check, so the old app's token is accepted; the session stays only once `GET /user` returns the token's user. The token lives only in memory, never logged or stored, and any failure, an offline start included, uses up the try (why: a second one would need the token in secure storage, a secret living longer).
- **Connect waits for the try:** the splash stays until the try has started or is given up, also after a slow account read and through a read that keeps timing out, whose Retry still starts the try first (why: the token is spent once sent, and a sign-in begun on Connect first would race it).
- **At most 30 s, with Cancel** on Connect's progress line as the one control (why: the steps' own timeouts add up to about 110 s); either ends it as the failed one try, the address filled in. Once the server has confirmed the account, the session is kept, also at a Cancel or the limit (why: only local storage is written from then on, and undoing it would register and remove the account).
- **The prefill:** Connect, not Add account, fills in the old server address, else the server the old app used last (why: it deleted the address on sign-out but kept its recent servers), and offers up to 5 other recent servers as "Your servers".
- **Theme, colors, language:** the old light or dark becomes the device's theme before the first frame. "Use system colors" is on only when the old value was `true` and could be read (why: the old default was off, so its users saw the brand blue). The old language becomes the per-app language on Android 13 and later when it is shipped and the app has none yet, even when it equals the device's (why: the old override pinned it too). The old "Enable Sentry" is not carried over; the app asks anew ([Diagnostics](#diagnostics)).

### Cleared and kept

- **Cleared on the first start of every install,** fresh ones included (why: idempotent and cheap, so a job or reminder the detection missed cannot survive): the old app's reminders and notifications, background works, channels, widget data, its widget provider while no widget uses it, Sentry's unsent reports and installation id, and every secure-storage entry.
- **Kept:** placed old widgets, through a receiver under the old class name `io.vikunja.app.widget.AppWidgetReciever` (spelling kept), asking to be set up rather than showing Today (why: that could change what an old widget showed), the old choice not mapped, and its component disabled once no widget uses it (why: some launchers would list "Tasks" twice); the launcher component `io.vikunja.app/.MainActivity`, so placed icons survive; and `vikunja_notification_logo` as an alias of `ic_notification`, kept from resource shrinking (why: old reminders name that icon, and a name that resolves to nothing would crash the notification plugin's receiver).
- **Nothing runs at the moment of the update** (why: a receiver of the app's own would race the notification plugin's, which re-arms the old reminders). The old Quick Settings tile is not replaced; the system drops it.

### The update and smoke tests

- **`tool/e2e/update_test.sh`** (over the old app's last build, from `cdbc6e3`) **and `tool/e2e/smoke_test.sh`** (a fresh install) run by hand, only on the project's emulators `Vikunja_Screens` and `Vikunja_Tablet`, never in CI (why: they need an emulator and the maintainer's sign-in, and any other emulator, also one that took over the serial, must get nothing); see the [developer guide](development.md#update-and-smoke-tests-on-an-emulator) and [threat model 8.2](threat-model.md#82-manual-on-the-android-emulator). The maintainer does every sign-in: nothing prints a password or token, and the recording stops before a browser or Connect takes input.

Limits:
- *Platform:* The notification plugin re-arms the old reminders at the update, so one can fire before the first start, with a Done that does nothing.
- *Platform:* Builds from before February 2026 wrote with flutter_secure_storage 9, which version 11 cannot decrypt: their users get the note without a prefill.
- *App:* Builds of March 2026 stored a refresh cookie: their users get the prefill and the note, but no try.
- *Platform:* On Android 14 and later the update leaves exact alarms off; only the usual setup step asks ([Notifications and widgets](#notifications-and-widgets)).
- *App:* The kept account has no confirmed sign-in host, so a later "Sign in again" on another host asks once.
- *App:* An install whose first wipe failed (a broken Keystore) and whose user then saved connection settings counts as an update; the effect is the note.
- *App:* The session is given up when the first start's account read fails for good with an error other than a timeout, or when the try has not started within 5 s of the read; the splash shows no Retry for that wait.

## Releases

The checklist is [releasing.md](releasing.md), the beta's runbook [beta.md](beta.md).

How the code carries this out: [architecture 8](architecture.md#8-cross-cutting).

### Channels and versions

- **Each store gets the tag's build apart,** Android's in `publish`, iOS's in `publish-ios` (why: one store's failure does not hold the other).
- **Builds come only from `v*` tags** (why: the old app uploaded every push to `main` to Play). A beta, `x.y.z-beta.N`, goes to Play's open testing track, a public TestFlight link and a GitHub prerelease, its testers on their own server or `try.vikunja.io`; a final release goes to production as a staged rollout at `VIKUNJA_APP_PLAY_ROLLOUT` (0.1 when unset). Play's closed test of 12 testers for 14 days does not apply (why: only a new personal account needs it, and `io.vikunja.app` is in production).
- **Google Play, plus a signed APK** on GitHub Releases and dl.vikunja.io, universal and per ABI, all with one version code so a device can move between them. A hand-installed APK gets no updates by itself, as the README and help page say; no third-party updater is named.
- **Version and build number come from the tag;** no product flavors, as one application id serves Play and the APK.
- **What's new** is a file per version code and listing language, at most 500 characters; production refuses without the en-US one (why: the staged rollout starts at once, and it is where an old-app user learns what changed).
- **`minSdk = 24` and `targetSdk = 36` stay literals** a test checks (why: a Flutter update must change neither unnoticed: raising `minSdk` drops the Android 7.0 that the README, the help page and the beta's invitations promise, which change with it, and API 37's local network permission needs a Play declaration from 2027-08-25).

### CI and the release workflow

- **GitHub Actions is the only CI,** its logic in `tool/ci/` scripts that run the same locally; every download is pinned by SHA-256, Flutter included, and Gradle's verification metadata pins every Android dependency.
- **Only go-vikunja/app publishes:** a real release needs a tag of that repository, and the workflow "Store listing" its `main`, each checked by its numeric id (why: another repository renamed to that name does not pass); any other release run, a local one or one in another repository included, is a dry run without secrets, so the workflows can be tried in a test repository.
- **Keys only at the end:** build jobs make their files without any key, `build-ios` its archive signed ad hoc; only `publish` and `publish-ios` sign for the stores and publish, after the whole CI, `ios` included, which runs on `xcode-27`, the Xcode of the iOS releases (why: a tag that does not build for iOS cannot reach TestFlight either). The contract matrix's run on the tag is read before the approval ([Servers](#servers)).
- **Every release waits for a reviewer** of the environment `release`, the betas included: two of Vikunja's maintainers, either of whom may approve, their own tag's too ("Prevent self-review" off); an administrator may bypass it, which is accepted (why: an administrator can change the environment's rules anyway). It deploys from `v*` tags only and holds the ten release credentials, the Apple Distribution certificate, its password and the App Store Connect API key among them, with no repository or organization copy (why: any workflow on any branch can read such a copy, without the reviewers).
- **The repository's settings:** the maintainer holds the role Maintain, not admin; the environments `release`, `crowdin` and `store-listing` hold their secrets; Actions may open pull requests (for Crowdin); "main protect" requires a pull request, one approval and the six checks; and no tag ruleset restricts who pushes a `v*` tag (why: a release run publishes only after a reviewer of the environment `release` approves it, so anyone with write access starting one publishes nothing; a tag ruleset stays optional).
- **A required check split into jobs is a gate:** the job `checks` needs the static checks, the app's tests in shards and the packages' tests, runs `always()` and fails unless each succeeded (why: GitHub counts a skipped required check as passed, and a job whose needs failed is skipped). The shards split the app's test files, not their tests (why: `--total-shards` compiles and starts every file in every shard).
- **Hardened workflows,** as a test checks: least permissions, GitHub's own actions pinned by commit SHA, runner labels never `-latest`. Dependabot updates only the actions, with a 7-day cooldown, and a weekly workflow fails while Flutter or `cronet-bundled` is newer than its pin (why not a bot's pull request: raising either needs new checksums, notices and verification metadata); another, of its own, fails while Docker Hub has a newer Vikunja release than the contract tests' image (why: per-push CI runs the latest release, [Servers](#servers); of its own, as its failure lasts until the contract tests pass against the new release and would otherwise hide a newer Flutter or Cronet).

### Signing and publishing

- **Vikunja's upload key signs the bundle and, without a separate APK key, the APK** (why: installs of the old app's APKs keep updating); the secrets keep the old app's names, so the maintainers need no new ones. No distributed Android build is signed by Gradle or on a laptop.
- **Android uses the upload key from the release environment.** The signing job verifies each artifact against the keystore used to sign it. Only a separate APK key and the Apple Distribution certificate require fingerprints in `tool/ci/release_certificates.txt`. The APK key must be RSA so a rerun can reproduce the published APK.
- **The build refuses** unless the source link at the tag is public, German is complete ([Languages](#languages)) and every vikunja.io page the app and listings link opens signed out (why: Play's Data safety, account deletion and the App Store's support URL need them live).
- **Play first** (the strictest check of bundle and key), through a standard-library uploader (why: no third-party code sees Vikunja's service account key), then dl.vikunja.io, then the GitHub release with `SHA256SUMS` and the desugar_jdk_libs source. A newer `cronet-bundled` is looked for before each release ([Connections](#connections)).

### iOS

- **The workflow "Release" uploads to TestFlight** (why: as on Android, each store build comes from the tag on GitHub Actions after a reviewer's approval). `publish-ios` signs `build-ios`'s archive with the Apple Distribution certificate and the two App Store profiles in a keychain of its own, checks the signed app and uploads it with the App Store Connect API key. `ios_release.sh` refuses unless HEAD is the clean tag and German is complete. A run by hand on a Mac, signed automatically for the team, still uploads.
- **Only Apple's tools and the repository's scripts run beside the iOS keys** (why: as on Android, no third-party build code meets them).
- **Privacy manifests:** the app's and the widget extension's declare no tracking and no collected data (why: apart from the crash reports, data leaves the device only for the user's server); `Sentry.framework`'s own declares crash and diagnostic data, not linked and not for tracking, and the privacy label adds Crash Data and Other Diagnostic Data ([Diagnostics](#diagnostics)). Every binary is checked against its required-reason declarations (why: a refused build uses up its build number).
- **`ITSAppUsesNonExemptEncryption` is false** (why: only standard, exempt encryption: HTTPS, TLS with pinning, PKCE).
- **iOS uses the system SQLite** (why: the bundled build imports `statfs`, which no Apple reason fits), so the app's SQL may need nothing newer than iOS 15's SQLite 3.36 ([the minimum](#accounts-and-sign-in)).
- **No Time Sensitive notifications;** the Accessibility Nutrition Labels claim a feature only once a device pass confirmed it.

### Stores and pages

- **The name is "Vikunja"** in both stores, never "unofficial"; the texts say that the app has no server of its own (why: Vikunja, the publisher, also runs `try.vikunja.io` and Vikunja Cloud) and that Vikunja sends no push notifications. Listings are US English and German, outside Crowdin; Play's short description stays the old listing's, the App Store subtitle is the app's own. [store-listing.md](store-listing.md) has every console answer.
- **The Play listing goes up from `main` only,** its texts, screenshots, icon and feature graphic, through the workflow "Store listing", started by hand, and the standard-library `tool/ci/play_listing.py`, which sends only what differs and never cancels changes in review (why: the listing on `main` is the reviewed one; an unchanged run sends nothing for review; a release in review must not be cancelled). Its service account is its own, with only "Manage store presence" for `io.vikunja.app`, its key a secret of the environment `store-listing`, limited to `main` (why: that key cannot publish a build, and the release key stays in `release`). The App Store listing goes up the same way, through the same workflow and the standard-library `tool/ci/asc_listing.py`: the texts, the copyright and the screenshots, into the version that can still be edited, with only the promotional text going to the version on the App Store (why: both listings come from the reviewed files, and copying the texts and screenshots of two languages and three sizes by hand drifts from them). Its key is an App Store Connect team key of its own with the role App Manager, the least that may manage screenshots, in the same environment without reviewers; the release's Developer key stays in `release` (why: a listing change is reviewed in its pull request, Apple reviews it with the submission, and the script never submits or releases a version, which binds the script but not the key, a risk the threat model keeps). The category, age rating, App Privacy, pricing and App Review information stay by hand, as they change rarely and are answered in forms.
- **Reviewers use the public demo** with its shared account, else a review server seeded by `tool/seed_demo_data.py`.
- **The App Store offers the app on iPhone and iPad only,** not on Apple silicon Macs or Apple Vision Pro, until a pass there (why: the capture cover of secrets, the app-switcher cover, the background sync, the widgets and the biometric prompt were never tried on either, and App Store Connect offers an iPhone and iPad app on both unless turned off).
- **Play's Data safety is answered cautiously** (why: Play counts every transmission off the device as collection, even to the user's own server), as the union of the old app's answers and the app's own (why: Play judges the form over every version it distributes): no location; encrypted in transit "No" (why: `http` can be allowed after consent, and "Yes" must always hold).
- **Screenshots come from dedicated emulators or simulators.** The workflow "Generate store screenshots" uses local demo data and opens a pull request for visual review. Only the PR job can write to the repository. For manual shots such as widgets, the maintainer signs in. Agents never type credentials.
- **The app's pages are on vikunja.io,** published by Vikunja's maintainers, in English (why: one address serves every language), and never move once in the stores: `/privacy/#mobile-app`, `/help/mobile` (support and account deletion), `/imprint/`, `/security/`. The release scripts, and between releases the weekly workflow "Website pages", check only that each page the app and the store listings link answers 200 (`/security/` is not among them); the maintainer chose that a release may skip that check while the repository variable `VIKUNJA_APP_SKIP_WEBSITE_CHECK` is `true` (why: a hotfix must not wait for a website that is down), with a warning on the run, so a forgotten switch shows. The weekly check ignores that switch (why: it publishes nothing, and a page that is gone must show even while releases skip their check) and is a workflow of its own (why: a page that is down, as before the pages are first published, would otherwise keep "Upstream versions" failing and hide a newer Flutter or Cronet).
- **Contacts name no person:** `hello@vikunja.io`, and `security@vikunja.io` for private security reports. The About page's first row, "Help and bug reports", opens the help page.
- **A public beta needs the threat model's sign-off,** as a final release does (why: the beta is public; [threat model §9](threat-model.md#9-review-cadence)).

Limits:
- *App:* The release scripts do not support signature rotation, the only way to move the APK's installs off a leaked key.
- *App:* `publish-ios` trusts the content of `build-ios`'s archive, as `publish` trusts the unsigned Android files; its zip form it does not, so the archive is unpacked only as checked, into a folder apart from the keys.
- *Platform:* `security` takes the temporary keychain's and the .p12's passwords only as arguments, which other processes of the runner's user can read.
- *App:* A re-run of `publish-ios` after its upload fails: the job skips no build already uploaded, and App Store Connect takes each build number once.
- *App:* No test runs Xcode's export of the ad hoc archive; if it dropped the App Group, the check of the signed IPA would stop the upload. Whether the export narrows the profile's keychain group `TEAM.*` to the bundle's own application identifier is unknown, so the check allows that list alone, the bundle's default group anyway.
- *App:* No test runs the app's SQL on iOS 15's SQLite 3.36: the database tests use the SQLite that sqlite3's build hook bundles (3.53), so a query that needs a newer one passes CI and fails only on iOS 15, which [the iOS device test](beta.md#the-ios-device-test) checks by hand only if an iOS 15 device is at hand.
- *Platform:* Whether Play's installs and the APK update each other is unknown.
- *Platform:* With Actions allowed to open pull requests, an approval by `github-actions[bot]` may meet "main protect"'s required approval ([threat model](threat-model.md) R40).
- *App:* A vikunja.io page that stops answering 200 breaks the stores' links unnoticed until the weekly workflow "Website pages" next runs, up to a week later, or until the next release checks it once GitHub has turned that schedule off after 60 days without activity in the public repository.
- *App:* A section of a vikunja.io page that loses its anchor (`#mobile-app`, `#delete-your-account`) still answers 200, so neither check sees it; it shows only when the pages are opened by hand before the next release.
- *Server:* The public demo is reset at irregular intervals.
- *Platform:* From April 2027 Google wants a sign-in restored on a new device, which would reverse keeping tokens on the device ([Sessions](#sessions)).
