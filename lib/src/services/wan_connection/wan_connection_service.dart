import 'dart:math';

import 'package:upnp_client/src/services/wan_connection/connection_status_info.dart';
import 'package:upnp_client/src/services/wan_connection/connection_type_info.dart';
import 'package:upnp_client/src/services/wan_connection/nat_rsip_status.dart';
import 'package:upnp_client/src/services/wan_connection/port_mapping.dart';
import 'package:upnp_client/src/services/wan_connection/port_mapping_protocol.dart';
import 'package:upnp_client/src/services/wan_connection/wan_connection_error.dart';
import 'package:upnp_client/src/device.dart';
import 'package:upnp_client/src/service.dart';
import 'package:upnp_client/src/upnp_exception.dart';
import 'package:upnp_client/src/types/data_type_parsers.dart';
import 'package:upnp_client/src/types/type_urn.dart';
import 'package:upnp_client/src/types/upnp_service_type.dart';

/// UDA 1.0 §3.2.2 "Action not authorized". WANIPConnection:2 lists it for
/// every action; UDA 1.1 keeps 606 to 612 reserved for security.
const _actionNotAuthorized = 606;

/// One week, the 604800 of IP:2 §2.5.16.3 and §2.3.16.
const _maxBoundedLeaseSeconds = 7 * 24 * 60 * 60;

/// The behaviour shared by the IGD WAN connection services.
///
/// `WANIPConnection:1` and `WANPPPConnection:1` declare the same connection
/// management and NAT port mapping actions, so both are reachable through this
/// type. Which one a gateway exposes depends on whether its WAN connection is
/// IP or PPP based, and one `WANConnectionDevice` may carry both, so match on
/// this base type rather than on either subclass.
///
/// These services sit two `deviceList` levels below the root device, under
/// `WANDevice` then `WANConnectionDevice`, so [Device.services] and
/// [Device.serviceOfType] on the root never see them.
/// `InternetGatewayDevice.connections` walks those tiers:
///
/// ```dart
/// final connection = gateway.connections.firstOrNull;
/// ```
///
/// It reads as empty on a gateway that skips a tier. [Device.findService]
/// searches the whole subtree regardless of shape, as a fallback for those.
///
/// PPP-specific actions such as `GetLinkLayerMaxBitRates` are not wrapped;
/// reach them with [invokeAction].
///
/// Bare section references below are to WANIPConnection:1; WANPPPConnection:1
/// numbers its equivalents differently.
///
/// A WANIPConnection:2 gateway may refuse any of these actions with UPnP
/// error 606, Action not authorized (IP:2 Table 2-51), when its security policy
/// does not let this control point act on the arguments given. It propagates
/// as [UPnPException], except inside [listPortMappings].
///
/// UDA 1.1 §3.2.1 - `in` arguments are sent in the order the SCPD declares
/// them, so the order of the maps below is significant and must not change.
abstract class WanConnectionService extends Service {
  WanConnectionService.fromXml(super.device, super.xml) : super.fromXml();

  /// The gateway's WAN-side IP address, or null when the response omits it.
  ///
  /// A WANIPConnection:2 gateway that cannot retrieve the address sends an
  /// empty string (IP:2 §2.3.13). Version 1 services state no such rule.
  Future<String?> getExternalIpAddress() async {
    final args = await invokeAction('GetExternalIPAddress', {});
    return args['NewExternalIPAddress'];
  }

  /// The connection type in effect and the types the gateway could take
  /// (§2.4.2).
  ///
  /// The possible types are split on every comma and trimmed, and empty items
  /// are dropped: §2.2.2 defines a comma-separated string with no whitespace
  /// rule, and no type either version 1 service lists carries any.
  /// WANIPConnection:2 types the list as CSV (IP:2 §1.3.2.1), where a
  /// backslash escapes a comma and white space is part of a value. That
  /// escaping is not honoured, so only a vendor-defined type containing a
  /// comma or edge white space reads differently.
  Future<ConnectionTypeInfo> getConnectionTypeInfo() async {
    final args = await invokeAction('GetConnectionTypeInfo', {});
    return ConnectionTypeInfo(
      connectionType: args['NewConnectionType'],
      possibleConnectionTypes: (args['NewPossibleConnectionTypes'] ?? '')
          .split(',')
          .map((type) => type.trim())
          .where((type) => type.isNotEmpty)
          .toList(),
    );
  }

