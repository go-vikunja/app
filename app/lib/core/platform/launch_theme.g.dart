// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'launch_theme.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(launchTheme)
final launchThemeProvider = LaunchThemeProvider._();

final class LaunchThemeProvider
    extends $FunctionalProvider<LaunchTheme, LaunchTheme, LaunchTheme>
    with $Provider<LaunchTheme> {
  LaunchThemeProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'launchThemeProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$launchThemeHash();

  @$internal
  @override
  $ProviderElement<LaunchTheme> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  LaunchTheme create(Ref ref) {
    return launchTheme(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(LaunchTheme value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<LaunchTheme>(value),
    );
  }
}

String _$launchThemeHash() => r'f47d9f539ebadb526cd4f455cd7e4db4aa199439';

/// Hands the device's theme to the launch screen once it is read and
/// whenever it changes; a theme that cannot be read leaves the one the
/// system has. Bootstrap listens from before the first frame on.

@ProviderFor(launchThemeFollower)
final launchThemeFollowerProvider = LaunchThemeFollowerProvider._();

/// Hands the device's theme to the launch screen once it is read and
/// whenever it changes; a theme that cannot be read leaves the one the
/// system has. Bootstrap listens from before the first frame on.

final class LaunchThemeFollowerProvider
    extends $FunctionalProvider<void, void, void>
    with $Provider<void> {
  /// Hands the device's theme to the launch screen once it is read and
  /// whenever it changes; a theme that cannot be read leaves the one the
  /// system has. Bootstrap listens from before the first frame on.
  LaunchThemeFollowerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'launchThemeFollowerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$launchThemeFollowerHash();

  @$internal
  @override
  $ProviderElement<void> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  void create(Ref ref) {
    return launchThemeFollower(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(void value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<void>(value),
    );
  }
}

String _$launchThemeFollowerHash() =>
    r'1edd289057619f28a3b632019c118ce67123b9a2';
