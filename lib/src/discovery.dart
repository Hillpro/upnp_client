import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:upnp_client/src/device.dart';
import 'package:upnp_client/src/utils/http_client.dart';
import 'package:upnp_client/src/utils/m_search.dart';
import 'package:xml/xml.dart';

const _descriptionTimeout = Duration(seconds: 30);

/// [DeviceDiscoverer] uses Simple Service Discovery Protocol Based on UDP Multicast (SSDP) to issue searches and find UPnP devices and services.
///
/// You can start the discoverer in either IPv4 or IPv6, or both.
class DeviceDiscoverer {
  final _sockets = <_SearchSocket>[];
  final _devices = StreamController<Device>.broadcast();
  final _errors = StreamController<Never>.broadcast();
  static const _defaultAddressTypes = [
    InternetAddressType.IPv4,
    InternetAddressType.IPv6,
  ];

  /// A stream of discovered UPnP devices.
  Stream<Device> get devices => _devices.stream;

  /// A stream of errors occurred during the discovery process.
  /// These errors are not fatal and will not stop the discovery process.
  ///
  /// Typed `Never`: the stream carries error events only, so there is no data
  /// event for it to hold.
  Stream<Never> get errors => _errors.stream;

  /// Starts the Discoverer.
  ///
  /// Starts a socket to listen to UPnP devices responses on a given [port]
  /// Listen for all given [InternetAddressType]
  /// By default, a socket will be created for every supported types.
  /// Currently, IP version 4 (IPv4), IP version 6 (IPv6) are supported, and
  /// any other type is skipped.
  Future<void> start({
    int port = 0,
    int multicastHops = 2,
    List<InternetAddressType> addressTypes = _defaultAddressTypes,
  }) async {
    for (var addressType in addressTypes) {
      switch (addressType) {
        case InternetAddressType.IPv4:
          await _createSocket(
            InternetAddress.anyIPv4,
            _ipv4Targets,
            port,
            multicastHops,
          );
        case InternetAddressType.IPv6:
          await _createSocket(
            InternetAddress.anyIPv6,
            _ipv6Targets,
            port,
            multicastHops,
          );
      }
    }
  }

  /// Stops the Discoverer.
  ///
  /// Closes all udp sockets.
  void stop() {
    for (var searchSocket in _sockets) {
      searchSocket.socket.close();
    }
    _sockets.clear();
  }

  /// Disposes the Discoverer.
  ///
  /// Stops discovery and closes all streams. After calling this,
  /// the discoverer cannot be reused.
  void dispose() {
    stop();
    _devices.close();
    _errors.close();
  }

  /// Emits [device] unless [dispose] has already closed the stream.
  ///
  /// The description fetch is not awaited, so it outlives a [dispose] that
  /// lands while it is in flight. Adding then throws a `StateError` from a
  /// future nobody holds, which reaches the zone as an unhandled error and
  /// takes the isolate down. A disposed discoverer drops the event instead.
  void _emitDevice(Device device) {
    if (!_devices.isClosed) _devices.add(device);
  }

  /// Reports [error] unless [dispose] has already closed the stream.
  ///
  /// See [_emitDevice] for why the check is needed.
  void _emitError(Object error, StackTrace stack) {
    if (!_errors.isClosed) _errors.addError(error, stack);
  }

  Future<void> _createSocket(
    InternetAddress bindAddress,
    List<_MulticastTarget> targets,
    int port,
    int multicastHops,
  ) async {
    final socket = await RawDatagramSocket.bind(bindAddress, port);

    // UDA 1.1 §1.3.2: TTL SHOULD default to 2 and SHOULD be configurable.
    socket.multicastHops = multicastHops;
    _sockets.add((socket: socket, targets: targets));

    socket.listen((event) {
      if (event == RawSocketEvent.read) {
        final packet = socket.receive();
        if (packet == null) return;

        final List<String> headers;
        try {
          headers = utf8.decode(packet.data).split('\r\n');
        } on FormatException catch (e, st) {
          _emitError(e, st);
          return;
        }

        // UDA 1.1 §1.3.3: status line is always first; only accept 200 OK responses.
        if (!headers.first.contains('200 OK')) {
          return;
        }

        _addDevice(headers);
      }
    }, onError: _emitError);
  }

