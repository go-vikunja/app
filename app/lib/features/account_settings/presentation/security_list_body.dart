import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:vikunja_mobile/app/layout/readable_width.dart';
import 'package:vikunja_mobile/features/common/presentation/data_failure_card.dart';
import 'package:vikunja_mobile/features/common/presentation/loading_placeholder.dart';

/// A list the page reads from the server each time it opens, with pull to
/// refresh: [header] first, then the failure of the last read with a
/// retry (above the older list when there is one), the loading state, the
/// [empty] state and the [children], whose end scrolls clear of a
/// floating button with [belowFloatingButton].
class SecurityListBody extends StatelessWidget {
  const new({
    required this.loading,
    required this.loadingLabel,
    required this.failure,
    required this.hasData,
    required this.onRefresh,
    required this.children,
    this.header,
    this.empty,
    this.footer,
    this.belowFloatingButton = false,
    super.key,
  });

  final bool loading;
  final String loadingLabel;
  final Object? failure;
  final bool hasData;
  final Future<void> Function() onRefresh;
  final List<Widget> children;
  final Widget? header;
  final Widget? empty;
  final Widget? footer;
  final bool belowFloatingButton;

  @override
  Widget build(BuildContext context) {
    final failure = this.failure;
    return RefreshIndicator.adaptive(
      onRefresh: onRefresh,
      child: ReadableWidth.builder(
        maxWidth: ReadableWidth.form,
        builder: (_, _, inset) => ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          // An explicit padding replaces the system bars' and cutouts'.
          padding:
              MediaQuery.paddingOf(context) +
              EdgeInsets.fromLTRB(
                inset,
                0,
                inset,
                belowFloatingButton ? 96 : 32,
              ),
          children: [
            ?header,
            if (failure != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: DataFailureCard(
                  error: failure,
                  stale: hasData,
                  onRetry: () => unawaited(onRefresh()),
                ),
              ),
            if (loading) LoadingPlaceholder(label: loadingLabel),
            ?empty,
            ...children,
            ?footer,
          ],
        ),
      ),
    );
  }
}
