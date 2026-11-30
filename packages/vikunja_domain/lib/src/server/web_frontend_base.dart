/// Where the server's web frontend is: the `frontend_url` of `/info` when
/// it is http(s), else the server root; never an http frontend for an https
/// server (a stale `service.publicurl` behind a TLS proxy). As a directory.
Uri webFrontendBase({required Uri serverRoot, Uri? frontendUrl}) {
  final usable =
      frontendUrl != null &&
      (frontendUrl.isScheme('https') ||
          frontendUrl.isScheme('http') && !serverRoot.isScheme('https')) &&
      frontendUrl.host.isNotEmpty;
  final base = usable ? frontendUrl : serverRoot;
  final path = base.path.endsWith('/') ? base.path : '${base.path}/';
  return Uri(
    scheme: base.scheme,
    userInfo: base.userInfo,
    host: base.host,
    port: base.hasPort ? base.port : null,
    path: path,
  );
}
