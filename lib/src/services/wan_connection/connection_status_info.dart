import 'package:upnp_client/src/utils/diagnostics.dart';

/// The connection status of a WAN connection.
///
/// Returned by `GetStatusInfo`. Section references are to
/// WANIPConnection:1.
class ConnectionStatusInfo {
  /// On WANIPConnection:1, one of `Unconfigured`, `Connecting`, `Connected`,
  /// `PendingDisconnect`, `Disconnecting` or `Disconnected` (§2.2.3,
  /// Table 1.2). WANPPPConnection:1 adds `Authenticating` (its Table 1.2), and
  /// WANIPConnection:2 allows vendor-defined values (IP:2 Table 2-4), so
  /// expect others.
  final String? connectionStatus;

  /// The most recent connection error, `ERROR_NONE` when there was none
  /// (§2.2.5, Table 1.3). WANPPPConnection:1 adds PPP-specific values such as
  /// `ERROR_AUTHENTICATION_FAILURE` (its Table 1.3).
  final String? lastConnectionError;

  /// How long the connection has been up (§2.2.4).
  final Duration? uptime;

  const ConnectionStatusInfo({
    required this.connectionStatus,
    required this.lastConnectionError,
    required this.uptime,
  });

  @override
  String toString() => buildDescription(runtimeType, describeFields());

  Map<String, dynamic> describeFields() => {
    'connectionStatus': connectionStatus,
    'lastConnectionError': lastConnectionError,
    'uptime': uptime,
  };
}
