import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vikunja_mobile/app/l10n/l10n.dart';
import 'package:vikunja_mobile/app/layout/readable_width.dart';
import 'package:vikunja_mobile/core/auth/auth_providers.dart';
import 'package:vikunja_mobile/features/common/presentation/centered_scroll_view.dart';
import 'package:vikunja_mobile/features/onboarding/application/previous_app.dart';

/// Shown for the moment it takes to read the account registry at start and,
/// on the first start after the update, to decide on the previous app's
/// session.
class SplashScreen extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends ConsumerState<SplashScreen> {
  Timer? _timer;
  var _slow = false;

  @override
  void initState() {
    super.initState();
    _wait();
  }

  void _wait() {
    _timer?.cancel();
    _timer = Timer(startupReadLimit, () => setState(() => _slow = true));
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reading = ref.watch(accountsProvider.select(accountsStillOpening));
    final deciding = ref.watch(previousAppDecidingProvider);
    // Retry reads the registry again, which is no help once it is read.
    final slow = reading && _slow;
    final l10n = context.l10n;
    return Scaffold(
      body: reading || deciding
          ? CenteredScrollView(
              maxWidth: ReadableWidth.form,
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        slow
                            ? l10n.startupAccountsSlow
                            : l10n.startupAccountsLoading,
                        textAlign: TextAlign.center,
                      ),
                    ),
                    if (slow)
                      TextButton(
                        onPressed: () {
                          setState(() => _slow = false);
                          _wait();
                          ref.invalidate(accountsProvider);
                        },
                        child: Text(l10n.retry),
                      ),
                  ],
                ),
              ),
            )
          : null,
    );
  }
}
