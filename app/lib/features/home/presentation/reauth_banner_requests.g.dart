// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'reauth_banner_requests.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Counts the taps on the session strip while the Account tab is in front;
/// the tab scrolls back to its reauth banner on each.

@ProviderFor(ReauthBannerRequests)
final reauthBannerRequestsProvider = ReauthBannerRequestsProvider._();

/// Counts the taps on the session strip while the Account tab is in front;
/// the tab scrolls back to its reauth banner on each.
final class ReauthBannerRequestsProvider
    extends $NotifierProvider<ReauthBannerRequests, int> {
  /// Counts the taps on the session strip while the Account tab is in front;
  /// the tab scrolls back to its reauth banner on each.
  ReauthBannerRequestsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'reauthBannerRequestsProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$reauthBannerRequestsHash();

  @$internal
  @override
  ReauthBannerRequests create() => ReauthBannerRequests();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(int value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<int>(value),
    );
  }
}

String _$reauthBannerRequestsHash() =>
    r'c8a1b6f556b505c6bfd913bcf694792b0f9e19e9';

/// Counts the taps on the session strip while the Account tab is in front;
/// the tab scrolls back to its reauth banner on each.

abstract class _$ReauthBannerRequests extends $Notifier<int> {
  int build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<int, int>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<int, int>,
              int,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