  /// The connection's status, last error and uptime (§2.4.9).
  Future<ConnectionStatusInfo> getStatusInfo() async {
    final args = await invokeAction('GetStatusInfo', {});
    return ConnectionStatusInfo(
      connectionStatus: args['NewConnectionStatus'],
      lastConnectionError: args['NewLastConnectionError'],
      uptime: parseUpnpSeconds(args['NewUptime']),
    );
  }

  /// Whether the gateway performs NAT, and whether RSIP is available
  /// (§2.4.13).
  Future<NatRsipStatus> getNatRsipStatus() async {
    final args = await invokeAction('GetNATRSIPStatus', {});
    return NatRsipStatus(
      rsipAvailable: parseUpnpBool(args['NewRSIPAvailable']),
      natEnabled: parseUpnpBool(args['NewNATEnabled']),
    );
  }

  /// Creates a port mapping, or overwrites one already held by the same
  /// [internalClient] (§2.4.16).
  ///
  /// An empty [remoteHost] is the wildcard, accepting traffic from any source.
  ///
  /// [leaseDuration] is sent in whole seconds, rounded up so that a short
  /// lease never becomes zero. On WANIPConnection:1 and WANPPPConnection:1,
  /// [Duration.zero] requests a permanent mapping (IP:1 §2.2.14). A
  /// WANIPConnection:2 gateway creates no permanent mappings and accepts
  /// leases of 1 to 604800 seconds only (IP:2 §2.3.16, §2.5.16.3), so there
  /// [Duration.zero] is sent as 604800 seconds, one week, which is what the
  /// gateway would grant for zero anyway. Renew such a mapping before it
  /// expires. §2.5.16.3 RECOMMENDS no more than 3600 seconds, so pass an
  /// explicit [leaseDuration] of an hour or less on WANIPConnection:2 rather
  /// than leave a port open for a week after the application stops.
  ///
  /// Throws [RangeError] before sending anything when [externalPort] is
  /// outside 0 to 65535, [internalPort] outside 1 to 65535 (§2.2.17), or
  /// [leaseDuration] negative or above the service's limit: 604800 seconds
  /// on WANIPConnection:2, the `ui4` maximum otherwise.
  ///
  /// Throws [UPnPException] whose [UPnPException.errorCode] is
  /// [WanConnectionError.conflictInMappingEntry] when [externalPort] and
  /// [protocol] are already mapped to a *different* internal client. That
  /// mapping belongs to another host, so this does not delete and retry behind
  /// the caller's back.
  ///
  /// §2.4.16 warns that a version 1 gateway need not support a wildcard
  /// [externalPort], an [internalPort] differing from it, or a non-zero
  /// [leaseDuration]. Each refusal has its own code, and each is recoverable
  /// by retrying with what the gateway will take:
  ///
  /// - [WanConnectionError.wildCardNotPermittedInExtPort] - ask for a specific
  ///   [externalPort] instead of `0`.
  /// - [WanConnectionError.samePortValuesRequired] - set [internalPort] equal
  ///   to [externalPort].
  /// - [WanConnectionError.onlyPermanentLeasesSupported] - retry with
  ///   [Duration.zero].
  /// - [WanConnectionError.wildCardNotPermittedInSrcIp] - [internalClient] was
  ///   empty; name the LAN address to forward to.
  ///
  /// Two gateways insist on the opposite, wanting a wildcard where one was not
  /// given: [WanConnectionError.remoteHostOnlySupportsWildcard] wants
  /// [remoteHost] empty, and
  /// [WanConnectionError.externalPortOnlySupportsWildcard] wants
  /// [externalPort] `0`.
  ///
  /// A v2 gateway reaches this method too, since service types match
  /// version-independently. It never answers 724, 725, 726 or 727 (IP:2
  /// §2.5.16.3), but may answer [WanConnectionError.noPortMapsAvailable],
  /// [WanConnectionError.conflictWithOtherMechanisms] or
  /// [WanConnectionError.wildCardNotPermittedInIntPort]. It may also answer
  /// 606 when this control point is not authorized for the mapping;
  /// IP:2 §2.5.16.2 recommends refusing unauthenticated control points a port
  /// below 1024 or an [internalClient] other than their own address.
  Future<void> addPortMapping({
    required int externalPort,
    required PortMappingProtocol protocol,
    required int internalPort,
    required String internalClient,
    String remoteHost = '',
    bool enabled = true,
    String description = '',
    Duration leaseDuration = Duration.zero,
  }) async {
    RangeError.checkValueInInterval(externalPort, 0, maxUi2, 'externalPort');
    RangeError.checkValueInInterval(internalPort, 1, maxUi2, 'internalPort');
    final leaseSeconds = _leaseSecondsToSend(leaseDuration);
    await invokeAction('AddPortMapping', {
      'NewRemoteHost': remoteHost,
      'NewExternalPort': externalPort,
      'NewProtocol': protocol.wireValue,
      'NewInternalPort': internalPort,
      'NewInternalClient': internalClient,
      'NewEnabled': enabled ? '1' : '0',
      'NewPortMappingDescription': description,
      'NewLeaseDuration': leaseSeconds,
    });
  }

