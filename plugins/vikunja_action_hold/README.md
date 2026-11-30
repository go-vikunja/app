# vikunja_action_hold

flutter_local_notifications runs a notification action in a background
engine and tells Android it is done before any Dart code has run, so
Android may freeze or kill the process while the action still writes and
sends. `ActionHold.hold` starts a WorkManager worker that keeps the process
alive until `ActionHold.release`, for at most 60 s after the latest hold
([Notifications and widgets](../../docs/decisions.md#notifications-and-widgets)).
It does nothing on other platforms.
