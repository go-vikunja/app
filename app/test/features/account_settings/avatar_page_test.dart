import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vikunja_domain/vikunja_domain.dart';
import 'package:vikunja_mobile/app/layout/readable_width.dart';
import 'package:vikunja_mobile/app/router/app_router.dart';
import 'package:vikunja_mobile/core/auth/token_store.dart';
import 'package:vikunja_mobile/core/repositories/account_settings_repository.dart';
import 'package:vikunja_mobile/core/sync/sync_status.dart';
import 'package:vikunja_mobile/features/account_settings/presentation/avatar_crop_page.dart';
import 'package:vikunja_mobile/features/account_settings/presentation/avatar_page.dart';
import 'package:vikunja_mobile/features/attachments/application/attachment_picker.dart';

import '../../helpers/account_settings_fakes.dart';
import '../../helpers/attachment_picker_fake.dart';
import '../../helpers/auth_fakes.dart';
import '../../helpers/fakes.dart';
import '../../helpers/large_screens.dart';
import '../../helpers/pump_app.dart';
import '../../helpers/server_connections.dart';
import '../../helpers/sync_fakes.dart';
import 'avatar_fakes.dart';

void main() {
  late AuthFakes auth;
  late SyncFakes data;
  late FakeAttachmentPicker picker;
  late FakeAvatarFiles files;

  FakeAccountSettingsRepository repository() => data.shared.accountSettings;

  setUp(() {
    auth = AuthFakes();
    data = SyncFakes();
    picker = FakeAttachmentPicker()
      ..photos = [
        const PickedFile(path: '/picked/IMG_1.png', name: 'IMG_1.png'),
      ];
    files = FakeAvatarFiles();
  });

  Future<void> pumpAvatarPage(
    WidgetTester tester, {
    AccountSettingsState? state,
    bool needsReauth = false,
    FakeServerConnector? connector,
    List<Override> overrides = const [],
    Size? size,
  }) async {
    if (size == null) {
      usePhoneSurface(tester);
    } else {
      useWindow(tester, size);
    }
    if (state != null) repository().state = state;
    await auth.seedAccount(
      fullServer270(),
      tokens: issueTokens(issuedAt: DateTime.now().toUtc()),
      needsReauth: needsReauth,
    );
    await pumpVikunjaApp(
      tester,
      auth: auth,
      sync: data,
      connector: connector,
      overrides: [
        picker.providerOverride,
        files.providerOverride,
        ...overrides,
      ],
    );
    unawaited(
      containerOf(tester).read(appRouterProvider).push(AppRoutes.accountAvatar),
    );
    await tester.pumpAndSettle();
  }

  Finder tile(String title) => find.widgetWithText(ListTile, title);

  /// The crop page decodes and encodes with the engine, outside the test's
  /// fake time; a progress indicator shows meanwhile.
  Future<void> letTheEngineWork(WidgetTester tester) async {
    bool busy() =>
        find.byType(CircularProgressIndicator).evaluate().isNotEmpty ||
        find.byType(LinearProgressIndicator).evaluate().isNotEmpty;
    for (var i = 0; i < 50; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 100));
      if (!busy()) break;
    }
    await tester.pumpAndSettle();
  }

  Future<void> pickAndCrop(WidgetTester tester, String source) async {
    await tester.tap(tile(en.avatarProviderUpload));
    await tester.pumpAndSettle();
    await tester.tap(find.text(source));
    await tester.pump();
    await letTheEngineWork(tester);
  }

  testWidgets('offers the web providers in its order, the current one '
      'ticked', (tester) async {
    await pumpAvatarPage(tester);

    final titles = [
      en.avatarProviderDefault,
      en.avatarProviderInitials,
      en.avatarProviderGravatar,
      en.avatarProviderMarble,
      en.avatarProviderUpload,
    ];
    final tops = [
      for (final title in titles) tester.getTopLeft(tile(title)).dy,
    ];
    expect(tops, [...tops]..sort());
    expect(
      tester.widget<ListTile>(tile(en.avatarProviderInitials)).selected,
      isTrue,
    );
    expect(
      tester.widget<ListTile>(tile(en.avatarProviderMarble)).selected,
      isFalse,
    );
    expect(find.text(en.avatarAppShowsInitials), findsOneWidget);
    expect(repository().calls, ['refresh']);
  });

  testWidgets('a provider saves at once', (tester) async {
    await pumpAvatarPage(tester);

    await tester.tap(tile(en.avatarProviderMarble));
    await tester.pumpAndSettle();

    expect(repository().calls, ['refresh', 'setAvatarProvider marble']);
    expect(find.text(en.avatarChanged), findsOneWidget);
    expect(
      tester.widget<ListTile>(tile(en.avatarProviderMarble)).selected,
      isTrue,
    );

    await tester.tap(tile(en.avatarProviderMarble));
    await tester.pumpAndSettle();
    expect(repository().calls, hasLength(2));
  });

  testWidgets('saving keeps the page in place, with a named progress bar', (
    tester,
  ) async {
    final saved = Completer<void>();
    repository().beforeCall = (call) async {
      if (call.startsWith('setAvatarProvider')) await saved.future;
    };
    await pumpAvatarPage(tester);
    final before = tester.getTopLeft(tile(en.avatarProviderMarble)).dy;

    await tester.tap(tile(en.avatarProviderMarble));
    await tester.pump();

    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is LinearProgressIndicator &&
            widget.semanticsLabel == en.accountSettingsSaving,
      ),
      findsOneWidget,
    );
    expect(tester.getTopLeft(tile(en.avatarProviderMarble)).dy, before);
    saved.complete();
    await tester.pumpAndSettle();
  });

  testWidgets('a session that ended offers to sign in again', (tester) async {
    auth.serveUser(
      const User(id: 7, username: 'alice', name: 'Alice Example'),
      now: DateTime.now().toUtc(),
    );
    await pumpAvatarPage(
      tester,
      needsReauth: true,
      connector: FakeServerConnector.succeeding(fullServer270()),
    );
    expect(
      tester.widget<ListTile>(tile(en.avatarProviderMarble)).enabled,
      isFalse,
    );

    await tester.tap(find.widgetWithText(TextButton, en.reauthAction));
    await tester.pumpAndSettle();

    expect(auth.webAuthenticator.urls, hasLength(1));
    expect(find.text(en.accountSettingsSignInAgain), findsNothing);
    expect(
      tester.widget<ListTile>(tile(en.avatarProviderMarble)).enabled,
      isTrue,
    );
  });

  testWidgets('a refused change says why and keeps the provider', (
    tester,
  ) async {
    repository().failures['setAvatarProvider'] = const NetworkFailure(
      NetworkProblem.timeout,
    );
    await pumpAvatarPage(tester);

    await tester.tap(tile(en.avatarProviderGravatar));
    await tester.pumpAndSettle();

    expect(find.text(en.accountSettingsUnconfirmed), findsOneWidget);
    expect(
      tester.widget<ListTile>(tile(en.avatarProviderInitials)).selected,
      isTrue,
    );
  });

  testWidgets('a photo is cropped to a square, uploaded, and only then is '
      'it the avatar', (tester) async {
    await pumpAvatarPage(tester);

    await pickAndCrop(tester, en.avatarChoosePhoto);
    expect(picker.calls, ['photos images single']);
    expect(files.readPaths, ['/picked/IMG_1.png']);
    expect(find.byType(AvatarCropPage), findsOneWidget);
    expect(repository().calls, ['refresh']);

    await tester.tap(find.text(en.avatarCropUpload));
    await letTheEngineWork(tester);

    expect(find.byType(AvatarCropPage), findsNothing);
    expect(find.text(en.avatarUploaded), findsOneWidget);
    expect(repository().calls, ['refresh', 'uploadAvatar avatar.png']);
    expect(files.deleted, ['/no-such-folder/avatar-1/avatar.png']);
    expect(
      tester.widget<ListTile>(tile(en.avatarProviderUpload)).selected,
      isTrue,
    );
    expect(find.text(en.avatarProviderUploadReplace), findsOneWidget);

    final image = await tester.runAsync(() async {
      final codec = await ui.instantiateImageCodec(files.written.single);
      return (await codec.getNextFrame()).image;
    });
    final pixels = await tester.runAsync(() => image!.toByteData());
    expect((image!.width, image.height), (20, 20));
    final rgba = pixels!.buffer.asUint8List();
    // The middle square of the photo: green, the red and blue sides at most
    // blended into its edge by the scaling filter.
    for (final offset in [0, (20 * 10 + 10) * 4, (20 * 20 - 1) * 4]) {
      final [red, green, blue] = rgba.sublist(offset, offset + 3);
      expect(green, greaterThan(200));
      expect(red, lessThan(40));
      expect(blue, lessThan(40));
    }
    expect(rgba.sublist((20 * 10 + 10) * 4, (20 * 10 + 10) * 4 + 3), [
      0,
      255,
      0,
    ]);
  });

  VoidCallback? cropButton(WidgetTester tester, String tooltip) => tester
      .widget<IconButton>(
        find.ancestor(
          of: find.byTooltip(tooltip),
          matching: find.byType(IconButton),
        ),
      )
      .onPressed;

  Future<int> tapUntilOff(WidgetTester tester, String tooltip) async {
    var taps = 0;
    while (cropButton(tester, tooltip) != null && taps < 20) {
      await tester.tap(find.byTooltip(tooltip));
      await tester.pumpAndSettle();
      taps++;
    }
    return taps;
  }

  /// The uploaded square's side and its pixels at (x, y), without alpha.
  Future<(int, List<int> Function(int x, int y))> uploadedSquare(
    WidgetTester tester,
  ) async {
    final image = await tester.runAsync(() async {
      final codec = await ui.instantiateImageCodec(files.written.single);
      return (await codec.getNextFrame()).image;
    });
    final pixels = await tester.runAsync(() => image!.toByteData());
    expect(image!.height, image.width);
    final rgba = pixels!.buffer.asUint8List();
    final side = image.width;
    return (
      side,
      (int x, int y) =>
          rgba.sublist((side * y + x) * 4, (side * y + x) * 4 + 3).toList(),
    );
  }

  testWidgets('the square is framed with buttons too, without dragging or '
      'pinching', (tester) async {
    await pumpAvatarPage(tester);
    await pickAndCrop(tester, en.avatarChoosePhoto);

    // 20 pixels high, the photo is never zoomed in on, and its height
    // fills the square.
    expect(cropButton(tester, en.avatarCropZoomIn), isNull);
    expect(cropButton(tester, en.avatarCropZoomOut), isNull);
    expect(cropButton(tester, en.avatarCropShowAbove), isNull);
    expect(cropButton(tester, en.avatarCropShowBelow), isNull);
    expect(cropButton(tester, en.avatarCropShowRight), isNotNull);

    // From the middle to the left edge, a quarter of the square at a time.
    expect(await tapUntilOff(tester, en.avatarCropShowLeft), 2);
    expect(cropButton(tester, en.avatarCropShowRight), isNotNull);

    await tester.tap(find.text(en.avatarCropUpload));
    await letTheEngineWork(tester);

    expect(repository().calls, ['refresh', 'uploadAvatar avatar.png']);
    final (side, at) = await uploadedSquare(tester);
    expect(side, 20);
    // The photo's left square: its red side, then the green middle.
    expect(at(2, 10), [255, 0, 0]);
    expect(at(17, 10), [0, 255, 0]);
  });

  testWidgets('the zoom buttons zoom about the middle, at most until 128 of '
      "the photo's pixels fill the square", (tester) async {
    // 256 pixels a side: red outside, a blue ring from 48 to 80 pixels in,
    // green inside it.
    files.picked = (await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      for (final (inset, color) in [
        (0.0, const ui.Color(0xFFFF0000)),
        (48.0, const ui.Color(0xFF0000FF)),
        (80.0, const ui.Color(0xFF00FF00)),
      ]) {
        canvas.drawRect(
          ui.Rect.fromLTRB(inset, inset, 256 - inset, 256 - inset),
          ui.Paint()..color = color,
        );
      }
      final image = await recorder.endRecording().toImage(256, 256);
      try {
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        return data!.buffer.asUint8List();
      } finally {
        image.dispose();
      }
    }))!;
    await pumpAvatarPage(tester);
    await pickAndCrop(tester, en.avatarChoosePhoto);

    // The square photo fills the square: nothing to zoom out of or move.
    expect(cropButton(tester, en.avatarCropZoomIn), isNotNull);
    expect(cropButton(tester, en.avatarCropZoomOut), isNull);
    expect(cropButton(tester, en.avatarCropShowLeft), isNull);

    await tester.tap(find.byTooltip(en.avatarCropZoomIn));
    await tester.pumpAndSettle();
    expect(cropButton(tester, en.avatarCropZoomOut), isNotNull);
    expect(cropButton(tester, en.avatarCropShowLeft), isNotNull);

    await tester.tap(find.byTooltip(en.avatarCropZoomOut));
    await tester.pumpAndSettle();
    expect(cropButton(tester, en.avatarCropZoomOut), isNull);
    expect(cropButton(tester, en.avatarCropShowLeft), isNull);

    // 1.25 times a step, the fourth stopped at twice the size.
    expect(await tapUntilOff(tester, en.avatarCropZoomIn), 4);
    expect(cropButton(tester, en.avatarCropZoomOut), isNotNull);

    await tester.tap(find.text(en.avatarCropUpload));
    await letTheEngineWork(tester);

    expect(repository().calls, ['refresh', 'uploadAvatar avatar.png']);
    final (side, at) = await uploadedSquare(tester);
    // The middle 128 pixels: the blue ring along every edge, green inside.
    expect(side, 128);
    for (final (x, y) in [
      (4, 4),
      (64, 4),
      (123, 4),
      (4, 64),
      (123, 64),
      (4, 123),
      (64, 123),
      (123, 123),
    ]) {
      expect(at(x, y), [0, 0, 255], reason: '($x, $y)');
    }
    expect(at(64, 64), [0, 255, 0]);
  });

  testWidgets('a photo can be taken with the camera', (tester) async {
    picker.camera = const PickedFile(
      path: '/picked/camera.png',
      name: 'IMG_20261020_143005.png',
    );
    await pumpAvatarPage(tester);

    await pickAndCrop(tester, en.avatarTakePhoto);

    expect(picker.calls, ['camera']);
    expect(find.byType(AvatarCropPage), findsOneWidget);
  });

  testWidgets('on a tablet the square and the hint of the crop page lie in '
      'the 640 band', (tester) async {
    await pumpAvatarPage(tester, size: androidTabletPortrait);

    await pickAndCrop(tester, en.avatarChoosePhoto);

    final band = readableBand(tester, ReadableWidth.form);
    final content = (left: band.left + 16, right: band.right - 16);
    expectFillsBand(
      tester.getRect(
        find.descendant(
          of: find.byType(AvatarCropPage),
          matching: find.byType(InteractiveViewer),
        ),
      ),
      content,
    );
    expectFillsBand(tester.getRect(find.text(en.avatarCropHint)), content);
  });

  testWidgets('a cancelled pick changes nothing', (tester) async {
    picker.photos = [];
    await pumpAvatarPage(tester);

    await pickAndCrop(tester, en.avatarChoosePhoto);

    expect(find.byType(AvatarCropPage), findsNothing);
    expect(repository().calls, ['refresh']);
  });

  testWidgets('a picker that cannot open says so', (tester) async {
    picker.failure = Exception('no photo library');
    await pumpAvatarPage(tester);

    await pickAndCrop(tester, en.avatarChoosePhoto);

    expect(find.text(en.avatarPickFailed), findsOneWidget);
  });

  testWidgets('a photo that arrives after the page was left is dropped '
      'without an error', (tester) async {
    picker.photosHeld = Completer<void>();
    await pumpAvatarPage(tester);

    await tester.tap(tile(en.avatarProviderUpload));
    await tester.pumpAndSettle();
    await tester.tap(find.text(en.avatarChoosePhoto));
    await tester.pumpAndSettle();
    expect(picker.calls, ['photos images single']);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(AvatarPage), findsNothing);

    picker.photosHeld!.complete();
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(files.readPaths, ['/picked/IMG_1.png']);
    expect(find.byType(AvatarCropPage), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
    expect(repository().calls, ['refresh']);
  });

  testWidgets('a picture this device cannot read is never uploaded', (
    tester,
  ) async {
    files.picked = Uint8List.fromList([1, 2, 3, 4]);
    await pumpAvatarPage(tester);

    await pickAndCrop(tester, en.avatarChoosePhoto);

    expect(find.text(en.avatarImageUnusable), findsOneWidget);
    final upload = tester.widget<TextButton>(
      find.widgetWithText(TextButton, en.avatarCropUpload),
    );
    expect(upload.onPressed, isNull);
  });

  for (final (name, failure, text) in [
    (
      'not an image to the server',
      const ValidationFailed(message: 'Uploaded file is no image.'),
      () => en.avatarImageUnusable,
    ),
    (
      'too many pixels',
      const DomainError(400, code: 4032),
      () => en.avatarImageTooLarge,
    ),
    (
      'above the limit',
      const FileTooLarge(code: 4035),
      () => en.avatarImageTooLarge,
    ),
    (
      'without a connection',
      const NetworkFailure(NetworkProblem.unreachable),
      () => en.accountSettingsNeedsConnection,
    ),
  ]) {
    testWidgets('an upload refused as $name stays on the crop page', (
      tester,
    ) async {
      repository().failures['uploadAvatar'] = failure;
      await pumpAvatarPage(tester);

      await pickAndCrop(tester, en.avatarChoosePhoto);
      await tester.tap(find.text(en.avatarCropUpload));
      await letTheEngineWork(tester);

      expect(find.byType(AvatarCropPage), findsOneWidget);
      expect(find.text(text()), findsOneWidget);
      expect(files.deleted, hasLength(1));
      expect(repository().state.avatarProvider, AvatarProvider.initials);
    });
  }

  for (final (provider, auth, message) in [
    (AvatarProvider.ldap, 'ldap', () => en.avatarManagedLdap),
    (
      AvatarProvider.openid,
      'Keycloak',
      () => en.avatarManagedOpenId('Keycloak'),
    ),
  ]) {
    testWidgets('an avatar from ${provider.wireName} is explained instead', (
      tester,
    ) async {
      await pumpAvatarPage(
        tester,
        state: fakeAccountSettingsState(
          isLocalUser: false,
          authProvider: auth,
          avatarProvider: provider,
        ),
      );

      expect(find.text(message()), findsOneWidget);
      expect(tile(en.avatarProviderInitials), findsNothing);
      expect(tile(en.avatarProviderUpload), findsNothing);
    });
  }

  testWidgets('a read or a change that got no token leaves the providers '
      'on', (tester) async {
    const noToken = NetworkFailure(
      NetworkProblem.unreachable,
      cause: SecureStorageUnreadable(PlatformException),
    );
    data.shared.accountSettings.failures['refresh'] = noToken;
    repository().failures['setAvatarProvider'] = noToken;
    await pumpAvatarPage(tester);

    expect(find.text(en.accountSettingsOffline), findsNothing);
    await tester.tap(tile(en.avatarProviderGravatar));
    await tester.pumpAndSettle();

    expect(find.text(en.accountSettingsOffline), findsNothing);
    expect(
      tester.widget<ListTile>(tile(en.avatarProviderMarble)).enabled,
      isTrue,
    );
  });

  testWidgets('a read the connection settings stopped points to them and '
      'leaves the providers on', (tester) async {
    data.shared.accountSettings.failures['refresh'] = const NetworkFailure(
      NetworkProblem.profileIncomplete,
    );
    await pumpAvatarPage(tester);

    expect(find.text(en.actionFailureConnectionSettings), findsOneWidget);
    expect(find.text(en.connectionOpenSettings), findsOneWidget);
    expect(find.text(en.accountSettingsOffline), findsNothing);
    await tester.scrollUntilVisible(tile(en.avatarProviderMarble), 100);
    expect(
      tester.widget<ListTile>(tile(en.avatarProviderMarble)).enabled,
      isTrue,
    );
  });

  testWidgets('a read the connection settings stopped after one that could '
      'not reach the server leaves the providers on', (tester) async {
    repository().failures['refresh'] = const NetworkFailure(
      NetworkProblem.unreachable,
    );
    await pumpAvatarPage(tester);
    expect(find.text(en.accountSettingsOffline), findsOneWidget);

    repository().failures['refresh'] = const NetworkFailure(
      NetworkProblem.clientCertificate,
    );
    await tester.tap(find.text(en.retry));
    await tester.pumpAndSettle();

    expect(find.text(en.actionFailureConnectionSettings), findsOneWidget);
    expect(find.text(en.accountSettingsOffline), findsNothing);
    await tester.scrollUntilVisible(tile(en.avatarProviderMarble), 100);
    expect(
      tester.widget<ListTile>(tile(en.avatarProviderMarble)).enabled,
      isTrue,
    );
  });

  testWidgets('after a sync that could not reach the server, a read the '
      'connection settings stopped leaves the providers on', (tester) async {
    data = SyncFakes(
      status: SyncFailed(
        failure: const NetworkFailure(NetworkProblem.unreachable),
        lastSyncedAt: DateTime.now().subtract(const Duration(hours: 1)),
      ),
    );
    data.engine.onRefresh = () async =>
        throw const NetworkFailure(NetworkProblem.unreachable);
    data.shared.accountSettings.failures['refresh'] = const NetworkFailure(
      NetworkProblem.profileLocked,
    );
    await pumpAvatarPage(tester);

    expect(find.text(en.actionFailureConnectionSettings), findsOneWidget);
    expect(find.text(en.accountSettingsOffline), findsNothing);
    await tester.scrollUntilVisible(tile(en.avatarProviderMarble), 100);
    expect(
      tester.widget<ListTile>(tile(en.avatarProviderMarble)).enabled,
      isTrue,
    );
  });

  testWidgets('a change the connection settings stopped points to them, not '
      'to a connection', (tester) async {
    repository().failures['setAvatarProvider'] = const NetworkFailure(
      NetworkProblem.clientCertificate,
    );
    await pumpAvatarPage(tester);

    await tester.tap(tile(en.avatarProviderGravatar));
    await tester.pumpAndSettle();

    expect(find.text(en.actionFailureConnectionSettings), findsWidgets);
    expect(find.text(en.accountSettingsNeedsConnection), findsNothing);
    expect(find.text(en.connectionOpenSettings), findsOneWidget);
    expect(find.text(en.accountSettingsOffline), findsNothing);
    await tester.scrollUntilVisible(tile(en.avatarProviderMarble), 100);
    expect(
      tester.widget<ListTile>(tile(en.avatarProviderMarble)).enabled,
      isTrue,
    );
  });

  testWidgets('offline the providers only show', (tester) async {
    data = SyncFakes(
      status: SyncFailed(
        failure: const NetworkFailure(NetworkProblem.unreachable),
        lastSyncedAt: DateTime.now().subtract(const Duration(hours: 1)),
      ),
    );
    data.engine.onRefresh = () async =>
        throw const NetworkFailure(NetworkProblem.unreachable);
    data.shared.accountSettings.failures['refresh'] = const NetworkFailure(
      NetworkProblem.unreachable,
    );
    await pumpAvatarPage(tester);

    expect(find.text(en.accountSettingsOffline), findsOneWidget);
    expect(
      tester.widget<ListTile>(tile(en.avatarProviderMarble)).enabled,
      isFalse,
    );
    await tester.tap(tile(en.avatarProviderMarble));
    await tester.scrollUntilVisible(tile(en.avatarProviderUpload), 100);
    await tester.tap(tile(en.avatarProviderUpload));
    await tester.pumpAndSettle();

    expect(repository().calls, ['refresh']);
    expect(picker.calls, isEmpty);
  });
}