  /// Removes the mapping for [externalPort] and [protocol] (§2.4.17).
  ///
  /// [remoteHost] must match the value the mapping was created with; empty is
  /// the wildcard.
  ///
  /// Throws [RangeError] before sending anything when [externalPort] is
  /// outside 0 to 65535.
  ///
  /// Deleting is not idempotent: a mapping that is already gone, because its
  /// lease ran out or another control point removed it, makes the gateway
  /// answer [WanConnectionError.noSuchEntryInArray], which propagates as a
  /// [UPnPException] like every other fault (§2.4.17.4). A cleanup path that
  /// does not care may catch that code.
  Future<void> deletePortMapping({
    required int externalPort,
    required PortMappingProtocol protocol,
    String remoteHost = '',
  }) async {
    RangeError.checkValueInInterval(externalPort, 0, maxUi2, 'externalPort');
    await invokeAction('DeletePortMapping', {
      'NewRemoteHost': remoteHost,
      'NewExternalPort': externalPort,
      'NewProtocol': protocol.wireValue,
    });
  }

  /// The mapping for [externalPort] and [protocol], or null if there is none
  /// (§2.4.15).
  ///
  /// Throws [RangeError] before sending anything when [externalPort] is
  /// outside 0 to 65535.
  ///
  /// A gateway reports "no such mapping" as
  /// [WanConnectionError.noSuchEntryInArray], which becomes null here. Every
  /// other fault propagates, 606 included (IP:2 §2.5.15.2).
  Future<PortMapping?> getSpecificPortMappingEntry({
    required int externalPort,
    required PortMappingProtocol protocol,
    String remoteHost = '',
  }) async {
    RangeError.checkValueInInterval(externalPort, 0, maxUi2, 'externalPort');
    try {
      final args = await invokeAction('GetSpecificPortMappingEntry', {
        'NewRemoteHost': remoteHost,
        'NewExternalPort': externalPort,
        'NewProtocol': protocol.wireValue,
      });
      return PortMapping.fromArgs(
        args,
        remoteHost: remoteHost,
        externalPort: externalPort,
        protocol: protocol,
      );
    } on UPnPException catch (e) {
      if (e.errorCode == WanConnectionError.noSuchEntryInArray) return null;
      rethrow;
    }
  }

  /// The mapping at [index] in the gateway's table, or null once [index] is
  /// past the end (§2.4.14).
  ///
  /// Throws [RangeError] before sending anything when [index] is outside 0 to
  /// 65535, the range of the `ui2` entry count (§2.2.12).
  ///
  /// The end of the table is reported as
  /// [WanConnectionError.specifiedArrayIndexInvalid], which becomes null here.
  /// Every other fault propagates, 606 included (IP:2 §2.5.14.3).
  Future<PortMapping?> getGenericPortMappingEntry(int index) async {
    RangeError.checkValueInInterval(index, 0, maxUi2, 'index');
    try {
      final args = await invokeAction('GetGenericPortMappingEntry', {
        'NewPortMappingIndex': index,
      });
      return PortMapping.fromArgs(args);
    } on UPnPException catch (e) {
      if (e.errorCode == WanConnectionError.specifiedArrayIndexInvalid) {
        return null;
      }
      rethrow;
    }
  }

