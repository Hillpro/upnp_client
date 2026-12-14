import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:collection/collection.dart';
import 'package:upnp_client/src/device.dart';
import 'package:upnp_client/src/utils/http_client.dart';
import 'package:upnp_client/src/discovery/m_search.dart';
import 'package:upnp_client/src/discovery/search_channel.dart';
import 'package:upnp_client/src/discovery/ssdp.dart';
import 'package:upnp_client/src/utils/xml_utils.dart';
import 'package:xml/xml.dart';

const _descriptionTimeout = Duration(seconds: 30);

/// How many times a datagram the socket refuses is offered again, and how
/// far apart: a `send()` that returns 0 has queued nothing.
const _sendAttempts = 5;
const _sendRetryDelay = Duration(milliseconds: 20);

/// The SSDP search behind `DeviceDiscoverer`, which documents each member.
///
/// The multicast families are parameters, so tests can point the searches at
/// a loopback socket instead of the network.
class SsdpSearch {
  SsdpSearch({required SsdpFamily ipv4, required SsdpFamily ipv6})
    : _ipv4 = ipv4,
      _ipv6 = ipv6;

  final SsdpFamily _ipv4;
  final SsdpFamily _ipv6;
  final _channels = <SearchChannel>[];
  final _fetchClients = <HttpClient>{};
  final _random = Random();
  final _devices = StreamController<Device>.broadcast();
  final _errors = StreamController<Never>.broadcast();

  Stream<Device> get devices => _devices.stream;

  Stream<Never> get errors => _errors.stream;

  /// The open search socket for [addressType], if any.
  RawDatagramSocket? searchSocket(InternetAddressType addressType) => _channels
      .firstWhereOrNull(
        (channel) => channel.family.bindAddress.type == addressType,
      )
      ?.socket;

  Future<void> start({
    required int port,
    required int multicastHops,
    required List<InternetAddressType> addressTypes,
  }) async {
    final opened = <SearchChannel>[];
    final skipped = <AsyncError>[];
    void reportSkipped() {
      for (var skip in skipped) {
        _emitError(skip.error, skip.stackTrace);
      }
    }

    for (var addressType in addressTypes) {
      final family = switch (addressType) {
        InternetAddressType.IPv4 => _ipv4,
        InternetAddressType.IPv6 => _ipv6,
        _ => null,
      };
      if (family == null) continue;

      // Listed before it is bound, so a stop() during the bind closes it.
      final channel = SearchChannel(
        family,
        port,
        multicastHops,
        onReadable: _receive,
        onError: _emitError,
      );
      _channels.add(channel);
      final failure = await channel.ensureBound();
      // stop() has closed what this call opened.
      if (channel.closed) return;
      if (failure == null) {
        opened.add(channel);
        continue;
      }

      _close(channel);
      if (channel.optional) {
        skipped.add(failure);
        continue;
      }
      opened.forEach(_close);
      reportSkipped();
      Error.throwWithStackTrace(failure.error, failure.stackTrace);
    }

    if (skipped.isEmpty) return;
    if (opened.isEmpty) {
      Error.throwWithStackTrace(skipped.first.error, skipped.first.stackTrace);
    }
    reportSkipped();
  }

  void stop() {
    List.of(_channels).forEach(_close);

    for (var client in _fetchClients) {
      // force: a plain close lets the fetch run on, holding the process open
      // until its deadline.
      client.close(force: true);
    }
    _fetchClients.clear();
  }

  void dispose() {
    stop();
    _devices.close();
    _errors.close();
  }

  /// Emits [device] unless [dispose] has already closed the stream.
  ///
  /// [stop] already drops the result of a fetch in flight; this is the last
  /// guard, since adding to a closed stream throws a `StateError` from a
  /// future nobody holds, which takes the isolate down.
  void _emitDevice(Device device) {
    if (!_devices.isClosed) _devices.add(device);
  }

  /// Reports [error] unless [dispose] has already closed the stream.
  ///
  /// See [_emitDevice] for why the check is needed.
  void _emitError(Object error, StackTrace stack) {
    if (!_errors.isClosed) _errors.addError(error, stack);
  }

  /// Ends [channel] for good. Every way one ends comes through here: a stop,
  /// a failed start rolling back, an IPv6 family given up.
  void _close(SearchChannel channel) {
    channel.close();
    _channels.remove(channel);
  }

  /// Gives every channel its socket before a search: a new one where the
  /// system closed it, and the one a [start] is still binding, waited for.
  /// An IPv6 channel that cannot be bound again is dropped, as [start] skips
  /// one.
  Future<void> _ensureChannelsBound() async {
    for (var channel in List.of(_channels)) {
      final failure = await channel.ensureBound();
      if (failure == null || channel.closed) continue;
      if (channel.optional) _close(channel);
      _emitError(failure.error, failure.stackTrace);
    }
  }

