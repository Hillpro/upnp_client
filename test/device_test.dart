import 'package:test/test.dart';
import 'package:upnp_client/upnp_client.dart';
import 'package:xml/xml.dart';

import 'fixtures.dart';

Device parseDevice({String? url, String? urlBase}) {
  final root = XmlDocument.parse(deviceDescriptionXml).rootElement;
  return Device.fromXmlTyped(
    root.getElement('device')!,
    url,
    urlBase ?? root.getElement('URLBase')?.innerText,
  );
}

/// Builds a device with an optional raw UDN and location url.
Device udnDevice(String? udn, String? url) => Device.fromXml(
  XmlDocument.parse(
    udn == null
        ? '<device><friendlyName>x</friendlyName></device>'
        : '<device><UDN>$udn</UDN></device>',
  ).rootElement,
  url,
);

/// A three-level tree of unrecognised device types where only the leaf, two
/// `deviceList` levels down, carries a service. Deliberately not a real
/// profile: it pins [Device.findService] for any nesting, whatever the
/// deviceType. `igdDescriptionXml` covers the typed gateway tiers.
Device nestedDevice() => Device.fromXml(
  XmlDocument.parse('''
<device>
  <deviceType>urn:acme-example:device:Outer:1</deviceType>
  <UDN>uuid:root</UDN>
  <deviceList>
    <device>
      <deviceType>urn:acme-example:device:Middle:1</deviceType>
      <UDN>uuid:wan</UDN>
      <deviceList>
        <device>
          <deviceType>urn:acme-example:device:Inner:1</deviceType>
          <UDN>uuid:wanconn</UDN>
          <serviceList>
            <service>
              <serviceType>urn:schemas-upnp-org:service:RenderingControl:1</serviceType>
              <serviceId>urn:upnp-org:serviceId:RenderingControl</serviceId>
              <SCPDURL>deep.xml</SCPDURL>
              <controlURL>deep/control</controlURL>
              <eventSubURL>deep/event</eventSubURL>
            </service>
          </serviceList>
        </device>
      </deviceList>
    </device>
  </deviceList>
</device>
''').rootElement,
  'http://gw/desc.xml',
);

