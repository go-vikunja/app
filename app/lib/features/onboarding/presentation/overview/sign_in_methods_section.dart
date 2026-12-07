import 'package:material_ui/material_ui.dart';
import 'package:vikunja_mobile/app/l10n/l10n.dart';
import 'package:vikunja_mobile/features/common/presentation/settings_section.dart';
import 'package:vikunja_mobile/features/onboarding/application/browser_sign_in_method.dart';

class SignInMethodsSection extends StatelessWidget {
  const new({required this.method, super.key});

  final BrowserSignInMethod method;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final providers = method.openIdProviderNames;
    final accountPages = switch ((
      method.offersRegistration,
      method.offersPasswordReset,
    )) {
      (true, true) => l10n.overviewSignInPageOffersBoth,
      (true, false) => l10n.overviewSignInPageOffersRegistration,
      (false, true) => l10n.overviewSignInPageOffersPasswordReset,
      (false, false) => null,
    };
    return SettingsSection(
      title: l10n.signInMethodsHeading,
      children: [
        ListTile(
          leading: const Icon(Icons.open_in_browser),
          title: Text(l10n.signInBrowserTitle),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                providers.isEmpty
                    ? l10n.signInBrowserSubtitle
                    : l10n.signInBrowserProvidersSubtitle(providers.join(', ')),
              ),
              if (accountPages != null) ...[
                const SizedBox(height: 4),
                Text(accountPages),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
