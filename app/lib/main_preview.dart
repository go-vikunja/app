import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:vikunja_mobile/bootstrap/bootstrap.dart';
import 'package:vikunja_mobile/core/auth/auth_providers.dart';
import 'package:vikunja_mobile/core/auth/web_authenticator.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized().ensureSemantics();
  final font = FontLoader('Roboto')
    ..addFont(rootBundle.load('preview/Roboto-Regular.ttf'));
  await font.load();
  await bootstrap(
    overrides: [
      webAuthenticatorProvider.overrideWithValue(const _PreviewSignIn()),
    ],
  );
}

/// Completes the browser leg of PKCE against the workspace's test account.
final class _PreviewSignIn implements WebAuthenticator {
  const new();

  @override
  Future<Uri> authenticate(Uri url, {required String callbackUrlScheme}) async {
    if (url.origin != Uri.base.origin) {
      throw const WebAuthenticationFailed(WebAuthenticationProblem.failed);
    }
    final dio = Dio(BaseOptions(baseUrl: Uri.base.origin));
    try {
      final login = await dio.post<Map<String, dynamic>>(
        '/api/v1/login',
        data: {
          'username': const String.fromEnvironment('PREVIEW_USER'),
          'password': const String.fromEnvironment('PREVIEW_PASSWORD'),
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