void main() {
  group('Device.fromXml', () {
    test('rejects XML that is not a <device>, naming it briefly', () {
      // Regression: the message embedded the whole element, unbounded.
      final xml = XmlDocument.parse(
        '<notDevice>${'x' * 10000}</notDevice>',
      ).rootElement;
      expect(
        () => Device.fromXml(xml),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            allOf(
              contains('<device>'),
              contains('<notDevice>'),
              hasLength(lessThan(100)),
            ),
          ),
        ),
      );
    });

    test('parses the description metadata', () {
      final d = parseDevice().description!;
      expect(d.deviceType, 'urn:schemas-upnp-org:device:MediaRenderer:1');
      expect(d.friendlyName, 'Living Room');
      expect(d.manufacturer, 'Acme');
      expect(d.modelName, 'Speaker');
      expect(d.modelNumber, 'S-1');
      expect(d.serialNumber, 'SN123');
      expect(d.upc, '012345678905');
      expect(d.udn, 'uuid:11111111-2222-3333-4444-555555555555');
    });

    // UDA 1.1 §3.2.1 - element names are case sensitive, and these two carry
    // an uppercase URL in every UDA version. Reading them as `manufacturerUrl`
    // and `modelUrl` left both permanently null against real devices, which
    // went unnoticed because the fixture had the same misspelling and no test
    // asserted the fields.
    test('parses the URL metadata, which the spec spells with URL', () {
      final d = parseDevice().description!;
      expect(d.manufacturerUrl, 'http://acme.example');
      expect(d.modelUrl, 'http://acme.example/s1');
    });

    test('ignores lowercase-url spellings no UPnP version defines', () {
      final xml = XmlDocument.parse('''
<device>
  <manufacturerUrl>http://wrong.example</manufacturerUrl>
  <modelUrl>http://wrong.example/m</modelUrl>
</device>''').rootElement;
      final d = DeviceDescription.fromXml(xml);
      expect(d.manufacturerUrl, isNull);
      expect(d.modelUrl, isNull);
    });

    // UDA 1.1 §2.3 - RECOMMENDED, the last element of <device>, after the
    // embedded <deviceList>. It belongs to the device that declares it.
    test('parses presentationURL on the device that declares it', () {
      final device = parseDevice();
      expect(device.description!.presentationUrl, '/presentation.html');
      expect(device.devices.single.description!.presentationUrl, isNull);
    });

    test('strips the uuid: prefix from the UDN', () {
      expect(
        parseDevice().description!.uuid,
        '11111111-2222-3333-4444-555555555555',
      );
    });

    test('strips the uuid: prefix in any casing', () {
      // UDA 1.1 §2.3: description values are not case sensitive.
      for (final udn in ['UUID:abc', 'Uuid:abc', ' uUiD: abc ']) {
        expect(udnDevice(udn, null).description!.uuid, 'abc', reason: '"$udn"');
      }
    });

    test('falls back to the raw UDN when the uuid: prefix is missing', () {
      final xml = XmlDocument.parse(
        '<device><UDN>no-prefix-here</UDN></device>',
      ).rootElement;
      expect(DeviceDescription.fromXml(xml).uuid, 'no-prefix-here');
    });

    test('trims a padded UDN, before and after the uuid: prefix', () {
      // Regression: a leading space hid the prefix, so the UUID read as
      // " uuid:abc " and did not match the same device's bare UDN.
      for (final udn in [' uuid:abc ', '\n  uuid: abc\n', '  abc  ']) {
        expect(udnDevice(udn, null).description!.uuid, 'abc', reason: '"$udn"');
      }
    });

    test('parses icons', () {
      final icons = parseDevice().description!.icons;
      expect(icons, hasLength(1));
      expect(icons.single.mimetype, 'image/png');
      expect(icons.single.width, 48);
      expect(icons.single.height, 48);
      expect(icons.single.depth, 24);
      expect(icons.single.url, '/icon48.png');
    });

    test('reads icon sizes as the xsd:int the schema declares', () {
      Icon icon(String size) => Icon.fromXml(
        XmlDocument.parse(
          '<icon><width>$size</width><height>$size</height></icon>',
        ).rootElement,
      );
      expect(icon(' 48 ').width, 48);
      expect(icon('-24').height, -24);
      expect(icon('0x30').width, isNull);
      expect(icon('2147483648').width, isNull);
    });

    test('parses services and embedded devices', () {
      final device = parseDevice();
      expect(device.services, hasLength(4));
      expect(device.devices, hasLength(1));
      expect(device.devices.single.description!.friendlyName, 'Embedded');
      expect(device.devices.single.services, hasLength(1));
    });

    test(
      'ignores unknown elements in serviceList, deviceList and iconList',
      () {
        // Regression: every child of a list was parsed as an item, so a vendor
        // element dropped the whole device or became an empty Icon.
        final root = XmlDocument.parse(
          withVendorElements(deviceDescriptionXml, [
            'serviceList',
            'deviceList',
            'iconList',
          ]),
        ).rootElement;
        final device = Device.fromXmlTyped(root.getElement('device')!);
        expect(device.services, hasLength(4));
        expect(device.devices, hasLength(1));
        expect(device.description!.icons, hasLength(1));
      },
    );

    test('builds an item that redeclares its namespace', () {
      // A service redeclaring the UPnP namespace, under a serviceList that
      // has none, is a service.
      final device = Device.fromXml(
        XmlDocument.parse(
          '<device><serviceList>'
          '<service xmlns="urn:schemas-upnp-org:device-1-0">'
          '<serviceType>urn:schemas-upnp-org:service:AVTransport:1</serviceType>'
          '</service>'
          '</serviceList></device>',
        ).rootElement,
      );
      expect(device.services, hasLength(1));
    });

    test('reads an element that resets the default namespace', () {
      // Regression: xml 6 reads `xmlns=""` as an empty URI, which was neither
      // no namespace nor the parent's, so the element was skipped.
      final device = Device.fromXml(
        XmlDocument.parse(
          '<device xmlns="urn:schemas-upnp-org:device-1-0">'
          '<friendlyName xmlns="">Reset</friendlyName>'
          '<serviceList><service xmlns="">'
          '<serviceType>urn:schemas-upnp-org:service:AVTransport:1</serviceType>'
          '</service></serviceList>'
          '</device>',
        ).rootElement,
      );
      expect(device.description!.friendlyName, 'Reset');
      expect(device.services.single, isA<AvTransportService>());
    });

    test('ignores a vendor element named like a UPnP one', () {
      final xml = XmlDocument.parse(
        '<device xmlns="urn:schemas-upnp-org:device-1-0">'
        '<v:friendlyName xmlns:v="urn:example-com:vendor">Fake</v:friendlyName>'
        '<friendlyName>Real</friendlyName>'
        '</device>',
      ).rootElement;
      expect(Device.fromXml(xml).description!.friendlyName, 'Real');
    });

    test('ignores a vendor element whose prefix nothing declares', () {
      // Regression: without its xmlns the element has no namespace, and read
      // as the UPnP one of the same name.
      final device = Device.fromXml(
        XmlDocument.parse(
          '<device>'
          '<v:friendlyName>Fake</v:friendlyName>'
          '<friendlyName>Real</friendlyName>'
          '<serviceList>'
          '<v:service><serviceType>urn:example-com:service:X:1</serviceType>'
          '</v:service>'
          '<service>'
          '<serviceType>urn:schemas-upnp-org:service:AVTransport:1</serviceType>'
          '</service>'
          '</serviceList></device>',
        ).rootElement,
      );
      expect(device.description!.friendlyName, 'Real');
      expect(device.services.map((service) => service.type), [
        'urn:schemas-upnp-org:service:AVTransport:1',
      ]);
    });

    test('trims the URI elements and keeps the text ones as sent', () {
      // Regression: a padded deviceType lost the typed profile, and a padded
      // controlURL was resolved as a path of blanks. xsd:anyURI collapses
      // whitespace; xsd:string keeps it.
      final xml = XmlDocument.parse('''
<device>
  <deviceType>
    urn:schemas-upnp-org:device:MediaRenderer:1
  </deviceType>
  <friendlyName> Living Room </friendlyName>
  <manufacturerURL> http://acme.example </manufacturerURL>
  <modelURL> http://acme.example/s1 </modelURL>
  <UDN> uuid:abc </UDN>
  <iconList><icon><url> /icon.png </url></icon></iconList>
  <serviceList>
    <service>
      <serviceType> urn:schemas-upnp-org:service:AVTransport:1 </serviceType>
      <serviceId> urn:upnp-org:serviceId:AVTransport </serviceId>
      <SCPDURL> /avt.xml </SCPDURL>
      <controlURL>
        /ctl/avt
      </controlURL>
      <eventSubURL> /evt/avt </eventSubURL>
    </service>
  </serviceList>
  <presentationURL> /index.html </presentationURL>
</device>
''').rootElement;
      final device = Device.fromXmlTyped(xml);
      expect(device, isA<MediaRenderer>());
      final description = device.description!;
      expect(
        description.deviceType,
        'urn:schemas-upnp-org:device:MediaRenderer:1',
      );
      expect(description.friendlyName, ' Living Room ');
      expect(description.manufacturerUrl, 'http://acme.example');
      expect(description.modelUrl, 'http://acme.example/s1');
      expect(description.udn, 'uuid:abc');
      expect(description.icons.single.url, '/icon.png');
      expect(description.presentationUrl, '/index.html');
      final service = (device as MediaRenderer).avTransport!;
      expect(service.type, 'urn:schemas-upnp-org:service:AVTransport:1');
      expect(service.id, 'urn:upnp-org:serviceId:AVTransport');
      expect(service.url, '/avt.xml');
      expect(service.controlUrl, '/ctl/avt');
      expect(service.eventSubUrl, '/evt/avt');
    });

    test('propagates urlBase to embedded devices', () {
      final device = parseDevice();
      expect(device.urlBase, 'http://192.168.1.50:8080/base/');
      expect(device.devices.single.urlBase, device.urlBase);
    });

    test('falls back to the LOCATION url when URLBase is absent', () {
      final root = XmlDocument.parse(deviceDescriptionXml).rootElement;
      final device = Device.fromXml(
        root.getElement('device')!,
        'http://host/desc.xml',
      );
      expect(device.urlBase, 'http://host/desc.xml');
      expect(
        device.devices.single.urlBase,
        'http://host/desc.xml',
        reason: 'embedded devices inherit the resolved base',
      );
    });

    for (final (label, urlBase) in [('an empty', ''), ('a blank', ' \n ')]) {
      test('treats $label URLBase as absent, as UDA 1.0 §2.1 does', () {
        // Regression: the empty string became the base, and every request
        // threw ArgumentError (No host specified in URI).
        final device = parseDevice(
          url: 'http://host/desc.xml',
          urlBase: urlBase,
        );
        expect(device.urlBase, 'http://host/desc.xml');
        expect(device.devices.single.urlBase, 'http://host/desc.xml');
      });
    }
  });

  group('description forms', () {
    /// The `<device>` child of [xml]'s root, whatever its prefix.
    XmlElement deviceOf(String xml) => XmlDocument.parse(
      xml,
    ).rootElement.childElements.firstWhere((e) => e.name.local == 'device');

    for (final (form, xml) in [
      ('default namespace', uda11DescriptionXml),
      ('namespace prefix', withNamespacePrefix(uda11DescriptionXml, 'd')),
    ]) {
      // UDA 1.1 §2.2 leaves the prefix free, and device-1-0.xsd accepts both.
      test('reads every element of a description with a $form', () {
        final device = Device.fromXmlTyped(deviceOf(xml), 'http://h/d.xml');
        expect(device, isA<MediaRenderer>());
        final description = device.description!;
        expect(description.friendlyName, 'Kitchen');
        expect(description.manufacturer, 'Acme');
        expect(description.modelName, 'Speaker');
        expect(description.uuid, '33333333-4444-5555-6666-777777777777');
        expect(description.icons.single.width, 48);
        expect(description.presentationUrl, '/presentation.html');
        final renderer = device as MediaRenderer;
        expect(renderer.avTransport?.controlUrl, '/AVTransport/control');
        expect(renderer.renderingControl, isNotNull);
        expect(renderer.connectionManager, isNotNull);
        expect(device.services, hasLength(3));
        expect(device.devices.single.description!.friendlyName, 'Satellite');
        expect(device.devices.single.services, hasLength(1));
      });
    }
  });

  group('embedded device nesting', () {
    XmlElement nested(int depth) =>
        XmlDocument.parse(nestedDevicesXml(depth)).rootElement;

    int depthOf(Device device) =>
        device.devices.isEmpty ? 0 : 1 + depthOf(device.devices.single);

    test('accepts 16 deviceList levels', () {
      expect(depthOf(Device.fromXmlTyped(nested(16))), 16);
    });

    test('rejects a 17th level, and a depth that would overflow the stack', () {
      // Regression: about 2000 levels raised a StackOverflowError, which no
      // `on Exception` catches.
      for (final depth in [17, 3000]) {
        expect(
          () => Device.fromXmlTyped(nested(depth)),
          throwsA(isA<FormatException>()),
          reason: '$depth',
        );
      }
    });
  });

  group('serviceOfType', () {
    test('finds a service by its UPnP type', () {
      final device = parseDevice();
      expect(
        device.serviceOfType(UpnpServiceType.avTransport)!.url,
        'AVTransport.xml',
      );
    });

    test('matches regardless of the version the device declares', () {
      // The fixture advertises ConnectionManager:2.
      final device = parseDevice();
      expect(
        device.serviceOfType(UpnpServiceType.connectionManager),
        isNotNull,
      );
    });

    test('returns null when the device advertises no such service', () {
      expect(
        parseDevice().serviceOfType(UpnpServiceType.contentDirectory),
        isNull,
      );
    });

    test('is scoped to the receiving device, not its subtree', () {
      // Both the root and the embedded device carry an AVTransport; each must
      // report its own.
      final device = parseDevice();
      expect(
        device.serviceOfType(UpnpServiceType.avTransport)!.url,
        'AVTransport.xml',
      );
      expect(
        device.devices.single.serviceOfType(UpnpServiceType.avTransport)!.url,
        'embedded/AVTransport.xml',
      );
      expect(
        nestedDevice().serviceOfType(UpnpServiceType.renderingControl),
        isNull,
        reason: 'the match is two deviceList levels down',
      );
    });
  });

  group('service tree lookup', () {
    test('allServices walks the whole subtree, root services first', () {
      final device = parseDevice();
      expect(device.services, hasLength(4));
      expect(
        device.allServices,
        hasLength(5),
        reason: "4 on the root device, 1 on the embedded one",
      );
      expect(
        device.allServices.take(4),
        containsAll(device.services),
        reason: 'depth first: own services precede embedded ones',
      );
      expect(device.allServices.last, device.devices.single.services.single);
    });

    test('findService reaches a service two deviceList levels down', () {
      // The lookup the AV accessors cannot do: nothing on the root device.
      final gateway = nestedDevice();
      expect(gateway.services, isEmpty);
      expect(gateway.findService<RenderingControlService>(), isNotNull);
      expect(gateway.findService<RenderingControlService>()!.url, 'deep.xml');
    });

    test('findService returns the shallowest match', () {
      final device = parseDevice();
      expect(
        device.findService<AvTransportService>()!.url,
        'AVTransport.xml',
        reason: 'the root service, not the embedded one',
      );
    });

    test('findService returns null when the subtree has no such service', () {
      expect(nestedDevice().findService<AvTransportService>(), isNull);
    });

    test('findServices returns every match in the subtree', () {
      final urls = parseDevice().findServices<AvTransportService>().map(
        (service) => service.url,
      );
      expect(urls, ['AVTransport.xml', 'embedded/AVTransport.xml']);
    });

    test('findServices is empty rather than null when nothing matches', () {
      expect(nestedDevice().findServices<AvTransportService>(), isEmpty);
    });

    test('findService is the only lookup that leaves the device', () {
      // The profile accessors use singleOrNull on their own services, so
      // recursing would break them on any device that repeats a service type
      // in an embedded device - as the fixture does with AVTransport.
      final renderer = parseDevice() as MediaRenderer;
      expect(renderer.avTransport!.url, 'AVTransport.xml');
      expect(renderer.findServices<AvTransportService>(), hasLength(2));
    });
  });

  group('deprecated service accessors', () {
    // Kept so the typed-profile move is not a breaking change. They must stay
    // on Device, scoped to its own services, exactly as before.
    test('still resolve on a device built through the typed factory', () {
      final device = parseDevice();
      // ignore: deprecated_member_use_from_same_package
      expect(device.avTransportService(), isA<AvTransportService>());
      // ignore: deprecated_member_use_from_same_package
      expect(device.renderingControlService(), isA<RenderingControlService>());
      expect(
        // ignore: deprecated_member_use_from_same_package
        device.connectionManagerService(),
        isA<ConnectionManagerService>(),
      );
    });

    test('agree with the profile accessors that replace them', () {
      final renderer = parseDevice() as MediaRenderer;
      // ignore: deprecated_member_use_from_same_package
      expect(renderer.avTransportService(), renderer.avTransport);
      // ignore: deprecated_member_use_from_same_package
      expect(renderer.renderingControlService(), renderer.renderingControl);
      // ignore: deprecated_member_use_from_same_package
      expect(renderer.connectionManagerService(), renderer.connectionManager);
    });

    test('remain available on a plain Device, as before', () {
      // The embedded device is not a recognised profile, so it has no typed
      // accessors at all - the shim is the only way in for such callers.
      final embedded = parseDevice().devices.single;
      expect(embedded.runtimeType, Device);
      // ignore: deprecated_member_use_from_same_package
      expect(embedded.avTransportService()!.url, 'embedded/AVTransport.xml');
    });

    test('stay scoped to their own device', () {
      // ignore: deprecated_member_use_from_same_package
      expect(nestedDevice().avTransportService(), isNull);
    });
  });

  group('deprecated modelType', () {
    // No UPnP version defines a <modelType> element, so nothing a compliant
    // device sends can reach this field. Kept reading until removal so the
    // deprecation is not itself a breaking change.
    test('still parses an unqualified element, as before', () {
      final xml = XmlDocument.parse(
        '<device><modelType>off-spec value</modelType></device>',
      ).rootElement;
      // ignore: deprecated_member_use_from_same_package
      expect(DeviceDescription.fromXml(xml).modelType, 'off-spec value');
    });

    test('never sees the only form the schema would allow', () {
      // device-1-0.xsd admits vendor elements through
      // <xsd:any namespace="##other">, so a valid extension is qualified.
      final xml = XmlDocument.parse(
        '<device xmlns="urn:schemas-upnp-org:device-1-0" '
        'xmlns:v="http://vendor.example/ext">'
        '<v:modelType>vendor value</v:modelType></device>',
      ).rootElement;
      // ignore: deprecated_member_use_from_same_package
      expect(DeviceDescription.fromXml(xml).modelType, isNull);
    });
  });

  group('equality', () {
    test('two devices with the same UUID are equal', () {
      expect(parseDevice(url: 'http://a/'), parseDevice(url: 'http://b/'));
      expect(
        parseDevice(url: 'http://a/').hashCode,
        parseDevice(url: 'http://b/').hashCode,
      );
    });

    test('UUID-less devices fall back to the location url', () {
      Device bare(String? url) => Device.fromXml(
        XmlDocument.parse(
          '<device><friendlyName>x</friendlyName></device>',
        ).rootElement,
        url,
      );
      expect(bare('http://a/'), bare('http://a/'));
      expect(bare('http://a/').hashCode, bare('http://a/').hashCode);
      expect(bare('http://a/'), isNot(bare('http://b/')));
    });

    test('a device with a UDN never equals one without', () {
      // == used to fall through to the url when only one side had a UDN,
      // returning true while the hash codes differed.
      const url = 'http://192.168.1.50/d.xml';
      final withUdn = udnDevice('uuid:abc', url);
      final withoutUdn = udnDevice(null, url);
      expect(withUdn, isNot(withoutUdn));
      expect(
        [withoutUdn].contains(withUdn),
        {withoutUdn}.contains(withUdn),
        reason: 'List and Set must agree',
      );
    });

    test('a UDN is never confused with a url', () {
      // UDA 1.1 §1.1.4 requires control points to accept malformed UUIDs, so a
      // UDN may itself look like a url. The identity kinds must stay disjoint.
      const url = 'http://192.168.1.50/d.xml';
      expect(udnDevice(url, 'http://other/'), isNot(udnDevice(null, url)));
    });

    test('an empty UDN falls back to the location url', () {
      // Regression: an empty UDN counted as an identity, so two different
      // devices compared equal and getDevices kept only one of them.
      for (final udn in ['', 'uuid:', '  ', ' uuid: ', '\n  uuid:\n']) {
        expect(
          udnDevice(udn, 'http://a/'),
          isNot(udnDevice(udn, 'http://b/')),
          reason: 'UDN "$udn"',
        );
        expect(udnDevice(udn, 'http://a/'), udnDevice(udn, 'http://a/'));
      }
    });

    test('devices with neither UDN nor url are never equal', () {
      expect(udnDevice(null, null), isNot(udnDevice(null, null)));
    });

    test('== implies equal hashCodes across every identity combination', () {
      const a = 'http://a/', b = 'http://b/';
      final devices = [
        udnDevice('uuid:one', a),
        udnDevice('uuid:one', b),
        udnDevice('uuid:two', a),
        udnDevice(null, a),
        udnDevice(null, b),
        udnDevice(null, null),
      ];
      for (final x in devices) {
        for (final y in devices) {
          if (x == y) {
            expect(
              x.hashCode,
              y.hashCode,
              reason: 'equal devices must share a hashCode',
            );
          }
        }
      }
    });

    test('UDNs differing only in casing name one device', () {
      // UDA 1.1 §2.3: description values are not case sensitive.
      final lower = udnDevice('uuid:2fac1234-31f8-11b4-a222-08002b34c003', 'a');
      final upper = udnDevice('UUID:2FAC1234-31F8-11B4-A222-08002B34C003', 'b');
      expect(lower, upper);
      expect(lower.hashCode, upper.hashCode);
      expect(upper.description!.uuid, '2FAC1234-31F8-11B4-A222-08002B34C003');
    });

    test('a device is never equal to a non-device', () {
      expect(parseDevice(), isNot(equals('not a device')));
    });

    test('deduplicates in a Set, as getDevices relies on', () {
      expect({
        parseDevice(url: 'http://a/'),
        parseDevice(url: 'http://b/'),
      }, hasLength(1));
    });
  });

  test('toString includes the type and nested children', () {
    final s = parseDevice().toString();
    expect(
      s,
      startsWith('MediaRenderer{'),
      reason: 'the runtime profile, not the base type',
    );
    expect(s, contains('Living Room'));
    expect(s, contains('services:'));
    expect(s, contains('devices:'));
  });
}
