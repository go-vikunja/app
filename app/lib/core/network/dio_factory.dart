import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:native_dio_adapter/native_dio_adapter.dart';
import 'package:vikunja_api/vikunja_api.dart'
    show BodyCapAdapter, defaultMaxBodyBytes;
import 'package:vikunja_mobile/core/network/close_when_idle_adapter.dart';
import 'package:vikunja_mobile/core/network/network_profile_adapter.dart';
import 'package:vikunja_mobile/core/network/network_profiles.dart';
import 'package:vikunja_mobile/core/network/request_log_interceptor.dart';

final _log = Logger('DioFactory');

const defaultConnectTimeout = Duration(seconds: 10);

/// With [profiles], every request goes through the origin's connection
/// profile, over [httpClientAdapter] or the platform adapter. Every answer
/// is held to a body size, [defaultMaxBodyBytes] unless its request sets
/// another ([BodyCapAdapter]).
Dio createDio({
  required String userAgent,
  HttpClientAdapter? httpClientAdapter,
  NetworkProfiles? profiles,
  bool logRequests = kDebugMode,
  Duration receiveTimeout = const Duration(seconds: 15),
  Duration connectTimeout = defaultConnectTimeout,
}) {
  final transport = httpClientAdapter ?? createPlatformHttpAdapter();
  final dio = Dio(
    BaseOptions(
      connectTimeout: connectTimeout,
      receiveTimeout: receiveTimeout,
      sendTimeout: const Duration(seconds: 15),
      headers: {'User-Agent': userAgent},
      // dart:io copies custom headers to a cross-origin redirect target;
      // no caller follows one.
      followRedirects: false,
    ),
  )..httpClientAdapter = BodyCapAdapter(_withProfiles(transport, profiles));
  if (logRequests) dio.interceptors.add(RequestLogInterceptor());
  return dio;
}

HttpClientAdapter _withProfiles(
  HttpClientAdapter transport,
  NetworkProfiles? profiles,
) => profiles == null ? transport : NetworkProfileAdapter(transport, profiles);

/// Cronet on Android and NSURLSession on iOS honour system proxies, VPNs and
/// user-installed CAs, which dart:io does not on Android.
HttpClientAdapter createPlatformHttpAdapter() =>
    CloseWhenIdleAdapter(_createPlatformHttpAdapter());

HttpClientAdapter _createPlatformHttpAdapter() {
  try {
    return NativeAdapter(
      // Auth handles cookies explicitly and tokens live only in secure
      // storage, so NSURLSession must neither store nor replay cookies.
      createCupertinoConfiguration: () =>
          URLSessionConfiguration.ephemeralSessionConfiguration()
            ..httpShouldSetCookies = false
            ..httpCookieAcceptPolicy =
                NSHTTPCookieAcceptPolicy.NSHTTPCookieAcceptPolicyNever,
      createFallbackAdapter: (error, _) {
        _log.warning(
          'Cronet unavailable, using dart:io instead: ${error.runtimeType}',
        );
        return IOHttpClientAdapter();
      },
    );
  } on Object catch (error) {
    _log.warning(
      'Native HTTP adapter failed, using dart:io instead: '
      '${error.runtimeType}',
    );
    return IOHttpClientAdapter();
  }
}