  Future<void> _addDevice(List<String> headers) async {
    final locationHeader = headers.firstWhere(
      (element) => element.toUpperCase().startsWith('LOCATION'),
      orElse: () => '',
    );

    if (locationHeader.isEmpty) return;

    final separatorIndex = locationHeader.indexOf(':');
    if (separatorIndex == -1) return;
    final location = locationHeader.substring(separatorIndex + 1).trim();

    final Uri locationUri;
    try {
      locationUri = Uri.parse(location);
    } on FormatException catch (e, st) {
      // A device advertising an unparseable LOCATION is worth reporting, so
      // this stays on the errors stream rather than being dropped quietly.
      _emitError(e, st);
      return;
    }

    // UDA 1.1 §1.3.3: LOCATION must be a single absolute URL.
    // Accept http and https; drop anything else (e.g. malformed or unknown
    // schemes). Uri.parse accepts any port number, HttpClient only 1..65535.
    if (!{'http', 'https'}.contains(locationUri.scheme) ||
        locationUri.host.isEmpty ||
        locationUri.port < 1 ||
        locationUri.port > 65535) {
      return;
    }

    final httpClient = directHttpClient(connectionTimeout: _descriptionTimeout);
    try {
      // One deadline for the whole fetch. A device that sends headers and then
      // stalls mid-body used to hold this future open forever, and one such
      // device on the network was enough to leak a socket per search.
      await _fetchDevice(
        httpClient,
        locationUri,
        location,
      ).timeout(_descriptionTimeout);
    } catch (e, st) {
      // Errors too: nobody awaits this future, so whatever escapes it is an
      // unhandled error that ends the isolate. A redirect to a bad port
      // raises ArgumentError, a description nested too deep StackOverflowError.
      _emitError(e, st);
    } finally {
      // force, or the connection the timeout abandoned stays open: a plain
      // close leaves active connections alone.
      httpClient.close(force: true);
    }
  }

  Future<void> _fetchDevice(
    HttpClient httpClient,
    Uri locationUri,
    String location,
  ) async {
    final request = await httpClient.getUrl(locationUri);
    final response = await request.close();
    final body = await response.transform(utf8.decoder).join();

    // UDA 1.1 §2.11 defines the description response as "200 OK";
    // anything else is an error page rather than XML.
    if (response.statusCode != 200) {
      throw Exception(
        'ERROR: Device description request failed with status '
        '${response.statusCode}: $location',
      );
    }

    final rootElement = XmlDocument.parse(body).rootElement;
    final urlBase = rootElement.getElement('URLBase')?.innerText;
    final deviceXml = rootElement.getElement('device');

    if (deviceXml != null) {
      _emitDevice(Device.fromXmlTyped(deviceXml, location, urlBase));
    }
  }

  Future<void> _search(String searchTarget, int mx) async {
    final random = Random();

    // A copy: stop() or start() can change _sockets during the delays below.
    for (var searchSocket in List.of(_sockets)) {
      final (:socket, :targets) = searchSocket;
      for (var target in targets) {
        final data = utf8.encode(
          mSearchRequest(host: target.host, searchTarget: searchTarget, mx: mx),
        );

        // UDA 1.1 §1.3.2: retransmit 3x with a random delay to avoid flooding.
        for (var i = 0; i < 3; i++) {
          if (!_sockets.contains(searchSocket)) return;
          runZonedGuarded(
            () => socket.send(data, target.address, 1900),
            _emitError,
          );
          if (i < 2) {
            await Future.delayed(Duration(milliseconds: random.nextInt(100)));
          }
        }
      }
    }
  }

  /// Search for UPnP devices matching [searchTarget]
  /// for a given [timeout] time, then returns the list.
  ///
  /// The search's `MX` asks devices to answer within [timeout] less a second
  /// kept for fetching their descriptions, in whole seconds from one to
  /// three; see UDA 1.1 §1.3.2.
  Future<List<Device>> getDevices({
    Duration timeout = const Duration(seconds: 5),
    String? searchTarget,
  }) async {
    final devices = <Device>{};

    final sub = _devices.stream.listen(devices.add);
    try {
      await _search(searchTarget ?? 'upnp:rootdevice', mxFor(timeout));
      await Future.delayed(timeout);
    } finally {
      await sub.cancel();
    }

    return devices.toList();
  }

  /// The multicast targets of an IPv4 search, per UPnP Device Architecture
  /// 2.0 (section A.4.5): the single group 239.255.255.250:1900.
  static final _ipv4Targets = <_MulticastTarget>[
    (address: InternetAddress('239.255.255.250'), host: '239.255.255.250:1900'),
  ];

  /// The multicast targets of an IPv6 search, per the same section:
  /// Link-Local scope FF02::C (mandatory) and Site-Local scope FF05::C (for
  /// discovery across subnets).
  static final _ipv6Targets = <_MulticastTarget>[
    (address: InternetAddress('FF02::C'), host: '[FF02::C]:1900'),
    (address: InternetAddress('FF05::C'), host: '[FF05::C]:1900'),
  ];
}

typedef _MulticastTarget = ({InternetAddress address, String host});

/// A bound socket and the multicast targets its searches go to, kept
/// together so a search never has to work them out from the socket.
typedef _SearchSocket = ({
  RawDatagramSocket socket,
  List<_MulticastTarget> targets,
});
