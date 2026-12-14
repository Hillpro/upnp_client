import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:upnp_client/src/discovery/m_search.dart';
import 'package:upnp_client/src/discovery/ssdp.dart';
import 'package:upnp_client/src/discovery/ssdp_search.dart';
import 'package:upnp_client/upnp_client.dart';

import 'fixtures.dart';

/// A device's SSDP socket on loopback: records every M-SEARCH it receives
/// and, while [answer] is set, replies to each with that payload.
class FakeSsdpDevice {
  FakeSsdpDevice._(this._socket) {
    _socket.listen((event) {
      if (event != RawSocketEvent.read) return;
      final datagram = _socket.receive();
      if (datagram == null) return;
      searches.add(utf8.decode(datagram.data));
      final reply = answer;
      if (reply != null) {
        unawaited(
          sendDatagram(_socket, reply, datagram.address, datagram.port),
        );
      }
    });
  }

  static Future<FakeSsdpDevice> bind(InternetAddress address) async =>
      FakeSsdpDevice._(await RawDatagramSocket.bind(address, 0));

  final RawDatagramSocket _socket;
  final searches = <String>[];
  String? answer;

  SsdpTarget target(String host) =>
      (address: _socket.address, port: _socket.port, host: host);

  void close() => _socket.close();
}

