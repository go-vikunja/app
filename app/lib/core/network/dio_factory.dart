import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:vikunja_api/vikunja_api.dart'
    show BodyCapAdapter, defaultMaxBodyBytes;
import 'package:vikunja_mobile/core/network/network_profile_adapter.dart';
import 'package:vikunja_mobile/core/network/network_profiles.dart';
import 'package:vikunja_mobile/core/network/platform_http_native.dart'
    if (dart.library.js_interop) 'package:vikunja_mobile/core/network/platform_http_web.dart';
import 'package:vikunja_mobile/core/network/request_log_interceptor.dart';

export 'package:vikunja_mobile/core/network/platform_http_native.dart'
    if (dart.library.js_interop) 'package:vikunja_mobile/core/network/platform_http_web.dart';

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
      headers: {if (!kIsWeb) 'User-Agent': userAgent},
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
