# Roadmap

Steps 1 to 46, 47a to 47i and 48a to 48p are built, except the ones listed below: the release itself (37d); 19 is built but still in review until the iOS device test. The [decision log](decisions.md) holds the decisions that still apply, by topic. This page lists only what is left. The full plan, with every step, how the steps were reviewed, the milestones and the dated notes on each change, stays in git: `git show c57bfe1c:docs/roadmap.md`.

## Before 1.0.0

| # | Step | Goal | Size | Status |
|---|---|---|---|---|
| 19 | Home-screen widgets: iOS | WidgetKit parity, mark done with the app terminated: a plain Swift extension draws the same snapshots, and a Done writes a file in the App Group that the app sends through the outbox at its next run, without a token in the extension ([Notifications and widgets](decisions.md#notifications-and-widgets)) | L | **in review** (checked in the simulator: the setup form and the project picker, small, medium and large widgets with real data and "+N more", Done on a widget row with the app ended sent at the next start, the Overdue widget taking in a task at its due time, a project widget removed and placed again getting fresh tasks, a row tap opening the task; the Lock Screen and StandBy, Done asking for the unlock, VoiceOver and two accounts wait for the device test) |
| 37d | Beta and 1.0.0 | The repository published in go-vikunja/app ([Identity and scope](decisions.md#identity-and-scope)); the Play app created with its signing; the Apple account set up for TestFlight and the iOS device test on the maintainer's iPhone or iPad, with what the simulator could not show ([Releases](decisions.md#releases)); the beta on Play (since step 38f on the open testing track; the closed test of a new personal developer account does not apply, [Releases](decisions.md#releases)) and the TestFlight beta, released as `1.0.0-beta.N`; the threat model signed off by the maintainer; the name and logo checked with the Vikunja maintainers; the fixes from the beta; then `v1.0.0` on Google Play, in the App Store and as a GitHub release ([Releases](decisions.md#releases)). Before the first release, a re-run of a failed release job shows whether a re-run reads a repository variable changed meanwhile and asks for the approval again, as the runbook's recovery for Play's "cannot be sent for review" assumes; the runbook and `tool/ci/play_upload.py`'s hints are corrected if not. | M | **in progress** (the first part, [Releases](decisions.md#releases): the app id `io.vikunja.app`, the About page's help row, the beta's runbook in [beta.md](beta.md); then the maintainer publishes the project, creates the keys and the store records and tags `v1.0.0-beta.1`; the app is released in Vikunja's Play listing, Android and iOS reaching 1.0.0 separately) |

### Left to the maintainer

- **The previous app's session try:** confirm that a Cancel or the 30 s limit after the server has confirmed the account ends the try with the session kept, as built ([The previous app](decisions.md#the-previous-app)).
- **The rollout:** the stages, abort thresholds and hotfix steps in [releasing.md](releasing.md#the-rollout) are proposals; accept or change them.

## After 1.0.0

- **The DTOs against the OpenAPI spec:** commit the OpenAPI 3.0 spec of the pinned test server image and a contract test that every DTO field exists in it and every write field is writable, so that spec drift is caught ([Stack and structure](decisions.md#stack-and-structure)).
- **Quick Add Magic upstream:** propose to Vikunja's web frontend the fixes among the deviations QA-1 to QA-21 that are bugs of the web too ([Quick add](decisions.md#quick-add)).
- **Native texts on Crowdin:** the native texts (the Android widgets', iOS's) move to Crowdin once a third language is about to ship ([Languages](decisions.md#languages)).
- **A sign-in restored on a new device:** Google is expected to require one, which would reverse keeping tokens only on the device; decide after 1.0.0 ([Releases](decisions.md#releases), [Sessions](decisions.md#sessions)).