/// Sends [payload] from [socket], offering it again while the socket refuses
/// it.
///
/// [RawDatagramSocket.send] returns a short count when the socket is not
/// yet writable, and the datagram is *not* queued - the call has to be
/// retried or the payload is silently lost. That loss is invisible on an
/// idle machine and intermittent on a loaded CI runner.
Future<void> sendDatagram(
  RawDatagramSocket socket,
  String payload,
  InternetAddress address,
  int port,
) async {
  final data = utf8.encode(payload);
  for (var attempt = 0; attempt < 100; attempt++) {
    if (socket.send(data, address, port) == data.length) return;
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  fail('SSDP payload could not be sent after 100 attempts');
}

/// Marks the running test skipped, and returns true, when this host cannot
/// bind the IPv6 loopback address.
Future<bool> skippedWithoutIpv6Loopback() async {
  try {
    (await RawDatagramSocket.bind(InternetAddress.loopbackIPv6, 0)).close();
    return false;
  } on SocketException {
    markTestSkipped('IPv6 loopback is not available on this host');
    return true;
  }
}

/// A UDP port on [address] that was free a moment ago: the probe socket that
/// found it is closed again.
Future<int> freeUdpPort(InternetAddress address) async {
  final probe = await RawDatagramSocket.bind(address, 0);
  final port = probe.port;
  probe.close();
  return port;
}

/// Starts [search] on [addressTypes] with the defaults `DeviceDiscoverer`
/// passes.
Future<void> startOn(
  SsdpSearch search,
  List<InternetAddressType> addressTypes, {
  int port = 0,
  int multicastHops = 2,
}) => search.start(
  port: port,
  multicastHops: multicastHops,
  addressTypes: addressTypes,
);

/// Binds [port] exclusively, retrying while a socket just closed still holds
/// it: Windows releases the port a moment after the close. Null if it never
/// frees.
Future<RawDatagramSocket?> bindExclusive(
  InternetAddress address,
  int port,
) async {
  for (var attempt = 1; attempt <= 50; attempt++) {
    try {
      return await RawDatagramSocket.bind(address, port, reuseAddress: false);
    } on SocketException {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }
  return null;
}

/// Expects [port] on [address] to be free: no open socket still holds it.
Future<void> expectPortFree(InternetAddress address, int port) async {
  final exclusive = await bindExclusive(address, port);
  expect(exclusive, isNotNull, reason: 'port $port is still bound');
  exclusive?.close();
}

/// Closes [search]'s socket for [type] and waits until the search has seen
/// it: dart:io reports the close on the socket's stream a moment later.
Future<void> closeSocket(SsdpSearch search, InternetAddressType type) async {
  search.searchSocket(type)!.close();
  for (var attempt = 0; attempt < 200; attempt++) {
    if (search.searchSocket(type) == null) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail('the search still holds the socket 2 s after it closed');
}

/// The errors [search] reports from this call on.
List<Object> errorsOf(SsdpSearch search) {
  final errors = <Object>[];
  search.errors.listen(null, onError: errors.add);
  return errors;
}

/// Counts the HTTP clients created in the zone it is installed in.
class CountingHttpOverrides extends HttpOverrides {
  var clients = 0;

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    clients++;
    return super.createHttpClient(context);
  }
}

/// Makes dart:io close [search]'s socket on [loopback] with a send error,
/// then takes its [port], so binding it again fails.
Future<void> closeSocketAndTakeItsPort(
  SsdpSearch search,
  InternetAddress loopback,
  int port,
) async {
  final socket = search.searchSocket(loopback.type)!;
  final sendFailed = search.errors.first.then<void>((_) {}, onError: (_) {});
  socket.send(List.filled(70000, 0), loopback, 9);
  await sendFailed;
  final blocker = await bindExclusive(loopback, port);
  addTearDown(() => blocker?.close());
  expect(blocker, isNotNull, reason: 'the closed socket kept its port');
}

void main() {
  late HttpServer server;
  late int descriptionStatus;
  late Duration descriptionDelay;
  late Completer<void> fetchStarted;
  late String descriptionBody;
  late Map<String, String> descriptionHeaders;
  late FakeSsdpDevice ssdpDevice;
  late SsdpSearch search;

  /// A search bound to loopback that targets [ssdpDevice] only, so no
  /// test sends a datagram onto the network.
  SsdpSearch loopbackSearch() => SsdpSearch(
    ipv4: (
      bindAddress: InternetAddress.loopbackIPv4,
      targets: [ssdpDevice.target('239.255.255.250:1900')],
    ),
    ipv6: (
      bindAddress: InternetAddress.loopbackIPv6,
      targets: [ssdpDevice.target('[FF02::C]:1900')],
    ),
  );

  setUp(() async {
    descriptionStatus = 200;
    descriptionBody = deviceDescriptionXml;
    descriptionHeaders = {};
    descriptionDelay = Duration.zero;
    fetchStarted = Completer<void>();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      if (!fetchStarted.isCompleted) fetchStarted.complete();
      if (descriptionDelay > Duration.zero) {
        await Future<void>.delayed(descriptionDelay);
      }
      try {
        request.response.statusCode = descriptionStatus;
        request.response.headers.contentType = ContentType.parse('text/xml');
        descriptionHeaders.forEach(request.response.headers.set);
        request.response.write(descriptionBody);
        await request.response.close();
      } catch (_) {
        // A delayed reply can outlive the force-close in tearDown, and the
        // write then throws into a handler nobody awaits.
      }
    });

    ssdpDevice = await FakeSsdpDevice.bind(InternetAddress.loopbackIPv4);
    search = loopbackSearch();
    await startOn(search, [InternetAddressType.IPv4]);
  });

  tearDown(() async {
    search.dispose();
    ssdpDevice.close();
    await server.close(force: true);
  });

  String location() =>
      'http://${server.address.address}:${server.port}/desc.xml';

  /// Sends a raw SSDP payload to the search's socket.
  Future<void> sendSsdp(String payload) async {
    final port = search.searchSocket(InternetAddressType.IPv4)!.port;
    final sender = await RawDatagramSocket.bind(
      InternetAddress.loopbackIPv4,
      0,
    );
    try {
      await sendDatagram(sender, payload, InternetAddress.loopbackIPv4, port);
    } finally {
      sender.close();
    }
  }

  /// Sends [payload] until [outcome] settles, then returns what it settled to.
  ///
  /// A datagram the stack accepts can still be dropped while the event loop is
  /// busy, and the loss is invisible: the search never sees the response,
  /// so the future being awaited can no longer complete and the test hangs
  /// until its timeout. Re-sending on an interval turns that into a delay.
  /// Repeats are harmless here because every caller awaits a future that
  /// settles once, such as a stream's `.first`.
  ///
  /// [outcome] is evaluated before the first send, so a `.first` subscription
  /// passed in is already listening when the payload goes out.
  Future<T> sendUntil<T>(String payload, Future<T> outcome) async {
    late T value;
    Object? error;
    StackTrace? stack;
    var settled = false;

    unawaited(
      outcome.then(
        (result) {
          value = result;
          settled = true;
        },
        onError: (Object e, StackTrace st) {
          error = e;
          stack = st;
          settled = true;
        },
      ),
    );

    for (var attempt = 0; !settled && attempt < 40; attempt++) {
      await sendSsdp(payload);
      for (var tick = 0; !settled && tick < 5; tick++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }

    if (!settled) fail('no response to the SSDP payload within 10s');
    if (error != null) Error.throwWithStackTrace(error!, stack!);
    return value;
  }

  String searchResponse({String? locationHeader}) =>
      'HTTP/1.1 200 OK\r\n'
      'CACHE-CONTROL: max-age=1800\r\n'
      'ST: upnp:rootdevice\r\n'
      'USN: uuid:11111111-2222-3333-4444-555555555555::upnp:rootdevice\r\n'
      '${locationHeader ?? 'LOCATION: ${location()}'}\r\n'
      '\r\n';

  test('emits a device for a well-formed M-SEARCH response', () async {
    final device = await sendUntil(searchResponse(), search.devices.first);
    expect(device.description!.friendlyName, 'Living Room');
    expect(device.url, location());
    expect(
      device.urlBase,
      'http://192.168.1.50:8080/base/',
      reason: 'URLBase in the description wins over LOCATION',
    );
    expect(
      device,
      isA<MediaRenderer>(),
      reason: 'discovery builds the typed profile',
    );
    expect((device as MediaRenderer).avTransport, isNotNull);
  });

  test('emits a device whose description uses a namespace prefix', () async {
    // Regression: a prefixed <d:root><d:device> was dropped with no error,
    // although UDA 1.1 §2.2 leaves the prefix free and the schema accepts it.
    descriptionBody = withNamespacePrefix(uda11DescriptionXml, 'd');
    final device = await sendUntil(searchResponse(), search.devices.first);
    expect(device, isA<MediaRenderer>());
    expect(device.description!.friendlyName, 'Kitchen');
    expect(device.urlBase, location());
  });

  test('reports a description nested past the depth limit', () async {
    // Regression: about 2000 levels overflowed the stack and ended the
    // process.
    descriptionBody =
        '<root xmlns="urn:schemas-upnp-org:device-1-0">'
        '${nestedDevicesXml(3000)}</root>';
    await expectLater(
      sendUntil(searchResponse(), search.errors.first),
      throwsA(isA<FormatException>()),
    );
  });

  test('reports a description it cannot read, naming its location', () async {
    // Regression: a document that is not a <root> with a <device>, both
    // REQUIRED by UDA 1.1 §2.3, was dropped without a trace, and one that is
    // not well-formed XML was reported without the URL it came from.
    for (final body in [
      '<root><device></root>',
      '',
      '<html><body>Setup page</body></html>',
      '<root xmlns="urn:schemas-upnp-org:device-1-0"><specVersion/></root>',
    ]) {
      descriptionBody = body;
      await expectLater(
        sendUntil(searchResponse(), search.errors.first),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            endsWith(' in the description at ${location()}'),
          ),
        ),
        reason: 'body "$body"',
      );
    }
  });

  test('reports an error when the description fetch fails', () async {
    // Regression: the body used to be parsed regardless of status, so a 404
    // HTML page surfaced as an XML parse error.
    descriptionStatus = 404;
    descriptionBody = '<!DOCTYPE html><html><body>Not Found</body></html>';

    await expectLater(
      sendUntil(searchResponse(), search.errors.first),
      throwsA(
        isA<Exception>().having(
          (e) => e.toString(),
          'message',
          allOf(contains('404'), isNot(contains('XmlParser'))),
        ),
      ),
    );
  });

  test('reports a LOCATION whose port is out of range', () async {
    // Regression: the fetch threw ArgumentError and ended the process.
    await expectLater(
      sendUntil(
        searchResponse(
          locationHeader: 'LOCATION: http://127.0.0.1:99999/d.xml',
        ),
        search.errors.first,
      ),
      throwsA(isA<ArgumentError>()),
    );
  });

  test(
    'reports an error when the description redirects to a bad port',
    () async {
      // Regression: HttpClient raises ArgumentError, which `on Exception` let
      // out of the unawaited fetch, ending the process.
      descriptionStatus = HttpStatus.found;
      descriptionHeaders = {'location': 'http://127.0.0.1:99999/desc.xml'};

      await expectLater(
        sendUntil(searchResponse(), search.errors.first),
        throwsA(isA<ArgumentError>()),
      );
    },
  );

  test(
    'fetches the description directly when the environment names a proxy',
    () async {
      final proxy = await RecordingProxy.start();
      addTearDown(proxy.close);
      // The listener runs in the zone start() was called in, so the overrides
      // reach the description fetch only if the search starts inside them.
      search.dispose();
      search = loopbackSearch();
      await HttpOverrides.runWithHttpOverrides(
        () => startOn(search, [InternetAddressType.IPv4]),
        proxy,
      );

      final device = await sendUntil(searchResponse(), search.devices.first);
      expect(device.url, location());
      expect(proxy.requests, 0);
    },
  );

  group('getDevices', () {
    const timeout = Duration(milliseconds: 600);

    /// Long enough for the copies to arrive; the tests using it check only
    /// what was sent, and `mxFor` gives it the same MX as [timeout].
    const sendOnlyTimeout = Duration(milliseconds: 200);

    /// The three copies of the M-SEARCH a search sends to [host].
    List<String> copies(
      String host, {
      String searchTarget = 'upnp:rootdevice',
    }) => List.filled(
      3,
      mSearchRequest(
        host: host,
        searchTarget: searchTarget,
        mx: mxFor(timeout),
      ),
    );

    test('sends three M-SEARCH copies laid out per UDA 1.1 §1.3.2', () async {
      await search.getDevices(
        timeout: sendOnlyTimeout,
        searchTarget: 'urn:example-com:device:Probe:1',
      );

      expect(
        ssdpDevice.searches,
        copies(
          '239.255.255.250:1900',
          searchTarget: 'urn:example-com:device:Probe:1',
        ),
      );
    });

    test('searches upnp:rootdevice when given no target', () async {
      await search.getDevices(timeout: sendOnlyTimeout);
      expect(ssdpDevice.searches, copies('239.255.255.250:1900'));
    });

    test(
      'returns a device that answers once, however often it answers',
      () async {
        // The device answers each of the three copies with the same UDN.
        ssdpDevice.answer = searchResponse();
        final devices = await search.getDevices(timeout: timeout);

        expect(ssdpDevice.searches, hasLength(3));
        expect(devices.map((device) => device.url), [location()]);
      },
    );

    test('waits its timeout, and no longer than a margin past it', () async {
      final clock = Stopwatch()..start();
      await search.getDevices(timeout: timeout);
      clock.stop();

      expect(clock.elapsed, greaterThanOrEqualTo(timeout));
      // Two random gaps of under 100 ms sit between the copies; the rest is
      // room for a loaded runner.
      expect(clock.elapsed, lessThan(timeout + const Duration(seconds: 2)));
    });

    test('sets the multicast hops start() was given', () async {
      final hopping = loopbackSearch();
      addTearDown(hopping.dispose);
      await startOn(hopping, [InternetAddressType.IPv4], multicastHops: 5);
      expect(hopping.searchSocket(InternetAddressType.IPv4)!.multicastHops, 5);
    });

    test('searches over IPv6', () async {
      if (await skippedWithoutIpv6Loopback()) return;
      final ipv6Device = await FakeSsdpDevice.bind(
        InternetAddress.loopbackIPv6,
      );
      addTearDown(ipv6Device.close);
      ipv6Device.answer = searchResponse();

      final ipv6Only = SsdpSearch(
        ipv4: ipv4SearchFamily,
        ipv6: (
          bindAddress: InternetAddress.loopbackIPv6,
          targets: [
            ipv6Device.target('[FF02::C]:1900'),
            ipv6Device.target('[FF05::C]:1900'),
          ],
        ),
      );
      addTearDown(ipv6Only.dispose);
      await startOn(ipv6Only, [InternetAddressType.IPv6]);

      final devices = await ipv6Only.getDevices(timeout: timeout);
      expect(ipv6Device.searches, [
        ...copies('[FF02::C]:1900'),
        ...copies('[FF05::C]:1900'),
      ]);
      expect(devices.map((device) => device.url), [location()]);
    });

    test('binds a new socket after a failed send closed the old one', () async {
      // dart:io closes a datagram socket after any send error. Regression:
      // the closed socket was kept, and every later search sent nothing.
      final errors = errorsOf(search);

      await search.getDevices(
        timeout: const Duration(milliseconds: 200),
        searchTarget: 'x' * 70000,
      );
      expect(errors, isNotEmpty);
      expect(errors, everyElement(isA<SocketException>()));
      expect(ssdpDevice.searches, isEmpty);

      await search.getDevices(timeout: const Duration(milliseconds: 200));
      expect(ssdpDevice.searches, hasLength(3));
    });

    test('a socket bound again keeps the zone of start()', () async {
      // Regression: the new socket listened in the zone of the getDevices()
      // call that bound it, so its description fetches lost the
      // HttpOverrides start() ran under.
      final overrides = CountingHttpOverrides();
      search.dispose();
      search = loopbackSearch();
      await HttpOverrides.runWithHttpOverrides(
        () => startOn(search, [InternetAddressType.IPv4]),
        overrides,
      );
      await closeSocket(search, InternetAddressType.IPv4);
      await search.getDevices(timeout: const Duration(milliseconds: 50));

      await sendUntil(searchResponse(), search.devices.first);
      expect(overrides.clients, greaterThan(0));
    });

    test(
      'reports a failed rebind when start() ran in another error zone',
      () async {
        // The bind runs in the zone of start(), and a future's error does not
        // cross into another error zone: a thrown failure would leave
        // getDevices() waiting forever.
        final port = await freeUdpPort(InternetAddress.loopbackIPv4);
        final zoned = loopbackSearch();
        addTearDown(zoned.dispose);
        await runZonedGuarded(
          () => startOn(zoned, [InternetAddressType.IPv4], port: port),
          (error, stack) => fail('uncaught in the zone of start(): $error'),
        );
        await closeSocketAndTakeItsPort(
          zoned,
          InternetAddress.loopbackIPv4,
          port,
        );
        final errors = errorsOf(zoned);

        await zoned
            .getDevices(timeout: const Duration(milliseconds: 50))
            .timeout(
              const Duration(seconds: 5),
              onTimeout: () => fail('getDevices() never resumed'),
            );
        expect(errors, [isA<SocketException>()]);
      },
    );

    test(
      'keeps an IPv4 socket it cannot bind again, reporting it each search',
      () async {
        final port = await freeUdpPort(InternetAddress.loopbackIPv4);
        final blocked = loopbackSearch();
        addTearDown(blocked.dispose);
        await startOn(blocked, [InternetAddressType.IPv4], port: port);
        await closeSocketAndTakeItsPort(
          blocked,
          InternetAddress.loopbackIPv4,
          port,
        );
        final errors = errorsOf(blocked);

        // Two overlapping searches share one bind, so one report.
        await Future.wait([
          blocked.getDevices(timeout: const Duration(milliseconds: 50)),
          blocked.getDevices(timeout: const Duration(milliseconds: 50)),
        ]);
        expect(errors, [isA<SocketException>()]);
        await blocked.getDevices(timeout: const Duration(milliseconds: 50));
        expect(errors, hasLength(2), reason: 'kept, so reported again');
      },
    );

    test(
      'drops an IPv6 socket it cannot bind again, reporting it once',
      () async {
        if (await skippedWithoutIpv6Loopback()) return;
        final ipv6Only = SsdpSearch(
          ipv4: ipv4SearchFamily,
          ipv6: (bindAddress: InternetAddress.loopbackIPv6, targets: []),
        );
        addTearDown(ipv6Only.dispose);
        final port = await freeUdpPort(InternetAddress.loopbackIPv6);
        await startOn(ipv6Only, [InternetAddressType.IPv6], port: port);
        await closeSocketAndTakeItsPort(
          ipv6Only,
          InternetAddress.loopbackIPv6,
          port,
        );
        final errors = errorsOf(ipv6Only);

        // Overlapping searches still give one report.
        await Future.wait([
          ipv6Only.getDevices(timeout: const Duration(milliseconds: 50)),
          ipv6Only.getDevices(timeout: const Duration(milliseconds: 50)),
        ]);
        expect(errors, [isA<SocketException>()]);
        await ipv6Only.getDevices(timeout: const Duration(milliseconds: 50));
        expect(errors, hasLength(1), reason: 'reported once, then dropped');
      },
    );
  });

  group('lifecycle', () {
    test('a dispose mid-fetch is not fatal', () async {
      // Regression: the description fetch is not awaited, so it outlived
      // dispose() and added to a closed controller. The StateError surfaced
      // as an unhandled async error, failing whichever test was running.
      descriptionDelay = const Duration(milliseconds: 300);
      await sendUntil(searchResponse(), fetchStarted.future);

      search.dispose();
      // dispose() aborts the fetch; let it fail inside this test, so the zone
      // catches anything it throws.
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await expectLater(search.devices, emitsDone);
    });

    test('stop() abandons a description fetch in flight', () async {
      // Regression: a stalled fetch ran to its 30 s deadline after stop(),
      // holding the process open, and could still emit a device.
      // A raw socket, not the HttpServer: a server with no reply to write
      // never notices that the client went away.
      final stalled = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final accepted = Completer<Socket>();
      final clientLeft = Completer<void>();
      stalled.listen((connection) {
        if (accepted.isCompleted) return connection.destroy();
        accepted.complete(connection);
        connection.listen(null, onDone: clientLeft.complete);
      });
      addTearDown(() async {
        if (accepted.isCompleted) (await accepted.future).destroy();
        await stalled.close();
      });

      final events = <Object>[];
      search.devices.listen(events.add, onError: events.add);
      search.errors.listen(null, onError: events.add);
      await sendUntil(
        searchResponse(
          locationHeader: 'LOCATION: http://127.0.0.1:${stalled.port}/d.xml',
        ),
        accepted.future,
      );

      search.stop();

      await clientLeft.future.timeout(
        const Duration(seconds: 2),
        onTimeout: () => fail('the fetch connection stayed open after stop()'),
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(events, isEmpty, reason: 'an abandoned fetch is not reported');
    });

    test(
      'a stop() while the search is sending ends getDevices quietly',
      () async {
        // Regression: the search iterated its socket list across its send
        // delays, so a stop() in between threw ConcurrentModificationError out
        // of getDevices and left its listener on the devices stream.
        final pending = search.getDevices(
          timeout: const Duration(milliseconds: 200),
        );
        search.stop();
        await expectLater(pending, completion(isEmpty));
      },
    );

    test(
      'a stop() during start() closes what start() binds after it',
      () async {
        // Regression: start() recorded a socket once its bind completed, so a
        // stop() landing during the bind missed it and it stayed open.
        final port = await freeUdpPort(InternetAddress.loopbackIPv4);
        final stopped = loopbackSearch();
        addTearDown(stopped.dispose);

        final starting = startOn(stopped, [
          InternetAddressType.IPv4,
        ], port: port);
        stopped.stop();
        await starting;

        expect(stopped.searchSocket(InternetAddressType.IPv4), isNull);
        await expectPortFree(InternetAddress.loopbackIPv4, port);
      },
    );

    test('a getDevices() during start() searches on what it binds', () async {
      // start() lists a channel before its bind completes, so the search
      // waits for that bind: a second one would leave a socket nothing closes.
      final port = await freeUdpPort(InternetAddress.loopbackIPv4);
      final starting = loopbackSearch();
      addTearDown(starting.dispose);
      final errors = errorsOf(starting);

      final started = startOn(starting, [InternetAddressType.IPv4], port: port);
      await starting.getDevices(timeout: const Duration(milliseconds: 200));
      await started;

      expect(errors, isEmpty);
      expect(ssdpDevice.searches, hasLength(3));
      starting.stop();
      await expectPortFree(InternetAddress.loopbackIPv4, port);
    });

    test('a stop() during a rebind leaves the later channels closed', () async {
      // Regression: the rebind went on to the next closed channel after the
      // stop, and bound a socket that no stop() or dispose() could reach.
      if (await skippedWithoutIpv6Loopback()) return;
      // A fixed port, so the rebind takes it again rather than a new one.
      final port = await freeUdpPort(InternetAddress.loopbackIPv6);
      final rebinding = loopbackSearch();
      addTearDown(rebinding.dispose);
      await startOn(rebinding, [
        InternetAddressType.IPv4,
        InternetAddressType.IPv6,
      ], port: port);
      await closeSocket(rebinding, InternetAddressType.IPv4);
      await closeSocket(rebinding, InternetAddressType.IPv6);

      final pending = rebinding.getDevices(
        timeout: const Duration(milliseconds: 50),
      );
      rebinding.stop();
      await pending;

      await expectPortFree(InternetAddress.loopbackIPv6, port);
    });

    test('a stop() during a rebind silences its failure', () async {
      // Regression: a rebind that failed after stop() still reported.
      final port = await freeUdpPort(InternetAddress.loopbackIPv4);
      final rebinding = loopbackSearch();
      addTearDown(rebinding.dispose);
      await startOn(rebinding, [InternetAddressType.IPv4], port: port);
      await closeSocketAndTakeItsPort(
        rebinding,
        InternetAddress.loopbackIPv4,
        port,
      );
      final errors = errorsOf(rebinding);

      final pending = rebinding.getDevices(
        timeout: const Duration(milliseconds: 50),
      );
      rebinding.stop();
      await pending;
      expect(errors, isEmpty);
    });

    test('a stop() silences a socket error not yet delivered', () async {
      // Regression: dart:io delivers a send error a moment after the send,
      // and one that a stop() overtook was still reported.
      final errors = errorsOf(search);
      search
          .searchSocket(InternetAddressType.IPv4)!
          .send(List.filled(70000, 0), InternetAddress.loopbackIPv4, 9);
      search.stop();

      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(errors, isEmpty);
    });

    test('stop can be called more than once', () {
      expect(search.stop, returnsNormally);
      expect(search.stop, returnsNormally);
    });

    test('DeviceDiscoverer.dispose closes both streams', () async {
      final public = DeviceDiscoverer();
      public.dispose();
      await expectLater(public.devices, emitsDone);
      await expectLater(public.errors, emitsDone);
    });

    test('skips an unsupported address type', () async {
      final skipping = DeviceDiscoverer();
      addTearDown(skipping.dispose);
      await expectLater(
        skipping.start(addressTypes: [InternetAddressType.unix]),
        completes,
        reason: 'unsupported types are skipped, not fatal',
      );
    });
  });

  group('start', () {
    // Addresses no host holds (RFC 5737 and RFC 3849), so binding them fails.
    final unboundIpv4 = InternetAddress('192.0.2.1');
    final unboundIpv6 = InternetAddress('2001:db8::1');

    test('reports an IPv6 socket it cannot bind, and runs on IPv4', () async {
      final partial = SsdpSearch(
        ipv4: (bindAddress: InternetAddress.loopbackIPv4, targets: []),
        ipv6: (bindAddress: unboundIpv6, targets: []),
      );
      addTearDown(partial.dispose);
      final reported = expectLater(
        partial.errors,
        emitsError(isA<SocketException>()),
      );

      await startOn(partial, [
        InternetAddressType.IPv4,
        InternetAddressType.IPv6,
      ]);

      await reported;
      expect(partial.searchSocket(InternetAddressType.IPv4), isNotNull);
      expect(partial.searchSocket(InternetAddressType.IPv6), isNull);
    });

    test('throws when IPv6 was the only family and cannot bind', () async {
      final ipv6Only = SsdpSearch(
        ipv4: ipv4SearchFamily,
        ipv6: (bindAddress: unboundIpv6, targets: []),
      );
      addTearDown(ipv6Only.dispose);
      await expectLater(
        startOn(ipv6Only, [InternetAddressType.IPv6]),
        throwsA(isA<SocketException>()),
      );
    });

    test('closes what it opened when IPv4 cannot bind', () async {
      if (await skippedWithoutIpv6Loopback()) return;

      final failing = SsdpSearch(
        ipv4: (bindAddress: unboundIpv4, targets: []),
        ipv6: (bindAddress: InternetAddress.loopbackIPv6, targets: []),
      );
      addTearDown(failing.dispose);
      await expectLater(
        startOn(failing, [InternetAddressType.IPv6, InternetAddressType.IPv4]),
        throwsA(isA<SocketException>()),
      );
      expect(failing.searchSocket(InternetAddressType.IPv6), isNull);
    });

    test(
      'a search that ran before a socket opened does not blame it',
      () async {
        // Regression: a getDevices() overlapping start() found no socket yet,
        // sent nothing, then reported the one opened since as refusing it all.
        final late = SsdpSearch(
          ipv4: (bindAddress: InternetAddress.loopbackIPv4, targets: []),
          ipv6: (bindAddress: unboundIpv6, targets: []),
        );
        addTearDown(late.dispose);
        final errors = errorsOf(late);
        final nothingSent = isA<SocketException>().having(
          (error) => error.message,
          'message',
          'No M-SEARCH could be sent',
        );

        final started = startOn(late, [
          InternetAddressType.IPv6,
          InternetAddressType.IPv4,
        ]);
        await late.getDevices(timeout: const Duration(milliseconds: 50));
        await started;
        expect(errors, [isNot(nothingSent)], reason: 'the IPv6 bind only');

        // Searched on, the same socket has no target to send to.
        await late.getDevices(timeout: const Duration(milliseconds: 50));
        expect(errors, [isNot(nothingSent), nothingSent]);
      },
    );

    for (var (name, addressType) in [
      ('IPv4', InternetAddressType.IPv4),
      ('IPv6', InternetAddressType.IPv6),
    ]) {
      test('a stop() silences an $name bind that then fails', () async {
        // Regression: the failure was still reported, or thrown, after stop().
        final unbindable = SsdpSearch(
          ipv4: (bindAddress: unboundIpv4, targets: []),
          ipv6: (bindAddress: unboundIpv6, targets: []),
        );
        addTearDown(unbindable.dispose);
        final errors = errorsOf(unbindable);

        final starting = startOn(unbindable, [addressType]);
        unbindable.stop();
        await expectLater(starting, completes);
        await Future<void>.delayed(Duration.zero);
        expect(errors, isEmpty);
      });
    }

    test('frees the port when the system refuses multicastHops', () async {
      // Regression: the socket was bound, then the setter threw before it was
      // recorded, so nothing could ever close it.
      final port = await freeUdpPort(InternetAddress.anyIPv4);

      final refused = DeviceDiscoverer();
      addTearDown(refused.dispose);
      await expectLater(
        refused.start(
          port: port,
          multicastHops: 300,
          addressTypes: [InternetAddressType.IPv4],
        ),
        throwsA(isA<OSError>()),
      );

      await expectPortFree(InternetAddress.anyIPv4, port);
    });
  });
}
