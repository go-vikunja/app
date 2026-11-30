// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'new_task_offered.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Whether the app offers New task, on the Overview, Upcoming and saved
/// filters and as the launcher shortcut: only while a project of the
/// active account takes new tasks, the rule of the home-screen widgets'
/// Add. Null while the accounts or the projects load, false signed out.

@ProviderFor(newTaskOffered)
final newTaskOfferedProvider = NewTaskOfferedProvider._();

/// Whether the app offers New task, on the Overview, Upcoming and saved
/// filters and as the launcher shortcut: only while a project of the
/// active account takes new tasks, the rule of the home-screen widgets'
/// Add. Null while the accounts or the projects load, false signed out.

final class NewTaskOfferedProvider
    extends $FunctionalProvider<bool?, bool?, bool?>
    with $Provider<bool?> {
  /// Whether the app offers New task, on the Overview, Upcoming and saved
  /// filters and as the launcher shortcut: only while a project of the
  /// active account takes new tasks, the rule of the home-screen widgets'
  /// Add. Null while the accounts or the projects load, false signed out.
  NewTaskOfferedProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'newTaskOfferedProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$newTaskOfferedHash();

  @$internal
  @override
  $ProviderElement<bool?> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool? create(Ref ref) {
    return newTaskOffered(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool?>(value),
    );
  }
}

String _$newTaskOfferedHash() => r'10e0dd924c839bcac1f8a856aa4e431316271c0d';
