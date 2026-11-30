import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'reauth_banner_requests.g.dart';

/// Counts the taps on the session strip while the Account tab is in front;
/// the tab scrolls back to its reauth banner on each.
@riverpod
class ReauthBannerRequests extends _$ReauthBannerRequests {
  @override
  int build() => 0;

  void request() => state++;
}
