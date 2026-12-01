import 'package:vikunja_domain/vikunja_domain.dart';

/// No connection could be opened, so nothing reached the server: an online
/// write's text says it needs a connection. A `NetworkFailure` without a
/// cause may have been delivered (`mayHaveApplied`).
const offline = NetworkFailure(
  NetworkProblem.unreachable,
  cause: 'connection refused',
);

/// Cronet's word for a connection that broke on the way, as on a switch
/// from Wi-Fi to mobile data: the server may have made the change.
const connectionReset = NetworkFailure(
  NetworkProblem.unreachable,
  cause: 'net::ERR_CONNECTION_RESET',
);