  void _receive(RawDatagramSocket socket) {
    final packet = socket.receive();
    if (packet == null) return;

    final List<String> lines;
    try {
      lines = utf8.decode(packet.data).split('\r\n');
    } on FormatException catch (e, st) {
      _emitError(e, st);
      return;
    }

    // Nobody awaits this future, so whatever escapes it, an Error included,
    // would be an unhandled error that ends the isolate.
    _addDevice(lines).catchError(_emitError);
  }

  Future<void> _addDevice(List<String> lines) async {
    final location = searchResponseLocation(lines);
    if (location == null) return;

    final httpClient = directHttpClient(connectionTimeout: _descriptionTimeout);
    _fetchClients.add(httpClient);
    try {
      // One deadline for the whole fetch. A device that sends headers and then
      // stalls mid-body used to hold this future open forever, and one such
      // device on the network was enough to leak a socket per search.
      final device = await _fetchDevice(
        httpClient,
        location,
      ).timeout(_descriptionTimeout);
      if (_fetchClients.contains(httpClient)) {
        _emitDevice(device);
      }
    } catch (_) {
      // stop() abandoned this fetch: its failure is not news.
      if (!_fetchClients.contains(httpClient)) return;
      rethrow;
    } finally {
      _fetchClients.remove(httpClient);
      // force, or the connection the timeout abandoned stays open: a plain
      // close leaves active connections alone.
      httpClient.close(force: true);
    }
  }

  Future<Device> _fetchDevice(HttpClient httpClient, String location) async {
    final request = await httpClient.getUrl(Uri.parse(location));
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

    try {
      final rootElement = XmlDocument.parse(body).rootElement;
      // UDA 1.1 §2.3: <root> and its <device> are both REQUIRED, so a
      // document without them is reported rather than dropped.
      rootElement.expectName('root');
      final deviceXml = rootElement.upnpElement('device');
      if (deviceXml == null) throw const FormatException('No <device> element');
      return Device.fromXmlTyped(
        deviceXml,
        location,
        rootElement.upnpUri('URLBase'),
      );
    } on FormatException catch (error, stack) {
      Error.throwWithStackTrace(
        FormatException(
          '${error.message} in the description at $location',
          error.source,
          error.offset,
        ),
        stack,
      );
    }
  }

  /// Sends the search on every open channel, those a [start] opens while it
  /// runs included, and reports one whose sockets refused every datagram.
  Future<void> _search(String searchTarget, int mx) async {
    final searched = <SearchChannel>{};
    var sent = 0;
    while (true) {
      final channel = _channels.firstWhereOrNull(
        (channel) => channel.socket != null && !searched.contains(channel),
      );
      if (channel == null) break;
      searched.add(channel);
      sent += await _searchOn(channel, searchTarget, mx);
    }

    // Only the sockets searched on: one that closed has reported its own
    // error, and one opened since was never offered a datagram.
    if (sent == 0 && searched.any((channel) => channel.socket != null)) {
      _emitError(
        const SocketException('No M-SEARCH could be sent'),
        StackTrace.current,
      );
    }
  }

  Future<int> _searchOn(
    SearchChannel channel,
    String searchTarget,
    int mx,
  ) async {
    var sent = 0;
    for (var target in channel.family.targets) {
      final data = utf8.encode(
        mSearchRequest(host: target.host, searchTarget: searchTarget, mx: mx),
      );

      // UDA 1.1 §1.3.2: retransmit 3x with a random delay to avoid flooding.
      for (var i = 0; i < 3; i++) {
        if (channel.socket == null) return sent;
        if (await _send(channel, data, target)) sent++;
        if (i < 2) {
          await Future.delayed(Duration(milliseconds: _random.nextInt(100)));
        }
      }
    }
    return sent;
  }

  /// Sends [data], offering it again while the socket refuses it.
  Future<bool> _send(
    SearchChannel channel,
    List<int> data,
    SsdpTarget target,
  ) async {
    for (var attempt = 1; attempt <= _sendAttempts; attempt++) {
      final socket = channel.socket;
      if (socket == null) return false;
      if (socket.send(data, target.address, target.port) > 0) return true;
      if (attempt < _sendAttempts) await Future.delayed(_sendRetryDelay);
    }
    return false;
  }

  Future<List<Device>> getDevices({
    required Duration timeout,
    String? searchTarget,
  }) async {
    final devices = <Device>{};

    final sub = _devices.stream.listen(devices.add);
    try {
      await _ensureChannelsBound();
      await _search(searchTarget ?? 'upnp:rootdevice', mxFor(timeout));
      await Future.delayed(timeout);
    } finally {
      await sub.cancel();
    }

    return devices.toList();
  }
}
