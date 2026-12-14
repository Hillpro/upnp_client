// Blanket suppression, tests only: this file reads XML through xml's
// deprecated `namespace` argument (see pubspec.yaml). Safe to widen here
// because it cannot hide this package's own deprecations, which report under
// the separate `deprecated_member_use_from_same_package` name. lib/ keeps
// line-level ignores, where an unrelated deprecation must still surface.
// ignore_for_file: deprecated_member_use

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:upnp_client/upnp_client.dart';
import 'package:xml/xml.dart';

import 'fixtures.dart';

const _soapNs = 'http://schemas.xmlsoap.org/soap/envelope/';
const _igdNs = 'urn:schemas-upnp-org:service:WANIPConnection:1';

/// A single reply from the fake gateway.
typedef Reply = ({int status, String body});

/// Builds a device description whose only connection service has [serviceType].
String gatewayWith(String serviceType) => igdDescriptionXml.replaceFirst(
  'urn:schemas-upnp-org:service:WANIPConnection:1',
  serviceType,
);

void main() {
  late HttpServer server;
  late List<String> bodies;
  late List<String?> soapActions;
  late List<String> paths;
  late void Function(HttpRequest) respond;
  late Device gateway;

  /// Parses the device description against the fake server's address.
  Device parseGateway([String? xml]) {
    final base = 'http://${server.address.address}:${server.port}/gw/';
    final root = XmlDocument.parse(xml ?? igdDescriptionXml).rootElement;
    return Device.fromXml(root.getElement('device')!, base, base);
  }

  setUp(() async {
    bodies = [];
    soapActions = [];
    paths = [];
    respond = (r) => r.response.close();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      bodies.add(await utf8.decoder.bind(request).join());
      soapActions.add(request.headers.value('soapaction'));
      paths.add(request.uri.path);
      respond(request);
    });
    gateway = parseGateway();
  });

  tearDown(() => server.close(force: true));

  String soapResponse(String inner) =>
      '''
<?xml version="1.0"?>
<s:Envelope xmlns:s="$_soapNs" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">
  <s:Body>$inner</s:Body>
</s:Envelope>''';

  /// A SOAP fault carrying [errorCode], as a gateway returns with HTTP 500.
  String soapFault(int errorCode) =>
      '''
<?xml version="1.0"?>
<s:Envelope xmlns:s="$_soapNs" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">
  <s:Body>
    <s:Fault>
      <faultcode>s:Client</faultcode>
      <faultstring>UPnPError</faultstring>
      <detail>
        <UPnPError xmlns="urn:schemas-upnp-org:control-1-0">
          <errorCode>$errorCode</errorCode>
          <errorDescription>Error $errorCode</errorDescription>
        </UPnPError>
      </detail>
    </s:Fault>
  </s:Body>
</s:Envelope>''';

  /// Replies to the nth request with whatever [reply] returns for n.
  void replyByIndex(Reply Function(int index) reply) {
    var index = 0;
    respond = (r) {
      final response = reply(index++);
      r.response.statusCode = response.status;
      r.response.headers.contentType = ContentType.parse('text/xml');
      r.response.write(response.body);
      r.response.close();
    };
  }

  void reply(int status, String body) =>
      replyByIndex((_) => (status: status, body: body));

  /// An empty success response for an action with no `out` arguments.
  void replyEmpty(String action) =>
      reply(200, soapResponse('<u:${action}Response xmlns:u="$_igdNs"/>'));

  Reply entry({
    String remoteHost = '',
    String externalPort = '8080',
    String protocol = 'TCP',
    String internalPort = '9090',
    String internalClient = '192.168.1.10',
    String enabled = '1',
    String description = 'mapping',
    String lease = '0',
  }) => (
    status: 200,
    body: soapResponse('''
<u:GetGenericPortMappingEntryResponse xmlns:u="$_igdNs">
  <NewRemoteHost>$remoteHost</NewRemoteHost>
  <NewExternalPort>$externalPort</NewExternalPort>
  <NewProtocol>$protocol</NewProtocol>
  <NewInternalPort>$internalPort</NewInternalPort>
  <NewInternalClient>$internalClient</NewInternalClient>
  <NewEnabled>$enabled</NewEnabled>
  <NewPortMappingDescription>$description</NewPortMappingDescription>
  <NewLeaseDuration>$lease</NewLeaseDuration>
</u:GetGenericPortMappingEntryResponse>'''),
  );

  /// The action element of the nth captured request.
  XmlElement sentAction(int index) => XmlDocument.parse(
    bodies[index],
  ).rootElement.getElement('Body', namespace: _soapNs)!.childElements.single;

  /// The name and value of every argument of the nth captured request, in
  /// the order sent.
  List<(String, String)> sentArguments(int index) => [
    for (final argument in sentAction(index).childElements)
      (argument.name.local, argument.innerText),
  ];

  WanConnectionService connection() =>
      gateway.findService<WanConnectionService>()!;

  /// Expects [call] to throw [RangeError] before any request is sent.
  Future<void> expectRefusedBeforeSending(Future<Object?> call) async {
    await expectLater(call, throwsRangeError);
    expect(bodies, isEmpty, reason: 'nothing reaches the gateway');
  }

  /// Fails unless [listPortMappings] gave up after [entries] indices.
  Matcher throwsUnendedTable(int entries) => throwsA(
    isA<Exception>().having(
      (e) => e.toString(),
      'message',
      contains('did not end within $entries entries'),
    ),
  );

  /// Expects [call] to fail with a [UPnPException] carrying [errorCode].
  Future<void> expectFault(
    Future<Object?> call,
    int errorCode, {
    String? reason,
  }) => expectLater(
    call,
    throwsA(
      isA<UPnPException>().having((e) => e.errorCode, 'errorCode', errorCode),
    ),
    reason: reason,
  );

  group('service typing', () {
    test('WANIPConnection maps to the typed subclass', () {
      expect(connection(), isA<WanIpConnectionService>());
    });

    test('the connection service is not on the root device', () {
      // IGD:1 §2.2 nests it under WANDevice then WANConnectionDevice, so the
      // root-scoped accessors cannot reach it.
      expect(
        gateway.services.whereType<WanConnectionService>(),
        isEmpty,
        reason: 'only Layer3Forwarding sits on the root device',
      );
      expect(gateway.findService<WanConnectionService>(), isNotNull);
    });

    test('WANPPPConnection maps to the PPP subclass', () {
      gateway = parseGateway(
        gatewayWith('urn:schemas-upnp-org:service:WANPPPConnection:1'),
      );
      expect(connection(), isA<WanPppConnectionService>());
    });

    test('both connection services share the base type', () {
      final ppp = parseGateway(
        gatewayWith('urn:schemas-upnp-org:service:WANPPPConnection:1'),
      ).findService<WanConnectionService>();
      expect(ppp, isA<WanPppConnectionService>());
      expect(connection(), isA<WanIpConnectionService>());
    });

    test('a v2 gateway maps to the same type', () {
      // Service types match version-independently, so IGD:2 devices land here.
      gateway = parseGateway(
        gatewayWith('urn:schemas-upnp-org:service:WANIPConnection:2'),
      );
      expect(connection(), isA<WanIpConnectionService>());
    });
  });

  group('PortMappingProtocol', () {
    test('serialises uppercase, as the allowedValueList requires', () {
      // Table 1.4 permits only TCP and UDP; Dart's `name` is lowercase.
      expect(PortMappingProtocol.tcp.wireValue, 'TCP');
      expect(PortMappingProtocol.udp.wireValue, 'UDP');
    });

    test('parses either case from a device', () {
      expect(PortMappingProtocol.tryParse('TCP'), PortMappingProtocol.tcp);
      expect(PortMappingProtocol.tryParse('udp'), PortMappingProtocol.udp);
    });

    test('parses a padded value from a device', () {
      expect(PortMappingProtocol.tryParse(' TCP\n'), PortMappingProtocol.tcp);
    });

    test('returns null for a value outside the allowed list', () {
      expect(PortMappingProtocol.tryParse('SCTP'), isNull);
      expect(PortMappingProtocol.tryParse(''), isNull);
      expect(PortMappingProtocol.tryParse(null), isNull);
    });
  });

  // WANIPConnection:1 §3: both ports are ui2 and the lease a ui4.
  group('PortMapping.fromArgs integers', () {
    PortMapping mappingWith(String port, {String lease = '0'}) =>
        PortMapping.fromArgs({
          'NewExternalPort': port,
          'NewInternalPort': port,
          'NewLeaseDuration': lease,
        });

    test('read the ports as ui2, keeping the 0 wildcard', () {
      expect(mappingWith('0').externalPort, 0);
      expect(mappingWith(' 8080 ').internalPort, 8080);
      for (final raw in ['65536', '-1', '0x1F', '+80']) {
        final mapping = mappingWith(raw);
        expect(mapping.externalPort, isNull, reason: raw);
        expect(mapping.internalPort, isNull, reason: raw);
      }
    });

    test('read the lease as ui4 seconds', () {
      expect(mappingWith('1', lease: '0').leaseDuration, Duration.zero);
      expect(mappingWith('1', lease: '-5').leaseDuration, isNull);
    });
  });

  group('addPortMapping', () {
    setUp(() => replyEmpty('AddPortMapping'));

    // WANIPConnection:1 Table 16 fixes this order, and UDA 1.1 §3.2.1 makes
    // it normative. Every value differs from its default and from the other
    // port, so a swapped or ignored parameter cannot pass.
    Future<void> addDistinctMapping() => connection().addPortMapping(
      externalPort: 8080,
      protocol: PortMappingProtocol.udp,
      internalPort: 9090,
      internalClient: '192.168.1.10',
      remoteHost: '203.0.113.5',
      enabled: false,
      description: 'my mapping',
      leaseDuration: const Duration(minutes: 2),
    );

    const distinctMappingArguments = [
      ('NewRemoteHost', '203.0.113.5'),
      ('NewExternalPort', '8080'),
      ('NewProtocol', 'UDP'),
      ('NewInternalPort', '9090'),
      ('NewInternalClient', '192.168.1.10'),
      ('NewEnabled', '0'),
      ('NewPortMappingDescription', 'my mapping'),
      ('NewLeaseDuration', '120'),
    ];

    test('sends every in argument with its value, in SCPD order', () async {
      await addDistinctMapping();
      expect(sentAction(0).name.local, 'AddPortMapping');
      expect(sentArguments(0), distinctMappingArguments);
    });

    test('sends the same arguments to a PPP connection', () async {
      const pppNs = 'urn:schemas-upnp-org:service:WANPPPConnection:1';
      gateway = parseGateway(gatewayWith(pppNs));
      await addDistinctMapping();
      expect(sentArguments(0), distinctMappingArguments);
      expect(soapActions.single, '"$pppNs#AddPortMapping"');
    });

    test(
      'defaults to a wildcard host, enabled, and a permanent lease',
      () async {
        await connection().addPortMapping(
          externalPort: 8080,
          protocol: PortMappingProtocol.tcp,
          internalPort: 9090,
          internalClient: '192.168.1.10',
        );
        final action = sentAction(0);
        expect(action.getElement('NewRemoteHost')!.innerText, isEmpty);
        expect(action.getElement('NewEnabled')!.innerText, '1');
        expect(action.getElement('NewLeaseDuration')!.innerText, '0');
      },
    );

    group('lease', () {
      Future<void> addWithLease(Duration lease) => connection().addPortMapping(
        externalPort: 8080,
        protocol: PortMappingProtocol.tcp,
        internalPort: 9090,
        internalClient: '192.168.1.10',
        leaseDuration: lease,
      );

      String sentLease() =>
          sentAction(0).getElement('NewLeaseDuration')!.innerText;

      test('rounds a fraction of a second up, never down to 0', () async {
        // 0 is a permanent mapping on :1, the opposite of a short lease.
        for (final (millis, sent) in [(900, '1'), (1500, '2')]) {
          bodies.clear();
          await addWithLease(Duration(milliseconds: millis));
          expect(sentLease(), sent, reason: '$millis ms');
        }
      });

      test('refuses a negative lease without sending it', () async {
        await expectRefusedBeforeSending(
          addWithLease(const Duration(milliseconds: -500)),
        );
      });

      test('accepts the ui4 maximum on :1 and refuses more', () async {
        await addWithLease(const Duration(seconds: 4294967295));
        expect(sentLease(), '4294967295');
        bodies.clear();
        await expectRefusedBeforeSending(
          addWithLease(const Duration(seconds: 4294967296)),
        );
      });

      group('on WANIPConnection:2', () {
        // IP:2 §2.5.16.3: a control point MUST send 1 to 604800 seconds, and
        // §2.3.16 has the gateway read 0 as 604800.
        setUp(() {
          gateway = parseGateway(
            gatewayWith('urn:schemas-upnp-org:service:WANIPConnection:2'),
          );
        });

        test('sends a zero lease as one week', () async {
          await addWithLease(Duration.zero);
          expect(sentLease(), '604800');
        });

        test('sends a lease within the range unchanged', () async {
          await addWithLease(const Duration(hours: 1));
          expect(sentLease(), '3600');
        });

        test('accepts one week and refuses a second more', () async {
          await addWithLease(const Duration(seconds: 604800));
          expect(sentLease(), '604800');
          bodies.clear();
          await expectRefusedBeforeSending(
            addWithLease(const Duration(seconds: 604801)),
          );
        });
      });

      test('a PPP service keeps the version 1 rule', () async {
        // No vendored spec defines WANPPPConnection:2.
        gateway = parseGateway(
          gatewayWith('urn:schemas-upnp-org:service:WANPPPConnection:2'),
        );
        await addWithLease(Duration.zero);
        expect(sentLease(), '0');
      });
    });

    group('port ranges', () {
      Future<void> addWithPorts({int external = 8080, int internal = 9090}) =>
          connection().addPortMapping(
            externalPort: external,
            protocol: PortMappingProtocol.tcp,
            internalPort: internal,
            internalClient: '192.168.1.10',
          );

      test('refuses an external port outside ui2 without sending', () async {
        await expectRefusedBeforeSending(addWithPorts(external: -1));
        await expectRefusedBeforeSending(addWithPorts(external: 65536));
      });

      test('keeps the external port wildcard 0', () async {
        await addWithPorts(external: 0);
        expect(sentAction(0).getElement('NewExternalPort')!.innerText, '0');
      });

      test('refuses internal port 0, which §2.2.17 forbids', () async {
        await expectRefusedBeforeSending(addWithPorts(internal: 0));
        await expectRefusedBeforeSending(addWithPorts(internal: 65536));
      });

      test('accepts both ends of the internal port range', () async {
        await addWithPorts(internal: 1);
        await addWithPorts(internal: 65535);
        expect(bodies, hasLength(2));
      });
    });

    test('resolves the nested controlURL against the base', () async {
      await connection().addPortMapping(
        externalPort: 1,
        protocol: PortMappingProtocol.tcp,
        internalPort: 1,
        internalClient: '192.168.1.10',
      );
      expect(paths.single, '/gw/WANIPConn/control');
      expect(soapActions.single, '"$_igdNs#AddPortMapping"');
    });

    test(
      'propagates a conflict instead of deleting the other mapping',
      () async {
        // 718 means the port belongs to a different internal client. Deleting
        // and retrying would hijack another host's mapping.
        reply(500, soapFault(718));
        await expectFault(
          connection().addPortMapping(
            externalPort: 8080,
            protocol: PortMappingProtocol.tcp,
            internalPort: 9090,
            internalClient: '192.168.1.10',
          ),
          WanConnectionError.conflictInMappingEntry,
        );
        expect(bodies, hasLength(1), reason: 'no silent retry');
      },
    );

    test('propagates a lease refusal', () async {
      reply(500, soapFault(725));
      await expectFault(
        connection().addPortMapping(
          externalPort: 8080,
          protocol: PortMappingProtocol.tcp,
          internalPort: 9090,
          internalClient: '192.168.1.10',
          leaseDuration: const Duration(minutes: 5),
        ),
        WanConnectionError.onlyPermanentLeasesSupported,
      );
    });

    // Every code AddPortMapping can answer with, asserted against the literal
    // the spec publishes rather than derived from the constant - a typo in the
    // constant would otherwise be invisible. 715, 716, 726 and 727 were absent
    // when this package was audited, which mattered because §2.4.16 warns
    // about exactly the cases 716 and 727 report.
    test('surfaces every AddPortMapping code with its spec number', () async {
      const expected = {
        715: WanConnectionError.wildCardNotPermittedInSrcIp,
        716: WanConnectionError.wildCardNotPermittedInExtPort,
        718: WanConnectionError.conflictInMappingEntry,
        724: WanConnectionError.samePortValuesRequired,
        725: WanConnectionError.onlyPermanentLeasesSupported,
        726: WanConnectionError.remoteHostOnlySupportsWildcard,
        727: WanConnectionError.externalPortOnlySupportsWildcard,
        // WANIPConnection:2 adds these three, and version-independent
        // matching brings a v2 gateway through this same method.
        728: WanConnectionError.noPortMapsAvailable,
        729: WanConnectionError.conflictWithOtherMechanisms,
        732: WanConnectionError.wildCardNotPermittedInIntPort,
      };

      for (final entry in expected.entries) {
        expect(entry.value, entry.key, reason: 'constant value');
        reply(500, soapFault(entry.key));
        await expectFault(
          connection().addPortMapping(
            externalPort: 8080,
            protocol: PortMappingProtocol.tcp,
            internalPort: 9090,
            internalClient: '192.168.1.10',
          ),
          entry.key,
          reason: 'code ${entry.key}',
        );
      }
    });

    test('the enumeration codes keep their spec numbers', () {
      // These two are load-bearing: 713 ends a table walk and 714 means "no
      // such mapping", and both are turned into null rather than an exception.
      expect(WanConnectionError.specifiedArrayIndexInvalid, 713);
      expect(WanConnectionError.noSuchEntryInArray, 714);
    });
  });

  group('deletePortMapping', () {
    test('sends the three identifying arguments, in order', () async {
      replyEmpty('DeletePortMapping');
      await connection().deletePortMapping(
        externalPort: 8080,
        protocol: PortMappingProtocol.udp,
        remoteHost: '203.0.113.5',
      );
      expect(sentArguments(0), [
        ('NewRemoteHost', '203.0.113.5'),
        ('NewExternalPort', '8080'),
        ('NewProtocol', 'UDP'),
      ]);
    });

    test('defaults to the wildcard host and sends TCP uppercase', () async {
      replyEmpty('DeletePortMapping');
      await connection().deletePortMapping(
        externalPort: 8080,
        protocol: PortMappingProtocol.tcp,
      );
      expect(sentArguments(0), [
        ('NewRemoteHost', ''),
        ('NewExternalPort', '8080'),
        ('NewProtocol', 'TCP'),
      ]);
    });

    test('propagates 714 for a mapping already gone, and 606', () async {
      // Unlike the lookup, delete does not turn 714 into a quiet success.
      for (final code in [WanConnectionError.noSuchEntryInArray, 606]) {
        reply(500, soapFault(code));
        await expectFault(
          connection().deletePortMapping(
            externalPort: 8080,
            protocol: PortMappingProtocol.tcp,
          ),
          code,
        );
      }
    });

    test('refuses a port outside ui2 without sending', () async {
      await expectRefusedBeforeSending(
        connection().deletePortMapping(
          externalPort: 99999,
          protocol: PortMappingProtocol.tcp,
        ),
      );
    });
  });

  group('getGenericPortMappingEntry', () {
    test('parses a full entry', () async {
      replyByIndex((_) => entry(lease: '3600', remoteHost: '203.0.113.5'));
      final mapping = await connection().getGenericPortMappingEntry(0);
      expect(mapping!.remoteHost, '203.0.113.5');
      expect(mapping.externalPort, 8080);
      expect(mapping.protocol, PortMappingProtocol.tcp);
      expect(mapping.internalPort, 9090);
      expect(mapping.internalClient, '192.168.1.10');
      expect(mapping.enabled, isTrue);
      expect(mapping.description, 'mapping');
      expect(mapping.leaseDuration, const Duration(hours: 1));
    });

    test('sends the index as the only argument', () async {
      replyByIndex((_) => entry());
      await connection().getGenericPortMappingEntry(7);
      expect(sentAction(0).getElement('NewPortMappingIndex')!.innerText, '7');
    });

    test('refuses an index outside ui2 without sending', () async {
      // PortMappingNumberOfEntries is a ui2 (§2.2.12).
      await expectRefusedBeforeSending(
        connection().getGenericPortMappingEntry(-1),
      );
      await expectRefusedBeforeSending(
        connection().getGenericPortMappingEntry(65536),
      );
    });

    test('returns null past the end of the table', () async {
      // 713 SpecifiedArrayIndexInvalid is how a gateway ends an enumeration.
      reply(500, soapFault(713));
      expect(await connection().getGenericPortMappingEntry(99), isNull);
    });

    test('propagates any other fault', () async {
      reply(500, soapFault(501));
      await expectLater(
        connection().getGenericPortMappingEntry(0),
        throwsA(isA<UPnPException>()),
      );
    });

    test('reads a permanent lease as zero, not null', () async {
      replyByIndex((_) => entry(lease: '0'));
      final mapping = await connection().getGenericPortMappingEntry(0);
      expect(mapping!.leaseDuration, Duration.zero);
    });

    test('leaves a malformed port null rather than reading it as 0', () async {
      // 0 is the wildcard external port, so a fallback of 0 would invent a
      // different mapping than the device described.
      replyByIndex((_) => entry(externalPort: 'not-a-port', lease: 'x'));
      final mapping = await connection().getGenericPortMappingEntry(0);
      expect(mapping!.externalPort, isNull);
      expect(mapping.leaseDuration, isNull);
    });

    test('leaves an unknown protocol null', () async {
      replyByIndex((_) => entry(protocol: 'SCTP'));
      final mapping = await connection().getGenericPortMappingEntry(0);
      expect(mapping!.protocol, isNull);
    });

    test('accepts deprecated boolean spellings for NewEnabled', () async {
      for (final raw in ['1', 'true', 'yes']) {
        replyByIndex((_) => entry(enabled: raw));
        final mapping = await connection().getGenericPortMappingEntry(0);
        expect(mapping!.enabled, isTrue, reason: raw);
      }
      replyByIndex((_) => entry(enabled: '0'));
      expect(
        (await connection().getGenericPortMappingEntry(0))!.enabled,
        isFalse,
      );
    });
  });

  group('getSpecificPortMappingEntry', () {
    test('fills the entry in from the arguments it sent', () async {
      // The response carries only the five out arguments.
      reply(
        200,
        soapResponse('''
<u:GetSpecificPortMappingEntryResponse xmlns:u="$_igdNs">
  <NewInternalPort>9090</NewInternalPort>
  <NewInternalClient>192.168.1.10</NewInternalClient>
  <NewEnabled>1</NewEnabled>
  <NewPortMappingDescription>mapping</NewPortMappingDescription>
  <NewLeaseDuration>0</NewLeaseDuration>
</u:GetSpecificPortMappingEntryResponse>'''),
      );
      final mapping = await connection().getSpecificPortMappingEntry(
        externalPort: 8080,
        protocol: PortMappingProtocol.udp,
        remoteHost: '203.0.113.5',
      );
      expect(mapping!.externalPort, 8080);
      expect(mapping.protocol, PortMappingProtocol.udp);
      expect(mapping.remoteHost, '203.0.113.5');
      expect(mapping.internalPort, 9090);
      expect(sentArguments(0), [
        ('NewRemoteHost', '203.0.113.5'),
        ('NewExternalPort', '8080'),
        ('NewProtocol', 'UDP'),
      ]);
    });

    test('returns null when there is no such mapping', () async {
      reply(500, soapFault(714));
      expect(
        await connection().getSpecificPortMappingEntry(
          externalPort: 8080,
          protocol: PortMappingProtocol.tcp,
        ),
        isNull,
      );
      expect(sentArguments(0), [
        ('NewRemoteHost', ''),
        ('NewExternalPort', '8080'),
        ('NewProtocol', 'TCP'),
      ]);
    });

    test('propagates every other fault, under HTTP 500 or 200', () async {
      // A fault under 200 is parsed as one too (UDA 1.1 §3.2.5).
      for (final status in [500, 200]) {
        for (final code in [501, 606]) {
          reply(status, soapFault(code));
          await expectFault(
            connection().getSpecificPortMappingEntry(
              externalPort: 8080,
              protocol: PortMappingProtocol.tcp,
            ),
            code,
          );
        }
      }
    });

    test('refuses a port outside ui2 without sending', () async {
      await expectRefusedBeforeSending(
        connection().getSpecificPortMappingEntry(
          externalPort: -1,
          protocol: PortMappingProtocol.tcp,
        ),
      );
    });
  });

  group('listPortMappings', () {
    test('walks the table until the gateway reports the end', () async {
      replyByIndex(
        (i) => i < 3
            ? entry(externalPort: '${8080 + i}')
            : (status: 500, body: soapFault(713)),
      );
      final mappings = await connection().listPortMappings();
      expect(mappings.map((m) => m.externalPort), [8080, 8081, 8082]);
      expect(bodies, hasLength(4), reason: '3 entries plus the terminator');
    });

    test('reads indices from 0 upwards', () async {
      replyByIndex(
        (i) => i < 2 ? entry() : (status: 500, body: soapFault(713)),
      );
      await connection().listPortMappings();
      expect(
        [
          for (var i = 0; i < 2; i++)
            sentAction(i).getElement('NewPortMappingIndex')!.innerText,
        ],
        ['0', '1'],
      );
    });

    test('returns empty for a gateway with no mappings', () async {
      reply(500, soapFault(713));
      expect(await connection().listPortMappings(), isEmpty);
    });

    test(
      'throws rather than truncate when a device never ends the table',
      () async {
        // Returning the first `limit` entries would be indistinguishable from a
        // complete read of a short table.
        replyByIndex((_) => entry());
        await expectLater(
          connection().listPortMappings(limit: 5),
          throwsUnendedTable(5),
        );
        expect(bodies, hasLength(5), reason: 'the walk is still bounded');
      },
    );

    group('on a gateway that refuses some entries with 606', () {
      // IP:2 §2.5.14.3: the gateway MUST NOT return an entry the control
      // point may not see, and answers 606 instead.
      test('skips the refused index and keeps walking', () async {
        replyByIndex(
          (i) => switch (i) {
            1 => (status: 500, body: soapFault(606)),
            3 => (status: 500, body: soapFault(713)),
            _ => entry(externalPort: '${8080 + i}'),
          },
        );
        final mappings = await connection().listPortMappings();
        expect(mappings.map((m) => m.externalPort), [8080, 8082]);
        expect(bodies, hasLength(4));
      });

      test('returns empty when every entry is refused', () async {
        replyByIndex((i) => (status: 500, body: soapFault(i < 2 ? 606 : 713)));
        expect(await connection().listPortMappings(), isEmpty);
      });

      test('rethrows 606 when every index up to limit is refused', () async {
        // A gateway refusing the action outright looks like this.
        reply(500, soapFault(606));
        await expectFault(connection().listPortMappings(limit: 4), 606);
        expect(bodies, hasLength(4), reason: 'refusals count against limit');
      });

      test('reports a table that never ends once an entry was read', () async {
        replyByIndex(
          (i) => i == 0 ? entry() : (status: 500, body: soapFault(606)),
        );
        await expectLater(
          connection().listPortMappings(limit: 3),
          throwsA(
            predicate(
              (e) =>
                  '$e'.contains('did not end within 3 entries') &&
                  '$e'.contains('refused with 606'),
            ),
          ),
        );
      });
    });

    test('surfaces an unexpected fault instead of truncating', () async {
      // A short list would look like a complete read.
      replyByIndex(
        (i) => i < 2 ? entry() : (status: 500, body: soapFault(501)),
      );
      await expectLater(
        connection().listPortMappings(),
        throwsA(isA<UPnPException>()),
      );
    });
  });

  group('connection information', () {
    test('getExternalIpAddress returns the address', () async {
      reply(
        200,
        soapResponse(
          '<u:GetExternalIPAddressResponse xmlns:u="$_igdNs">'
          '<NewExternalIPAddress>203.0.113.7</NewExternalIPAddress>'
          '</u:GetExternalIPAddressResponse>',
        ),
      );
      expect(await connection().getExternalIpAddress(), '203.0.113.7');
    });

    test('getExternalIpAddress keeps an empty address empty', () async {
      // IP:2 §2.3.13: empty when the gateway cannot retrieve the address.
      reply(
        200,
        soapResponse(
          '<u:GetExternalIPAddressResponse xmlns:u="$_igdNs">'
          '<NewExternalIPAddress></NewExternalIPAddress>'
          '</u:GetExternalIPAddressResponse>',
        ),
      );
      expect(await connection().getExternalIpAddress(), '');
    });

    test('getExternalIpAddress returns null for an absent argument', () async {
      reply(
        200,
        soapResponse('<u:GetExternalIPAddressResponse xmlns:u="$_igdNs"/>'),
      );
      expect(await connection().getExternalIpAddress(), isNull);
    });

    test('getStatusInfo parses the uptime as a duration', () async {
      reply(
        200,
        soapResponse('''
<u:GetStatusInfoResponse xmlns:u="$_igdNs">
  <NewConnectionStatus>Connected</NewConnectionStatus>
  <NewLastConnectionError>ERROR_NONE</NewLastConnectionError>
  <NewUptime>3661</NewUptime>
</u:GetStatusInfoResponse>'''),
      );
      final info = await connection().getStatusInfo();
      expect(info.connectionStatus, 'Connected');
      expect(info.lastConnectionError, 'ERROR_NONE');
      expect(info.uptime, const Duration(hours: 1, minutes: 1, seconds: 1));
    });

    test('getNatRsipStatus parses both booleans', () async {
      reply(
        200,
        soapResponse('''
<u:GetNATRSIPStatusResponse xmlns:u="$_igdNs">
  <NewRSIPAvailable>0</NewRSIPAvailable>
  <NewNATEnabled>1</NewNATEnabled>
</u:GetNATRSIPStatusResponse>'''),
      );
      final status = await connection().getNatRsipStatus();
      expect(status.rsipAvailable, isFalse);
      expect(status.natEnabled, isTrue);
    });
  });

  group('getConnectionTypeInfo', () {
    String typeInfoResponse({
      String serviceType = _igdNs,
      String arguments =
          '<NewConnectionType>IP_Routed</NewConnectionType>'
          '<NewPossibleConnectionTypes>IP_Routed,IP_Bridged'
          '</NewPossibleConnectionTypes>',
    }) => soapResponse(
      '<u:GetConnectionTypeInfoResponse xmlns:u="$serviceType">'
      '$arguments'
      '</u:GetConnectionTypeInfoResponse>',
    );

    test('reads the type in effect and splits the possible ones', () async {
      reply(200, typeInfoResponse());
      final info = await connection().getConnectionTypeInfo();
      expect(info.connectionType, 'IP_Routed');
      expect(info.possibleConnectionTypes, ['IP_Routed', 'IP_Bridged']);
    });

    test('names the action and sends no arguments', () async {
      // WANIPConnection:1 Table 5 declares two out arguments and no in ones.
      reply(200, typeInfoResponse());
      await connection().getConnectionTypeInfo();
      expect(sentAction(0).name.local, 'GetConnectionTypeInfo');
      expect(sentAction(0).childElements, isEmpty);
      expect(soapActions.single, '"$_igdNs#GetConnectionTypeInfo"');
    });

    test('trims the possible types', () async {
      // §2.2.2 says "comma-separated" and no more, so a gateway may pad.
      reply(
        200,
        typeInfoResponse(
          arguments:
              '<NewConnectionType>IP_Bridged</NewConnectionType>'
              '<NewPossibleConnectionTypes> IP_Routed, IP_Bridged ,'
              '</NewPossibleConnectionTypes>',
        ),
      );
      final info = await connection().getConnectionTypeInfo();
      expect(info.possibleConnectionTypes, ['IP_Routed', 'IP_Bridged']);
      expect(info.possibleConnectionTypes, contains(info.connectionType));
    });

    test('keeps an escaped comma inside a vendor type', () async {
      // IP:2 §1.3.2.1 types the list as CSV, with comma and backslash escaped.
      reply(
        200,
        typeInfoResponse(
          arguments:
              '<NewConnectionType>IP_Routed</NewConnectionType>'
              r'<NewPossibleConnectionTypes>IP_Routed,X_Vendor\,Bridged'
              '</NewPossibleConnectionTypes>',
        ),
      );
      final info = await connection().getConnectionTypeInfo();
      expect(info.possibleConnectionTypes, ['IP_Routed', 'X_Vendor,Bridged']);
    });

    test(
      'passes a PPP connection type through as the gateway spelled it',
      () async {
        // WANPPPConnection:1 Table 1.1 lists types WANIPConnection does not
        // have, which is why the values are strings rather than an enum.
        const pppNs = 'urn:schemas-upnp-org:service:WANPPPConnection:1';
        gateway = parseGateway(gatewayWith(pppNs));
        reply(
          200,
          typeInfoResponse(
            serviceType: pppNs,
            arguments:
                '<NewConnectionType>DHCP_Spoofed</NewConnectionType>'
                '<NewPossibleConnectionTypes>IP_Routed,DHCP_Spoofed'
                '</NewPossibleConnectionTypes>',
          ),
        );
        final info = await connection().getConnectionTypeInfo();
        expect(info.connectionType, 'DHCP_Spoofed');
        expect(info.possibleConnectionTypes, ['IP_Routed', 'DHCP_Spoofed']);
        expect(soapActions.single, '"$pppNs#GetConnectionTypeInfo"');
      },
    );

    test('reads absent arguments as null and empty', () async {
      reply(200, typeInfoResponse(arguments: ''));
      final info = await connection().getConnectionTypeInfo();
      expect(info.connectionType, isNull);
      expect(info.possibleConnectionTypes, isEmpty);
    });

    test('propagates a fault', () async {
      // §2.4.2.4 lists 402 and 501 for this action.
      reply(500, soapFault(501));
      await expectFault(connection().getConnectionTypeInfo(), 501);
    });
  });

  test('PortMapping.toString names the type and fields', () async {
    replyByIndex((_) => entry());
    final mapping = await connection().getGenericPortMappingEntry(0);
    expect(mapping.toString(), startsWith('PortMapping{'));
    expect(mapping.toString(), contains('192.168.1.10'));
  });
}
