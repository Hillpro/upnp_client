import 'package:upnp_client/src/utils/diagnostics.dart';

/// The connection type of a WAN connection, and the types it could take.
///
/// Returned by `GetConnectionTypeInfo`. Section references are to
/// WANIPConnection:1.
///
/// Both fields hold the gateway's own strings, because the value set is not
/// fixed: WANPPPConnection:1 lists different types in its Table 1.1, and
/// WANIPConnection:2 §2.3.3 admits vendor-defined ones.
class ConnectionTypeInfo {
  /// The type in effect, one of [possibleConnectionTypes] (§2.2.1).
  ///
  /// On a WANIPConnection that is `Unconfigured`, `IP_Routed` or `IP_Bridged`
  /// (Table 1.1): `IP_Routed` is a gateway routing between LAN and WAN, the
  /// NAT case, and `IP_Bridged` an Ethernet bridge whose routing is done at
  /// the far end of the WAN link.
  final String? connectionType;

  /// The types this modem and link support (§2.2.2).
  final List<String> possibleConnectionTypes;

  const ConnectionTypeInfo({
    required this.connectionType,
    required this.possibleConnectionTypes,
  });

  @override
  String toString() => buildDescription(runtimeType, describeFields());

  Map<String, dynamic> describeFields() => {
    'connectionType': connectionType,
    'possibleConnectionTypes': possibleConnectionTypes,
  };
}
