String displayHost(Uri uri) {
  final host = uri.host.contains(':') ? '[${uri.host}]' : uri.host;
  return uri.hasPort ? '$host:${uri.port}' : host;
}

/// [displayHost] with the scheme when one of [others] has the same host
/// over the other scheme, on any port and path: an http account and its
/// https twin would read alike, and only the scheme tells which one is
/// unencrypted.
String displayServer(Uri uri, Iterable<Uri> others) {
  final host = uri.host.toLowerCase();
  final alike = others.any(
    (other) => other.host.toLowerCase() == host && other.scheme != uri.scheme,
  );
  return alike ? '${uri.scheme}://${displayHost(uri)}' : displayHost(uri);
}

String? displaySubPath(Uri uri) {
  final path = uri.path;
  return path.isEmpty || path == '/' ? null : path;
}
