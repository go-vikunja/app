import 'package:material_ui/material_ui.dart';
import 'package:vikunja_mobile/app/l10n/l10n.dart';
import 'package:vikunja_mobile/features/sync/presentation/offline_banner.dart';

/// The shell's strip while the active account's session has ended: the
/// saved data is shown. A tap opens the Account tab, whose banner tells
/// when and why and signs in again; a [guest] opens its link again there.
class SessionEndedStrip extends StatelessWidget {
  const new({required this.guest, required this.onTap, super.key});

  final bool guest;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final notice = guest
        ? l10n.guestAccessEndedNotice
        : l10n.sessionEndedNotice;
    return ShellStrip(
      icon: guest ? Icons.link_off : Icons.lock_clock_outlined,
      text: TextSpan(text: notice),
      label: notice,
      trailingIcon: Icons.chevron_right,
      onTapHint: l10n.sessionEndedNoticeAction,
      onTap: onTap,
    );
  }
}
