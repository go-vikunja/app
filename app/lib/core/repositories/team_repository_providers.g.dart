// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'team_repository_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(teamRepositoryFor)
final teamRepositoryForProvider = TeamRepositoryForFamily._();

final class TeamRepositoryForProvider
    extends $FunctionalProvider<TeamRepository, TeamRepository, TeamRepository>
    with $Provider<TeamRepository> {
  TeamRepositoryForProvider._({
    required TeamRepositoryForFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'teamRepositoryForProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$teamRepositoryForHash();

  @override
  String toString() {
    return r'teamRepositoryForProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $ProviderElement<TeamRepository> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  TeamRepository create(Ref ref) {
    final argument = this.argument as String;
    return teamRepositoryFor(ref, argument);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(TeamRepository value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<TeamRepository>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is TeamRepositoryForProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$teamRepositoryForHash() => r'3341d88ceaae7609dc57cb3a2c9ee170127f0a8e';

final class TeamRepositoryForFamily extends $Family
    with $FunctionalFamilyOverride<TeamRepository, String> {
  TeamRepositoryForFamily._()
    : super(
        retry: null,
        name: r'teamRepositoryForProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  TeamRepositoryForProvider call(String accountId) =>
      TeamRepositoryForProvider._(argument: accountId, from: this);

  @override
  String toString() => r'teamRepositoryForProvider';
}

/// Apart from the repository, which a changed connection or a switch of
/// the active account rebuilds, so it lasts while the app runs, until the
/// account's sign-out.

@ProviderFor(unconfirmedTeamCreates)
final unconfirmedTeamCreatesProvider = UnconfirmedTeamCreatesFamily._();

/// Apart from the repository, which a changed connection or a switch of
/// the active account rebuilds, so it lasts while the app runs, until the
/// account's sign-out.

final class UnconfirmedTeamCreatesProvider
    extends
        $FunctionalProvider<
          UnconfirmedTeamCreates,
          UnconfirmedTeamCreates,
          UnconfirmedTeamCreates
        >
    with $Provider<UnconfirmedTeamCreates> {
  /// Apart from the repository, which a changed connection or a switch of
  /// the active account rebuilds, so it lasts while the app runs, until the
  /// account's sign-out.
  UnconfirmedTeamCreatesProvider._({
    required UnconfirmedTeamCreatesFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'unconfirmedTeamCreatesProvider',
         isAutoDispose: false,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$unconfirmedTeamCreatesHash();

  @override
  String toString() {
    return r'unconfirmedTeamCreatesProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $ProviderElement<UnconfirmedTeamCreates> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  UnconfirmedTeamCreates create(Ref ref) {
    final argument = this.argument as String;
    return unconfirmedTeamCreates(ref, argument);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(UnconfirmedTeamCreates value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<UnconfirmedTeamCreates>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is UnconfirmedTeamCreatesProvider &&
        other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$unconfirmedTeamCreatesHash() =>
    r'd191053205fde3172e56e5ec0b2dc987a11e05f1';

/// Apart from the repository, which a changed connection or a switch of
/// the active account rebuilds, so it lasts while the app runs, until the
/// account's sign-out.

final class UnconfirmedTeamCreatesFamily extends $Family
    with $FunctionalFamilyOverride<UnconfirmedTeamCreates, String> {
  UnconfirmedTeamCreatesFamily._()
    : super(
        retry: null,
        name: r'unconfirmedTeamCreatesProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: false,
      );

  /// Apart from the repository, which a changed connection or a switch of
  /// the active account rebuilds, so it lasts while the app runs, until the
  /// account's sign-out.

  UnconfirmedTeamCreatesProvider call(String accountId) =>
      UnconfirmedTeamCreatesProvider._(argument: accountId, from: this);

  @override
  String toString() => r'unconfirmedTeamCreatesProvider';
}

/// The active account's; null while nobody is signed in.

@ProviderFor(teamRepository)
final teamRepositoryProvider = TeamRepositoryProvider._();

/// The active account's; null while nobody is signed in.

final class TeamRepositoryProvider
    extends
        $FunctionalProvider<TeamRepository?, TeamRepository?, TeamRepository?>
    with $Provider<TeamRepository?> {
  /// The active account's; null while nobody is signed in.
  TeamRepositoryProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'teamRepositoryProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$teamRepositoryHash();

  @$internal
  @override
  $ProviderElement<TeamRepository?> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  TeamRepository? create(Ref ref) {
    return teamRepository(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(TeamRepository? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<TeamRepository?>(value),
    );
  }
}

String _$teamRepositoryHash() => r'9fbaf8788e7a457ec3753c7e4a33d50ddf99ac12';
