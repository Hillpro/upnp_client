import 'dart:io';

import 'package:upnp_client/src/device.dart';
import 'package:upnp_client/src/discovery/ssdp.dart';
import 'package:upnp_client/src/discovery/ssdp_search.dart';

/// [DeviceDiscoverer] uses Simple Service Discovery Protocol Based on UDP Multicast (SSDP) to issue searches and find UPnP devices and services.
///
/// You can start the discoverer in either IPv4 or IPv6, or both.
class DeviceDiscoverer {
  final _search = SsdpSearch(ipv4: ipv4SearchFamily, ipv6: ipv6SearchFamily);
  static const _defaultAddressTypes = [
    InternetAddressType.IPv4,
    InternetAddressType.IPv6,
  ];

  /// A stream of discovered UPnP devices.
  Stream<Device> get devices => _search.devices;

  /// A stream of errors occurred during the discovery process.
  /// These errors are not fatal and will not stop the discovery process.
  ///
  /// A failed description fetch is reported here whatever it throws, an
  /// [Error] included, and nowhere else: an app that does not listen never
  /// sees it.
  ///
  /// dart:io closes a search socket after a failed send. The error is
  /// reported here and the next [getDevices] binds a new socket, on the same
  /// port only if [start] was given one; an IPv6 socket that cannot be bound
  /// again is reported once and dropped. A search whose open sockets refused
  /// every datagram reports a [SocketException].
  ///
  /// Typed `Never`: the stream carries error events only, so there is no data
  /// event for it to hold.
  Stream<Never> get errors => _search.errors;

  /// Starts the Discoverer.
  ///
  /// Starts a socket to listen to UPnP devices responses on a given [port]
  /// Listen for all given [InternetAddressType]
  /// By default, a socket will be created for every supported types.
  /// Currently, IP version 4 (IPv4), IP version 6 (IPv6) are supported, and
  /// any other type is skipped.
  ///
  /// IPv6 is optional for a control point (UDA 1.1 §A.2), so an IPv6
  /// socket that cannot be set up is reported on [errors], to listeners
  /// already attached, and skipped. Any other failure, or an IPv6 one when
  /// this call set up nothing else, closes what this call opened and throws.
  ///
  /// The description of each device that answers is fetched in the zone of
  /// this call, so under its `HttpOverrides`, not those of a [getDevices].
  ///
  /// [multicastHops] is handed to the operating system unchecked; a value it
  /// refuses throws its error.
  Future<void> start({
    int port = 0,
    int multicastHops = 2,
    List<InternetAddressType> addressTypes = _defaultAddressTypes,
  }) => _search.start(
    port: port,
    multicastHops: multicastHops,
    addressTypes: addressTypes,
  );

  /// Stops the Discoverer.
  ///
  /// Closes all udp sockets, those a [start] still in progress opens
  /// included, and abandons the description fetches still in flight: their
  /// devices are not emitted and their failures not reported. A socket bind
  /// still in flight that then fails is not reported either, nor a socket
  /// error delivered after this call, and a [start] the bind was part of
  /// completes without throwing.
  void stop() => _search.stop();

  /// Disposes the Discoverer.
  ///
  /// Stops discovery and closes all streams. After calling this,
  /// the discoverer cannot be reused.
  void dispose() => _search.dispose();

  /// Searches for [searchTarget], `upnp:rootdevice` when null, and returns
  /// the devices seen within [timeout].
  ///
  /// The list holds every device seen while the call waits, not only those
  /// answering this search: the search target of a response is not checked,
  /// so a device answering another search, or a non-conforming device, can be
  /// in it. Check the type of each device before relying on it.
  ///
  /// The search's `MX` asks devices to answer within [timeout] less a second
  /// kept for fetching their descriptions, in whole seconds from one to
  /// three; see UDA 1.1 §1.3.2.
  Future<List<Device>> getDevices({
    Duration timeout = const Duration(seconds: 5),
    String? searchTarget,
  }) => _search.getDevices(timeout: timeout, searchTarget: searchTarget);
}
