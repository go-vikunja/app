// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'access_cleanup.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// [accessCleanupOf] for the active account's server.

@ProviderFor(activeServerAccessCleanup)
final activeServerAccessCleanupProvider = ActiveServerAccessCleanupProvider._();

/// [accessCleanupOf] for the active account's server.

final class ActiveServerAccessCleanupProvider
    extends $FunctionalProvider<AccessCleanup, AccessCleanup, AccessCleanup>
    with $Provider<AccessCleanup> {
  /// [accessCleanupOf] for the active account's server.
  ActiveServerAccessCleanupProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'activeServerAccessCleanupProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$activeServerAccessCleanupHash();

  @$internal
  @override
  $ProviderElement<AccessCleanup> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  AccessCleanup create(Ref ref) {
    return activeServerAccessCleanup(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(AccessCleanup value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<AccessCleanup>(value),
    );
  }
}

String _$activeServerAccessCleanupHash() =>
    r'69cd84d411a2b03ecf5a9738d05bfba0e1023a33';