  /// Every mapping in the gateway's table that the gateway lets this control
  /// point see, read by walking [getGenericPortMappingEntry] from index 0.
  ///
  /// The table has no length action, so enumeration stops at the first
  /// [WanConnectionError.specifiedArrayIndexInvalid].
  ///
  /// A WANIPConnection:2 gateway answers 606 for an entry this control point
  /// is not authorized to read, typically one held by another host (IP:2
  /// §2.5.14.3). Such an index is skipped and the walk goes on, so on those
  /// gateways the list holds this control point's own entries and whatever
  /// else its policy allows. If every index up to [limit] is refused, that
  /// 606 is thrown.
  ///
  /// Any other fault ends the walk. A gateway that ends the table with some
  /// other fault - some report `501 Action Failed` - surfaces it as a
  /// [UPnPException], and a gateway that never reports the end at all
  /// exhausts [limit] and throws, so a truncated read cannot pass for a
  /// complete one. [getGenericPortMappingEntry] is there to walk the table by
  /// hand when a partial read is what you want.
  ///
  /// The walk is not atomic. A mapping deleted or expiring before the walk
  /// reaches it compacts the table (§2.4.14), so a live entry can be skipped
  /// and, if the gateway inserts one meanwhile, another read twice. Nothing in
  /// the results shows that it happened.
  ///
  /// [limit] is a backstop against a device that answers every index, not a
  /// page size, and refused indices count against it. It sits far above any
  /// real table - `PortMappingNumberOfEntries` is a `ui2` (§2.2.12), so 65535
  /// is the spec ceiling and the walk never goes past it - while still
  /// bounding a broken gateway to a wait rather than an afternoon, since
  /// every index costs a round trip.
  Future<List<PortMapping>> listPortMappings({int limit = 1024}) async {
    final indexCount = min(limit, maxUi2 + 1);
    final mappings = <PortMapping>[];
    UPnPException? firstRefusal;
    for (var index = 0; index < indexCount; index++) {
      final PortMapping? mapping;
      try {
        mapping = await getGenericPortMappingEntry(index);
      } on UPnPException catch (e) {
        if (e.errorCode != _actionNotAuthorized) rethrow;
        firstRefusal ??= e;
        continue;
      }
      if (mapping == null) return mappings;
      mappings.add(mapping);
    }
    if (mappings.isEmpty && firstRefusal != null) throw firstRefusal;
    final refusals = firstRefusal == null
        ? ''
        : ' Some indices were refused with $_actionNotAuthorized.';
    final remedy = indexCount < limit ? 'Walk' : 'Raise limit or walk';
    throw Exception(
      'ERROR: Port mapping table did not end within $indexCount entries; the '
      'gateway never returned ${WanConnectionError.specifiedArrayIndexInvalid} '
      '(SpecifiedArrayIndexInvalid).$refusals $remedy the table with '
      'getGenericPortMappingEntry.',
    );
  }

  int _leaseSecondsToSend(Duration lease) {
    RangeError.checkNotNegative(lease.inMicroseconds, 'leaseDuration');
    final seconds =
        (lease.inMicroseconds + Duration.microsecondsPerSecond - 1) ~/
        Duration.microsecondsPerSecond;
    // WANIPConnection:2 bounded leases; no vendored spec defines a
    // WANPPPConnection:2, so PPP keeps the version 1 rule.
    final bounded =
        standardType == UpnpServiceType.wanIpConnection &&
        typeUrnVersion(type) >= 2;
    if (bounded && seconds == 0) return _maxBoundedLeaseSeconds;
    return RangeError.checkValueInInterval(
      seconds,
      0,
      bounded ? _maxBoundedLeaseSeconds : maxUi4,
      'leaseDuration',
    );
  }
}
