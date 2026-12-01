import 'package:material_ui/material_ui.dart';
import 'package:vikunja_mobile/app/l10n/l10n.dart';
import 'package:vikunja_mobile/app/widgets/adaptive_dialog_action.dart';
import 'package:vikunja_mobile/core/auth/account_registry.dart';
import 'package:vikunja_mobile/features/accounts/presentation/account_identity.dart';

typedef RemoveAccountChoice = ({bool confirmed, bool forgetConnectionSettings});

/// Names the account and its server; a guest's is worded as removing the
/// guest access. [pendingChanges] is how many queued changes the sign-out
/// would throw away with the local database, or null if the count could
/// not be read. [nextAccount] is the account the app switches to
/// afterwards. [fromAccountsList] words it as removing one of the other
/// accounts, whose changes only that account's Send now can send. An
/// account whose session ended can send them only once it is signed in
/// again, which the text then says first. [connectionSettings]
/// lists what is stored for the server when no other account uses it; the
/// dialog then offers to forget it too, checked at first. [title] and
/// [reason], which leads the text, are for a removal the app suggests.
/// [registered] are the accounts on this device: beside its http or https
/// twin, the server is named with its scheme.
Future<RemoveAccountChoice> confirmRemoveAccount(
  BuildContext context, {
  required RegisteredAccount entry,
  required int? pendingChanges,
  RegisteredAccount? nextAccount,
  bool fromAccountsList = false,
  String? connectionSettings,
  String? title,
  String? reason,
  Iterable<RegisteredAccount> registered = const [],
}) async {
  final l10n = context.l10n;
  final account = entry.account;
  final guest = account.isLinkShare;
  final host = accountServerOf(entry, registered: registered);
  final name = account.displayName == account.username
      ? account.username
      : l10n.signOutDialogAccount(account.displayName, account.username);
  final body = [
    ?reason,
    if (guest)
      l10n.guestRemoveDialogBody(accountTitle(account), host)
    else
      l10n.signOutDialogBody(name, host),
    if (pendingChanges == null)
      l10n.signOutDialogPendingChangesUnknown
    else if (pendingChanges > 0 && account.needsReauth)
      switch ((guest, fromAccountsList)) {
        (true, true) => l10n.guestRemoveDialogPendingChangesOpenLinkFirst(
          pendingChanges,
        ),
        (false, true) => l10n.removeAccountDialogPendingChangesSignInFirst(
          pendingChanges,
        ),
        (true, false) =>
          l10n.guestRemoveActiveDialogPendingChangesOpenLinkFirst(
            pendingChanges,
          ),
        (false, false) => l10n.signOutDialogPendingChangesSignInFirst(
          pendingChanges,
        ),
      }
    else if (pendingChanges > 0 && fromAccountsList)
      l10n.removeAccountDialogPendingChanges(pendingChanges)
    else if (pendingChanges > 0)
      l10n.signOutDialogPendingChanges(pendingChanges),
    if (nextAccount != null)
      l10n.signOutDialogSwitchesTo(accountTitle(nextAccount.account)),
  ].join(' ');
  var forget = true;
  final confirmed = await showAdaptiveDialog<bool>(
    context: context,
    builder: (context) => AlertDialog.adaptive(
      scrollable: true,
      title: Text(
        title ??
            switch ((guest, fromAccountsList)) {
              (true, _) => l10n.guestRemoveDialogTitle,
              (false, true) => l10n.removeAccountDialogTitle,
              (false, false) => l10n.signOutDialogTitle,
            },
      ),
      content: connectionSettings == null
          ? Text(body)
          : StatefulBuilder(
              builder: (context, setState) => Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(body),
                  const SizedBox(height: 12),
                  _ForgetSettingsCheckbox(
                    value: forget,
                    stored: connectionSettings,
                    onChanged: (value) => setState(() => forget = value),
                  ),
                ],
              ),
            ),
      actions: [
        AdaptiveDialogAction(
          onPressed: () => Navigator.of(context).pop(false),
          isDefault: true,
          child: Text(l10n.signOutDialogCancel),
        ),
        AdaptiveDialogAction(
          onPressed: () => Navigator.of(context).pop(true),
          isDestructive: true,
          child: Text(
            guest || fromAccountsList
                ? l10n.removeAccountDialogConfirm
                : l10n.signOutDialogConfirm,
          ),
        ),
      ],
    ),
  );
  final yes = confirmed ?? false;
  return (
    confirmed: yes,
    forgetConnectionSettings: yes && connectionSettings != null && forget,
  );
}

/// The whole row toggles it, at least 48 dp tall. Inside a Cupertino
/// dialog, which has no Material for the checkbox's ink.
class _ForgetSettingsCheckbox extends StatelessWidget {
  const new({
    required this.value,
    required this.stored,
    required this.onChanged,
  });

  final bool value;
  final String stored;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      type: MaterialType.transparency,
      child: MergeSemantics(
        child: InkWell(
          onTap: () => onChanged(!value),
          borderRadius: BorderRadius.circular(8),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Row(
              children: [
                Checkbox.adaptive(
                  value: value,
                  onChanged: (checked) => onChanged(checked ?? false),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          context.l10n.connectionForgetCheckbox,
                          style: theme.textTheme.bodyMedium,
                        ),
                        Text(
                          stored,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
