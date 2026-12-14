import 'dart:io';

import 'package:collection/collection.dart';

/// A multicast group a search is sent to, and the `HOST` value naming it.
typedef SsdpTarget = ({InternetAddress address, int port, String host});

/// The address a search socket binds to and the groups it searches.
typedef SsdpFamily = ({InternetAddress bindAddress, List<SsdpTarget> targets});

/// An IPv4 search, per UPnP Device Architecture 2.0 (section A.4.5): the
/// single group 239.255.255.250:1900.
final ipv4SearchFamily = (
  bindAddress: InternetAddress.anyIPv4,
  targets: <SsdpTarget>[
    (
      address: InternetAddress('239.255.255.250'),
      port: 1900,
      host: '239.255.255.250:1900',
    ),
  ],
);

/// An IPv6 search, per the same section: Link-Local scope FF02::C
/// (mandatory) and Site-Local scope FF05::C (for discovery across subnets).
final ipv6SearchFamily = (
  bindAddress: InternetAddress.anyIPv6,
  targets: <SsdpTarget>[
    (address: InternetAddress('FF02::C'), port: 1900, host: '[FF02::C]:1900'),
    (address: InternetAddress('FF05::C'), port: 1900, host: '[FF05::C]:1900'),
  ],
);

/// The description URL a search response points to, as the device wrote it,
/// or null when the response is to be ignored.
///
/// UDA 1.1 §1.3.3: the status line comes first and only `200 OK` counts, and
/// LOCATION is a single absolute URL; http and https are accepted, any other
/// scheme or a URL with no host is ignored. A LOCATION that does not parse
/// throws [FormatException].
String? searchResponseLocation(List<String> lines) {
  if (lines.isEmpty || !lines.first.contains('200 OK')) return null;

  final locationLine = lines.firstWhereOrNull(
    (line) => line.toUpperCase().startsWith('LOCATION'),
  );
  if (locationLine == null) return null;

  final separatorIndex = locationLine.indexOf(':');
  if (separatorIndex == -1) return null;
  final location = locationLine.substring(separatorIndex + 1).trim();

  final uri = Uri.parse(location);
  if (!{'http', 'https'}.contains(uri.scheme) || uri.host.isEmpty) return null;
  return location;
}
