import 'dart:io' show Directory;

import 'package:dio/dio.dart';
import 'package:drift/wasm.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:vikunja_mobile/bootstrap/bootstrap.dart';
import 'package:vikunja_mobile/core/auth/auth_providers.dart';
import 'package:vikunja_mobile/core/auth/web_authenticator.dart';
import 'package:vikunja_mobile/core/db/account_database_files.dart';
import 'package:vikunja_mobile/core/db/open_account_database.dart';
import 'package:vikunja_mobile/core/previous_app/previous_app_record.dart';
import 'package:vikunja_mobile/core/repositories/repository_providers.dart';
import 'package:vikunja_mobile/core/storage/draft_files.dart';
import 'package:vikunja_mobile/core/storage/preferences_store.dart';
import 'package:vikunja_mobile/core/widgets/widget_providers.dart';
import 'package:vikunja_mobile/features/notifications/application/notifications_onboarding.dart';
import 'package:vikunja_mobile/features/onboarding/application/previous_app.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final font = FontLoader('Roboto')
    ..addFont(rootBundle.load('preview/Roboto-Regular.ttf'));
  await font.load();
  await bootstrap(
    overrides: [
      accountDatabaseFilesProvider.overrideWithValue(
        const _BrowserDatabaseFiles(),
      ),
      draftStoreProvider.overrideWithValue(SharedPreferencesStore()),
      widgetsSupportedProvider.overrideWithValue(false),
      notificationsOnboardingProvider.overrideWithBuild((_, _) => true),
      previousAppProvider.overrideWithBuild(
        (_, _) => PreviousAppState(
          record: PreviousAppRecord(server: Uri.parse(Uri.base.origin)),
        ),
      ),
      webAuthenticatorProvider.overrideWithValue(const _PreviewSignIn()),
    ],
  );
}

/// Completes the browser leg of PKCE against the workspace's test account.
final class _PreviewSignIn implements WebAuthenticator {
  const new();

  @override
  Future<Uri> authenticate(Uri url, {required String callbackUrlScheme}) async {
    final origin = Uri.base;
    // Flutter prints 127.0.0.1 locally; Vikunja advertises localhost.
    final localAlias =
        origin.host == '127.0.0.1' &&
        url.origin == origin.replace(host: 'localhost').origin;
    if (url.origin != origin.origin && !localAlias) {
      throw const WebAuthenticationFailed(WebAuthenticationProblem.failed);
    }
    final dio = Dio(BaseOptions(baseUrl: Uri.base.origin));
    try {
      final login = await dio.post<Map<String, dynamic>>(
        '/api/v1/login',
        data: {
          'username': const String.fromEnvironment('E2E_USERNAME'),
          'password': const String.fromEnvironment('E2E_PASSWORD'),
        },
      );
      final token = login.data!['token'] as String;
      final response = await dio.post<Map<String, dynamic>>(
        '/api/v1/oauth/authorize',
        data: url.queryParameters,
        options: Options(headers: {'Authorization': 'Bearer $token'}),
      );
      final callback = response.data!;
      return Uri.parse(callback['redirect_uri'] as String).replace(
        queryParameters: {
          'code': callback['code'] as String,
          'state': callback['state'] as String,
        },
      );
    } finally {
      dio.close();
    }
  }
}

final class _BrowserDatabaseFiles implements AccountDatabaseFiles {
  const new();

  @override
  Future<String> pathFor(String accountId) =>
      throw UnsupportedError('Browser databases have no filesystem path');

  @override
  Future<Directory> uploadsDirectoryFor(String accountId) =>
      throw UnsupportedError('Queued uploads require a device filesystem');

  @override
  Future<void> deleteFor(String accountId) async {
    final name = accountDatabaseName(accountId);
    final storage = await WasmDatabase.probe(
      databaseName: name,
      sqlite3Uri: Uri.base.resolve('sqlite3.wasm'),
      driftWorkerUri: Uri.base.resolve('drift_worker.js'),
    );
    for (final database in storage.existingDatabases) {
      if (database.$2 == name) await storage.deleteDatabase(database);
    }
  }
}
