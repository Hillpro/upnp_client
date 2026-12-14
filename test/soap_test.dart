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
const _rcsNs = 'urn:schemas-upnp-org:service:RenderingControl:1';
const _avtNs = 'urn:schemas-upnp-org:service:AVTransport:1';
// The fixture declares ConnectionManager at :2 on purpose, to exercise
// version-independent service matching.
const _cmNs = 'urn:schemas-upnp-org:service:ConnectionManager:2';

/// What the device saw.
class Captured {
  final String method;
  final String path;
  final String body;
  final String? soapAction;
  final String? contentType;

  Captured(
    this.method,
    this.path,
    this.body,
    this.soapAction,
    this.contentType,
  );
}

/// Decides how the fake device replies.
typedef Responder = void Function(HttpRequest request);

void main() {
  late HttpServer server;
  late List<Captured> seen;
  late Responder respond;
  late MediaRenderer device;

  setUp(() async {
    seen = [];
    respond = (r) => r.response.close();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final body = await utf8.decoder.bind(request).join();
      seen.add(
        Captured(
          request.method,
          request.uri.path,
          body,
          request.headers.value('soapaction'),
          request.headers.contentType?.toString(),
        ),
      );
      respond(request);
    });

    final base = 'http://${server.address.address}:${server.port}/base/';
    final root = XmlDocument.parse(deviceDescriptionXml).rootElement;
    device =
        Device.fromXmlTyped(root.getElement('device')!, base, base)
            as MediaRenderer;
  });

  tearDown(() => server.close(force: true));

  void reply(int status, String body, {String contentType = 'text/xml'}) {
    respond = (r) {
      r.response.statusCode = status;
      r.response.headers.contentType = ContentType.parse(contentType);
      r.response.write(body);
      r.response.close();
    };
  }

  String soapResponse(String inner) =>
      '''
<?xml version="1.0"?>
<s:Envelope xmlns:s="$_soapNs" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">
  <s:Body>$inner</s:Body>
</s:Envelope>''';

  /// Answers every action with its empty response element, in the namespace
  /// the request's SOAPACTION named.
  void replyEmptyResponse() {
    respond = (r) {
      final [namespace, action] = seen.last.soapAction!
          .replaceAll('"', '')
          .split('#');
      r.response.headers.contentType = ContentType.parse('text/xml');
      r.response.write(
        soapResponse('<u:${action}Response xmlns:u="$namespace"/>'),
      );
      r.response.close();
    };
  }

  XmlElement sentAction() => XmlDocument.parse(
    seen.single.body,
  ).rootElement.getElement('Body', namespace: _soapNs)!.childElements.single;

  List<(String, String)> sentArguments() => sentAction().childElements
      .map((e) => (e.name.local, e.innerText))
      .toList();

  group('request construction', () {
    setUp(
      () => reply(
        200,
        soapResponse(
          '<u:SetAVTransportURIResponse xmlns:u="urn:schemas-upnp-org:service:AVTransport:1"/>',
        ),
      ),
    );

    test('sends in arguments in SCPD order', () async {
      // Regression: InstanceID was sent last, violating UDA 1.1 §3.2.1.
      await device.avTransport!.setAVTransportURI(
        'http://host/a.mp3',
        metadata: '<didl/>',
      );

      expect(sentAction().name.local, 'SetAVTransportURI');
      expect(sentArguments(), [
        ('InstanceID', '0'),
        ('CurrentURI', 'http://host/a.mp3'),
        ('CurrentURIMetaData', '<didl/>'),
      ]);
    });

    test(
      'opens the body with the declaration the §3.2.1 template has',
      () async {
        await device.avTransport!.setAVTransportURI('http://host/a.mp3');
        expect(
          seen.single.body,
          startsWith('<?xml version="1.0"?><s:Envelope'),
        );
      },
    );

    test('sets SOAPACTION and the SOAP content type', () async {
      await device.avTransport!.setAVTransportURI('http://host/a.mp3');
      expect(
        seen.single.soapAction,
        '"urn:schemas-upnp-org:service:AVTransport:1#SetAVTransportURI"',
      );
      expect(seen.single.contentType, contains('text/xml'));
      expect(seen.single.contentType, contains('utf-8'));
      expect(seen.single.method, 'POST');
    });

    test('resolves a relative controlURL against urlBase', () async {
      await device.avTransport!.setAVTransportURI('http://host/a.mp3');
      expect(seen.single.path, '/base/AVTransport/control');
    });

    test('resolves an absolute controlURL against the host', () async {
      reply(
        200,
        soapResponse(
          '<u:GetVolumeResponse xmlns:u="$_rcsNs"><CurrentVolume>7</CurrentVolume></u:GetVolumeResponse>',
        ),
      );
      await device.renderingControl!.getVolumeOrNull();
      expect(seen.single.path, '/abs/RenderingControl/control');
    });

    test(
      'posts to the device directly when the environment names a proxy',
      () async {
        final proxy = await RecordingProxy.start();
        addTearDown(proxy.close);
        await HttpOverrides.runWithHttpOverrides(
          () => device.avTransport!.setAVTransportURI('http://host/a.mp3'),
          proxy,
        );
        expect(proxy.requests, 0);
        expect(seen.single.method, 'POST');
      },
    );
  });

  group('response handling', () {
    test('returns out arguments on success', () async {
      reply(
        200,
        soapResponse(
          '<u:GetVolumeResponse xmlns:u="$_rcsNs"><CurrentVolume>42</CurrentVolume></u:GetVolumeResponse>',
        ),
      );
      expect(await device.renderingControl!.getVolumeOrNull(), 42);
    });

    test('accepts deprecated boolean spellings from UPnP 1.0 devices', () async {
      for (final raw in ['1', 'true', 'yes']) {
        reply(
          200,
          soapResponse(
            '<u:GetMuteResponse xmlns:u="$_rcsNs"><CurrentMute>$raw</CurrentMute></u:GetMuteResponse>',
          ),
        );
        expect(
          await device.renderingControl!.getMuteOrNull(),
          isTrue,
          reason: raw,
        );
      }
      reply(
        200,
        soapResponse(
          '<u:GetMuteResponse xmlns:u="$_rcsNs"><CurrentMute>0</CurrentMute></u:GetMuteResponse>',
        ),
      );
      expect(await device.renderingControl!.getMuteOrNull(), isFalse);
    });

    // AVTransport:1 §2.2.26 writes its own examples as "Play, Stop" - a space
    // after each comma. CurrentTransportActions is a plain `string`, not a
    // `CSV (string)`, so the CSV rule that whitespace belongs to the value does
    // not apply and the spaces are formatting. Splitting without trimming
    // returned ' Stop', so contains('Stop') was false.
    group('getCurrentTransportActions', () {
      Future<List<String>> actionsFrom(String raw) {
        reply(
          200,
          soapResponse(
            '<u:GetCurrentTransportActionsResponse xmlns:u="$_avtNs">'
            '<Actions>$raw</Actions>'
            '</u:GetCurrentTransportActionsResponse>',
          ),
        );
        return device.avTransport!.getCurrentTransportActions();
      }

      test('trims the spaces the spec puts after each comma', () async {
        expect(await actionsFrom('Play, Stop'), ['Play', 'Stop']);
        expect(await actionsFrom('Play, Stop, Pause, Seek, Next, Previous'), [
          'Play',
          'Stop',
          'Pause',
          'Seek',
          'Next',
          'Previous',
        ]);
      });

      test('leaves an already-tight list alone', () async {
        expect(await actionsFrom('Play,Pause,Stop'), ['Play', 'Pause', 'Stop']);
      });

      test('drops empty entries from a trailing or doubled comma', () async {
        expect(await actionsFrom('Play,,Stop,'), ['Play', 'Stop']);
      });

      // Trimming is the only change made, so callers must match
      // case-insensitively: §2.2.26's prose spells these "Play", while
      // AVTransport:3 §5.2.28's allowedValueList spells them "PLAY", and both
      // eras of device are on real networks.
      test('passes the casing through untouched', () async {
        expect(await actionsFrom('PLAY, STOP'), ['PLAY', 'STOP']);
      });

      // §5.2.28 lets a device augment the list with its own action names, so
      // the result is not necessarily a subset of the standard seven.
      test('keeps vendor-defined names', () async {
        expect(await actionsFrom('Play,X_VENDOR_Rewind,Stop'), [
          'Play',
          'X_VENDOR_Rewind',
          'Stop',
        ]);
      });

      // AVTransport:3 types the list as CSV (§4.1.2), where "\," is a comma
      // inside a name.
      test('keeps an escaped comma inside its name', () async {
        expect(await actionsFrom(r'Play,X_Vendor\,WithComma,Stop'), [
          'Play',
          'X_Vendor,WithComma',
          'Stop',
        ]);
      });

      test(
        'returns an empty list when the device reports no actions',
        () async {
          expect(await actionsFrom(''), isEmpty);
        },
      );
    });

    test('turns a SOAP fault into a typed UPnPException', () async {
      reply(500, soapFaultXml);
      await expectLater(
        device.avTransport!.play(),
        throwsA(
          isA<UPnPException>()
              .having((e) => e.errorCode, 'errorCode', 701)
              .having(
                (e) => e.errorDescription,
                'errorDescription',
                'Transition not available',
              )
              .having((e) => e.actionName, 'actionName', 'Play'),
        ),
      );
    });

    // The three below are one defect: invokeAction could not tell "this action
    // has no out arguments" from "this body is not the response", and returned
    // {} for both. Every wrapper then handed back a sentinel a caller cannot
    // distinguish from data - -1 from getVolume(), null from
    // getExternalIpAddress(), [] from a mapping enumeration.
    test('reports a fault carried under HTTP 200', () async {
      // UDA 1.1 §3.2.5 pairs a fault with 500, but devices send them under 200.
      // This used to yield {} and, through getVolume(), a silent -1.
      reply(200, soapFaultXml);
      await expectLater(
        device.renderingControl!.getVolumeOrNull(),
        throwsA(
          isA<UPnPException>().having((e) => e.errorCode, 'errorCode', 701),
        ),
      );
    });

    test(
      'accepts a response namespaced at another version of the type',
      () async {
        // UDA 1.1 §3.2.2 says the device must echo the request namespace, so
        // this device is at fault - but it is answering, and the rest of the
        // package matches service types version-independently. Dropping the
        // value here contradicted that.
        reply(
          200,
          soapResponse(
            '<u:GetVolumeResponse '
            'xmlns:u="urn:schemas-upnp-org:service:RenderingControl:2">'
            '<CurrentVolume>42</CurrentVolume></u:GetVolumeResponse>',
          ),
        );
        expect(await device.renderingControl!.getVolumeOrNull(), 42);
      },
    );

    test('throws when the body carries no response element', () async {
      reply(
        200,
        soapResponse(
          '<u:SomeOtherResponse xmlns:u="$_rcsNs"><X>1</X></u:SomeOtherResponse>',
        ),
      );
      await expectLater(
        device.renderingControl!.getVolumeOrNull(),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('GetVolumeResponse'),
          ),
        ),
      );
    });

    test(
      'still returns an empty map for an action with no out arguments',
      () async {
        // The counterpart: presence of the element is the success signal, so an
        // empty one must stay a success rather than becoming the error above.
        reply(200, soapResponse('<u:StopResponse xmlns:u="$_avtNs"/>'));
        await expectLater(device.avTransport!.stop(), completes);
      },
    );

    // One unparseable entry used to throw ArgumentError out of
    // getProtocolInfo(), discarding every format that did parse - the opposite
    // of useful when the point of asking is to learn what the device accepts.
    test('skips malformed protocolInfo entries rather than failing', () async {
      reply(
        200,
        soapResponse(
          '<u:GetProtocolInfoResponse xmlns:u="$_cmNs">'
          '<Source></Source>'
          '<Sink>http-get:*:audio/mpeg:*,garbage,'
          'http-get:*:video/mp4:DLNA.ORG_OP=01:01</Sink>'
          '</u:GetProtocolInfoResponse>',
        ),
      );
      final info = await device.connectionManager!.getProtocolInfo();
      expect(info.sink.map((p) => p.toString()).toList(), [
        'http-get:*:audio/mpeg:*',
        'http-get:*:video/mp4:DLNA.ORG_OP=01:01',
      ]);
      expect(info.source, isEmpty);
    });

    // ContentDirectory:1 §2.3.1, which ConnectionManager:1 defers to for CSV:
    // an escaped comma belongs to the entry, and splitting on it used to drop
    // or truncate the format.
    test('keeps escaped commas inside a protocolInfo entry', () async {
      reply(
        200,
        soapResponse(
          '<u:GetProtocolInfoResponse xmlns:u="$_cmNs">'
          '<Source></Source>'
          r'<Sink>http-get:*:video/mp4;codecs="avc1.42E01E\,mp4a.40.2":*,'
          r'http-get:*:audio/mpeg:DLNA.ORG_PN=MP3\,X_EXTRA,'
          r'http-get:*:audio/wav:path=C:\\media</Sink>'
          '</u:GetProtocolInfoResponse>',
        ),
      );
      final info = await device.connectionManager!.getProtocolInfo();
      expect(info.sink.map((p) => p.toString()).toList(), [
        'http-get:*:video/mp4;codecs="avc1.42E01E,mp4a.40.2":*',
        'http-get:*:audio/mpeg:DLNA.ORG_PN=MP3,X_EXTRA',
        r'http-get:*:audio/wav:path=C:\media',
      ]);
    });

    test('reports a non-XML error page without an XML parse error', () async {
      // Regression: the body was parsed before the status was checked, so an
      // HTML error page surfaced as XmlParserException.
      reply(
        500,
        '<!DOCTYPE html><html><body>Server Error</body></html>',
        contentType: 'text/html',
      );
      await expectLater(
        device.avTransport!.play(),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            isNot(contains('XmlParser')),
          ),
        ),
      );
    });

    test('rejects a 200 response that is not a SOAP envelope', () async {
      reply(200, '<NotAnEnvelope/>');
      await expectLater(device.avTransport!.play(), throwsA(isA<Exception>()));
    });
  });

  // RenderingControl:1 types Volume as a ui2 (§2.2.16) and Mute as a boolean
  // (§2.2.15), and UDA 1.1 §3.2.2 obliges a device to send every out argument.
  // A device that does not used to get a made-up -1 or false in reply.
  group('RenderingControl readings', () {
    void replyVolume(String arguments) => reply(
      200,
      soapResponse(
        '<u:GetVolumeResponse xmlns:u="$_rcsNs">$arguments'
        '</u:GetVolumeResponse>',
      ),
    );

    void replyMute(String arguments) => reply(
      200,
      soapResponse(
        '<u:GetMuteResponse xmlns:u="$_rcsNs">$arguments</u:GetMuteResponse>',
      ),
    );

    test('getVolumeOrNull reads either end of the ui2 range', () async {
      for (final raw in ['0', '65535']) {
        replyVolume('<CurrentVolume>$raw</CurrentVolume>');
        expect(
          await device.renderingControl!.getVolumeOrNull(),
          int.parse(raw),
        );
      }
    });

    test('getVolumeOrNull is null when CurrentVolume is not a ui2', () async {
      for (final raw in ['', 'loud', '4.0', '-1', '65536', '0x2A', '+42']) {
        replyVolume('<CurrentVolume>$raw</CurrentVolume>');
        expect(
          await device.renderingControl!.getVolumeOrNull(),
          isNull,
          reason: '"$raw"',
        );
      }
    });

    test('getVolumeOrNull is null when CurrentVolume is missing', () async {
      replyVolume('');
      expect(await device.renderingControl!.getVolumeOrNull(), isNull);
    });

    test('getMuteOrNull tells false from unreadable', () async {
      for (final raw in ['0', 'false', 'no']) {
        replyMute('<CurrentMute>$raw</CurrentMute>');
        expect(
          await device.renderingControl!.getMuteOrNull(),
          isFalse,
          reason: raw,
        );
      }
      for (final raw in ['', 'maybe', '2']) {
        replyMute('<CurrentMute>$raw</CurrentMute>');
        expect(
          await device.renderingControl!.getMuteOrNull(),
          isNull,
          reason: '"$raw"',
        );
      }
    });

    test('getMuteOrNull is null when CurrentMute is missing', () async {
      replyMute('');
      expect(await device.renderingControl!.getMuteOrNull(), isNull);
    });

    group('deprecated getVolume', () {
      test('still returns a readable volume', () async {
        replyVolume('<CurrentVolume>42</CurrentVolume>');
        // ignore: deprecated_member_use_from_same_package
        expect(await device.renderingControl!.getVolume(), 42);
      });

      test('throws where it used to return -1', () async {
        for (final arguments in ['', '<CurrentVolume>loud</CurrentVolume>']) {
          replyVolume(arguments);
          await expectLater(
            // ignore: deprecated_member_use_from_same_package
            device.renderingControl!.getVolume(),
            throwsFormatException,
            reason: '"$arguments"',
          );
        }
      });
    });

    group('deprecated getMute', () {
      test('still returns a readable value', () async {
        replyMute('<CurrentMute>1</CurrentMute>');
        // ignore: deprecated_member_use_from_same_package
        expect(await device.renderingControl!.getMute(), isTrue);
        replyMute('<CurrentMute>0</CurrentMute>');
        // ignore: deprecated_member_use_from_same_package
        expect(await device.renderingControl!.getMute(), isFalse);
      });

      test('throws where it used to read garbage as false', () async {
        for (final arguments in ['', '<CurrentMute>maybe</CurrentMute>']) {
          replyMute(arguments);
          await expectLater(
            // ignore: deprecated_member_use_from_same_package
            device.renderingControl!.getMute(),
            throwsFormatException,
            reason: '"$arguments"',
          );
        }
      });
    });
  });

  // Every wrapper is hand-written, so each request is pinned against the
  // argument lists of the AVTransport:1 and RenderingControl:1 §3 service
  // descriptions, copied here as literals rather than read from the code.
  // UDA 1.1 §3.2.1 makes their order normative. instanceId 3 and channel LF
  // differ from the defaults, so an ignored parameter cannot pass.
  group('wrapper requests', () {
    setUp(replyEmptyResponse);

    final requests =
        <
          (
            String,
            String,
            Future<void> Function(MediaRenderer),
            List<(String, String)>,
          )
        >[
          (
            _avtNs,
            'SetAVTransportURI',
            (d) => d.avTransport!.setAVTransportURI(
              'http://h/a.mp3',
              metadata: '<a/>',
              instanceId: 3,
            ),
            [
              ('InstanceID', '3'),
              ('CurrentURI', 'http://h/a.mp3'),
              ('CurrentURIMetaData', '<a/>'),
            ],
          ),
          (
            _avtNs,
            'SetNextAVTransportURI',
            (d) => d.avTransport!.setNextAVTransportURI(
              'http://h/b.mp3',
              metadata: '<b/>',
              instanceId: 3,
            ),
            [
              ('InstanceID', '3'),
              ('NextURI', 'http://h/b.mp3'),
              ('NextURIMetaData', '<b/>'),
            ],
          ),
          (
            _avtNs,
            'GetMediaInfo',
            (d) => d.avTransport!.getMediaInfo(instanceId: 3),
            [('InstanceID', '3')],
          ),
          (
            _avtNs,
            'GetTransportInfo',
            (d) => d.avTransport!.getTransportInfo(instanceId: 3),
            [('InstanceID', '3')],
          ),
          (
            _avtNs,
            'GetPositionInfo',
            (d) => d.avTransport!.getPositionInfo(instanceId: 3),
            [('InstanceID', '3')],
          ),
          (
            _avtNs,
            'GetDeviceCapabilities',
            (d) => d.avTransport!.getDeviceCapabilities(instanceId: 3),
            [('InstanceID', '3')],
          ),
          (
            _avtNs,
            'GetTransportSettings',
            (d) => d.avTransport!.getTransportSettings(instanceId: 3),
            [('InstanceID', '3')],
          ),
          (
            _avtNs,
            'GetCurrentTransportActions',
            (d) => d.avTransport!.getCurrentTransportActions(instanceId: 3),
            [('InstanceID', '3')],
          ),
          (
            _avtNs,
            'Stop',
            (d) => d.avTransport!.stop(instanceId: 3),
            [('InstanceID', '3')],
          ),
          (
            _avtNs,
            'Play',
            (d) => d.avTransport!.play(instanceId: 3, speed: '2'),
            [('InstanceID', '3'), ('Speed', '2')],
          ),
          (
            _avtNs,
            'Play',
            (d) => d.avTransport!.play(),
            [('InstanceID', '0'), ('Speed', '1')],
          ),
          (
            _avtNs,
            'Pause',
            (d) => d.avTransport!.pause(instanceId: 3),
            [('InstanceID', '3')],
          ),
          (
            _avtNs,
            'Record',
            (d) => d.avTransport!.record(instanceId: 3),
            [('InstanceID', '3')],
          ),
          (
            _avtNs,
            'Seek',
            (d) => d.avTransport!.seek(SeekMode.tapeIndex, '12', instanceId: 3),
            [('InstanceID', '3'), ('Unit', 'TAPE-INDEX'), ('Target', '12')],
          ),
          (
            _avtNs,
            'Next',
            (d) => d.avTransport!.next(instanceId: 3),
            [('InstanceID', '3')],
          ),
          (
            _avtNs,
            'Previous',
            (d) => d.avTransport!.previous(instanceId: 3),
            [('InstanceID', '3')],
          ),
          (
            _avtNs,
            'SetPlayMode',
            (d) => d.avTransport!.setPlayMode(PlayMode.direct1, instanceId: 3),
            [('InstanceID', '3'), ('NewPlayMode', 'DIRECT_1')],
          ),
          (
            _rcsNs,
            'GetVolume',
            (d) => d.renderingControl!.getVolumeOrNull(
              instanceId: 3,
              channel: 'LF',
            ),
            [('InstanceID', '3'), ('Channel', 'LF')],
          ),
          (
            _rcsNs,
            'GetVolume',
            (d) => d.renderingControl!.getVolumeOrNull(),
            [('InstanceID', '0'), ('Channel', 'Master')],
          ),
          (
            _rcsNs,
            'SetVolume',
            (d) => d.renderingControl!.setVolume(
              instanceId: 3,
              channel: 'LF',
              volume: 42,
            ),
            [('InstanceID', '3'), ('Channel', 'LF'), ('DesiredVolume', '42')],
          ),
          (
            _rcsNs,
            'GetMute',
            (d) =>
                d.renderingControl!.getMuteOrNull(instanceId: 3, channel: 'LF'),
            [('InstanceID', '3'), ('Channel', 'LF')],
          ),
          (
            _rcsNs,
            'SetMute',
            (d) => d.renderingControl!.setMute(
              instanceId: 3,
              channel: 'LF',
              mute: true,
            ),
            [('InstanceID', '3'), ('Channel', 'LF'), ('DesiredMute', '1')],
          ),
          (
            _rcsNs,
            'SetMute',
            (d) => d.renderingControl!.setMute(mute: false),
            [('InstanceID', '0'), ('Channel', 'Master'), ('DesiredMute', '0')],
          ),
        ];

    for (final (namespace, action, call, arguments) in requests) {
      test('$action sends ${arguments.map((a) => a.$2).join(', ')}', () async {
        await call(device);
        expect(seen.single.soapAction, '"$namespace#$action"');
        expect(sentAction().name.local, action);
        expect(sentArguments(), arguments);
      });
    }

    test('SOAPACTION carries the version the service advertises', () async {
      // The fixture declares ConnectionManager at :2.
      await device.connectionManager!.getProtocolInfo();
      expect(seen.single.soapAction, '"$_cmNs#GetProtocolInfo"');
      expect(sentArguments(), isEmpty);
    });
  });

  // Each out argument gets a value no other one has, so a wrapper reading the
  // wrong name cannot pass.
  group('wrapper responses', () {
    void replyWith(String action, Map<String, String> arguments) => reply(
      200,
      soapResponse(
        '<u:${action}Response xmlns:u="$_avtNs">'
        '${arguments.entries.map((a) => '<${a.key}>${a.value}</${a.key}>').join()}'
        '</u:${action}Response>',
      ),
    );

    test('getMediaInfo reads every out argument', () async {
      replyWith('GetMediaInfo', {
        'NrTracks': '2',
        'MediaDuration': '0:04:00',
        'CurrentURI': 'http://h/a.mp3',
        'CurrentURIMetaData': 'current-meta',
        'NextURI': 'http://h/b.mp3',
        'NextURIMetaData': 'next-meta',
        'PlayMedium': 'NETWORK',
        'RecordMedium': 'HDD',
        'WriteStatus': 'WRITABLE',
      });
      final info = await device.avTransport!.getMediaInfo();
      expect(info.nrTracks, '2');
      expect(info.mediaDuration, '0:04:00');
      expect(info.mediaDurationOrNull, '0:04:00');
      expect(info.currentURI, 'http://h/a.mp3');
      expect(info.currentURIMetaData, 'current-meta');
      expect(info.nextURI, 'http://h/b.mp3');
      expect(info.nextURIMetaData, 'next-meta');
      expect(info.playMedium, 'NETWORK');
      expect(info.recordMedium, 'HDD');
      expect(info.writeStatus, 'WRITABLE');
    });

    test('getTransportInfo reads every out argument', () async {
      replyWith('GetTransportInfo', {
        'CurrentTransportState': 'PAUSED_PLAYBACK',
        'CurrentTransportStatus': 'ERROR_OCCURRED',
        'CurrentSpeed': '1/2',
      });
      final info = await device.avTransport!.getTransportInfo();
      expect(info.currentTransportState, TransportState.pausedPlayback);
      expect(info.currentTransportStatus, TransportStatus.errorOccurred);
      expect(info.currentSpeed, '1/2');
      expect(info.rawTransportState, 'PAUSED_PLAYBACK');
      expect(info.rawTransportStatus, 'ERROR_OCCURRED');
    });

    test('getPositionInfo reads every out argument', () async {
      replyWith('GetPositionInfo', {
        'Track': '4',
        'TrackDuration': '0:03:30',
        'TrackMetaData': 'track-meta',
        'TrackURI': 'http://h/t.mp3',
        'RelTime': '0:00:05',
        'AbsTime': '0:01:05',
        'RelCount': '5',
        'AbsCount': '65',
      });
      final position = await device.avTransport!.getPositionInfo();
      expect(position.track, 4);
      expect(position.trackDuration, '0:03:30');
      expect(position.trackMetaData, 'track-meta');
      expect(position.trackURI, 'http://h/t.mp3');
      expect(position.relTime, '0:00:05');
      expect(position.absTime, '0:01:05');
      expect(position.relCount, 5);
      expect(position.absCount, 65);
      expect(position.isEndOfMedia, isFalse);
    });

    test('getDeviceCapabilities reads every out argument', () async {
      replyWith('GetDeviceCapabilities', {
        'PlayMedia': 'NETWORK,HDD',
        'RecMedia': 'HDD',
        'RecQualityModes': '0:BASIC,1:MEDIUM',
      });
      final capabilities = await device.avTransport!.getDeviceCapabilities();
      expect(capabilities.playMedia, 'NETWORK,HDD');
      expect(capabilities.recMedia, 'HDD');
      expect(capabilities.recQualityModes, '0:BASIC,1:MEDIUM');
    });

    test('getTransportSettings reads every out argument', () async {
      replyWith('GetTransportSettings', {
        'PlayMode': 'DIRECT_1',
        'RecQualityMode': '1:MEDIUM',
      });
      final settings = await device.avTransport!.getTransportSettings();
      expect(settings.playMode, PlayMode.direct1);
      expect(settings.rawPlayMode, 'DIRECT_1');
      expect(settings.recQualityMode, '1:MEDIUM');
    });

    test('a missing out argument reads as null, not a default', () async {
      replyWith('GetTransportInfo', {});
      final info = await device.avTransport!.getTransportInfo();
      expect(info.currentTransportState, isNull);
      expect(info.rawTransportState, isNull);
      expect(info.currentSpeed, isNull);
    });
  });

  group('getDescription', () {
    test('fetches and parses the SCPD', () async {
      reply(200, scpdXml);
      final description = await device.services.first.getDescription();
      expect(seen.single.method, 'GET');
      expect(seen.single.path, '/base/AVTransport.xml');
      expect(description.actions.single.name, 'SetVolume');
      expect(description.stateVariables, hasLength(2));
    });

    test('fetches directly when the environment names a proxy', () async {
      reply(200, scpdXml);
      final proxy = await RecordingProxy.start();
      addTearDown(proxy.close);
      await HttpOverrides.runWithHttpOverrides(
        () => device.services.first.getDescription(),
        proxy,
      );
      expect(proxy.requests, 0);
      expect(seen.single.method, 'GET');
    });

    test('reports the HTTP status instead of an XML parse error', () async {
      // Regression: the body was parsed regardless of status.
      reply(
        404,
        '<!DOCTYPE html><html><body>Not Found</body></html>',
        contentType: 'text/html',
      );
      await expectLater(
        device.services.first.getDescription(),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            allOf(contains('404'), isNot(contains('XmlParser'))),
          ),
        ),
      );
    });
  });
}
