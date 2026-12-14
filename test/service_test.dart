import 'package:test/test.dart';
import 'package:upnp_client/upnp_client.dart';
import 'package:xml/xml.dart';

import 'fixtures.dart';

Device parseDevice() {
  final root = XmlDocument.parse(deviceDescriptionXml).rootElement;
  return Device.fromXml(
    root.getElement('device')!,
    null,
    root.getElement('URLBase')?.innerText,
  );
}

/// Builds a state variable named `V` from its [attributes] and the
/// [children] that follow `<name>`.
StateVariable parseStateVariable({
  String attributes = '',
  String children = '<dataType>ui2</dataType>',
}) => StateVariable.fromXml(
  XmlDocument.parse(
    '<stateVariable $attributes><name>V</name>$children</stateVariable>',
  ).rootElement,
);

void main() {
  late Device device;

  setUp(() => device = parseDevice());

  group('Service.fromXmlTyped', () {
    test('returns the typed subclass for known service types', () {
      expect(device.services[0], isA<AvTransportService>());
      expect(device.services[1], isA<RenderingControlService>());
      expect(device.services[2], isA<ConnectionManagerService>());
    });

    test('matches regardless of service version', () {
      // The fixture declares ConnectionManager:2, not :1.
      expect(device.services[2].type, endsWith('ConnectionManager:2'));
      expect(device.services[2], isA<ConnectionManagerService>());
    });

    test('falls back to plain Service for unknown types', () {
      final other = device.services[3];
      expect(other.runtimeType, Service);
      expect(other.type, endsWith('SomethingElse:1'));
    });
  });

  group('Service.standardType', () {
    test('resolves a known service whatever version it declares', () {
      expect(device.services[0].standardType, UpnpServiceType.avTransport);
      expect(device.services[1].standardType, UpnpServiceType.renderingControl);
      // The fixture declares ConnectionManager:2.
      expect(
        device.services[2].standardType,
        UpnpServiceType.connectionManager,
        reason: 'a :2 service is the same standard type as :1',
      );
    });

    test('is null for a vendor service', () {
      expect(device.services[3].type, endsWith('SomethingElse:1'));
      expect(device.services[3].standardType, isNull);
    });
  });

  group('Service.fromXml', () {
    test('parses every URL element', () {
      final s = device.services.first;
      expect(s.id, 'urn:upnp-org:serviceId:AVTransport');
      expect(s.url, 'AVTransport.xml');
      expect(s.controlUrl, 'AVTransport/control');
    });

    test('reads eventSubURL with its spec casing', () {
      // Regression: this was read as 'eventsubURL' and so was always null.
      expect(device.services.first.eventSubUrl, 'AVTransport/event');
      for (final s in device.services) {
        expect(s.eventSubUrl, isNotNull);
      }
    });

    test('toString reports the concrete subclass', () {
      expect(
        device.services.first.toString(),
        startsWith('AvTransportService{'),
      );
      expect(device.services.first.toString(), contains('AVTransport'));
    });
  });

  group('ServiceDescription.fromXml', () {
    late ServiceDescription description;

    setUp(() {
      final scpd = XmlDocument.parse(scpdXml).rootElement;
      description = ServiceDescription.fromXml(device.services.first, scpd);
    });

    test('parses actions and their arguments in document order', () {
      expect(description.actions, hasLength(1));
      final action = description.actions.single;
      expect(action.name, 'SetVolume');
      expect(action.arguments.map((a) => a.name), [
        'InstanceID',
        'CurrentVolume',
      ]);
      expect(action.arguments.first.direction, Direction.in_);
      expect(action.arguments.last.direction, Direction.out);
      expect(
        action.arguments.first.relatedStateVariable,
        'A_ARG_TYPE_InstanceID',
      );
    });

    // UDA 1.1 §2.5 - OPTIONAL, an empty element on the first out argument.
    test('marks the argument carrying <retval/> as the return value', () {
      final arguments = description.actions.single.arguments;
      expect(arguments.first.isReturnValue, isFalse);
      expect(arguments.last.isReturnValue, isTrue);
    });

    test('ignores unknown elements in every SCPD list', () {
      // Regression: every child of a list was parsed as an item, so a vendor
      // element made getDescription() throw or added an allowed value.
      final scpd = XmlDocument.parse(
        withVendorElements(scpdXml, [
          'actionList',
          'argumentList',
          'serviceStateTable',
          'allowedValueList',
        ]),
      ).rootElement;
      final tolerant = ServiceDescription.fromXml(device.services.first, scpd);
      expect(tolerant.actions, hasLength(1));
      expect(tolerant.actions.single.arguments, hasLength(2));
      expect(tolerant.stateVariables, hasLength(2));
      expect(tolerant.stateVariables.last.allowedValues, ['NORMAL', 'SHUFFLE']);
    });

    test('parses state variables', () {
      expect(description.stateVariables, hasLength(2));
      final volume = description.stateVariables.first;
      expect(volume.name, 'Volume');
      expect(volume.sendEventsAttribute, isTrue);
      expect(volume.dataType, DataType.ui2);
      expect(volume.defaultValue, '20');
      expect(volume.allowedValues, isEmpty);
      expect(volume.allowedValueRange!.minimum, 0);
      expect(volume.allowedValueRange!.maximum, 60);
      expect(volume.allowedValueRange!.step, 1);

      final playMode = description.stateVariables.last;
      expect(playMode.sendEventsAttribute, isFalse);
      expect(playMode.dataType, DataType.string);
      expect(playMode.defaultValue, isNull);
      expect(playMode.allowedValues, ['NORMAL', 'SHUFFLE']);
      expect(playMode.allowedValueRange, isNull);
    });
  });

  group('StateVariable allowedValueRange', () {
    // The bound values themselves are parseUpnpR8's tests; the fixture covers
    // an integer range with a step.
    test('reads fractional bounds, and a step the device omits as null', () {
      final range = parseStateVariable(
        children:
            '<dataType>r8</dataType><allowedValueRange>'
            '<minimum>-0.5</minimum><maximum>1E2</maximum>'
            '</allowedValueRange>',
      ).allowedValueRange!;
      expect(range.minimum, -0.5);
      expect(range.maximum, 100);
      expect(range.step, isNull, reason: '§2.5 makes step RECOMMENDED only');
    });
  });

  group('StateVariable multicast', () {
    // UDA 1.1 §2.5 - OPTIONAL, "Default value is "no"". Like sendEvents, the
    // normative text spells it "yes"/"no" and the appendix B schema "1"/"0",
    // with default "0".
    bool multicast(String attribute) =>
        parseStateVariable(attributes: attribute).multicastAttribute;

    test('defaults to unicast only when the attribute is omitted', () {
      expect(multicast(''), isFalse);
    });

    test('reads both spellings', () {
      expect(multicast('multicast="yes"'), isTrue);
      expect(multicast('multicast="1"'), isTrue);
      expect(multicast('multicast="no"'), isFalse);
      expect(multicast('multicast="0"'), isFalse);
    });
  });

  group('StateVariable sendEvents', () {
    // UDA 1.1 §2.5 - OPTIONAL, and "Default value is "yes"". §4.4 restates it:
    // a variable is evented when the value is "yes" *or the attribute is
    // omitted*. The normative text uses "yes"/"no"; UDA 1.1's own appendix B
    // schema uses "1"/"0" with default "1", so devices send both spellings.
    bool sendEvents(String attribute) =>
        parseStateVariable(attributes: attribute).sendEventsAttribute;

    test('defaults to evented when the attribute is omitted', () {
      expect(sendEvents(''), isTrue);
    });

    test('reads the "yes"/"no" spelling from the normative text', () {
      expect(sendEvents('sendEvents="yes"'), isTrue);
      expect(sendEvents('sendEvents="no"'), isFalse);
    });

    test('reads the "1"/"0" spelling from the appendix B schema', () {
      expect(sendEvents('sendEvents="1"'), isTrue);
      expect(sendEvents('sendEvents="0"'), isFalse);
    });

    test('ignores case, since §2.5 values are not case sensitive', () {
      expect(sendEvents('sendEvents="YES"'), isTrue);
      expect(sendEvents('sendEvents="Yes"'), isTrue);
      expect(sendEvents('sendEvents="NO"'), isFalse);
    });
  });

  group('SCPD element guards', () {
    final notIt = XmlDocument.parse('<other/>').rootElement;

    test('reject a foreign element as a FormatException', () {
      for (final (name, build) in <(String, Object Function())>[
        ('Service.fromXmlTyped', () => Service.fromXmlTyped(device, notIt)),
        ('Service.fromXml', () => Service.fromXml(device, notIt)),
        (
          'ServiceDescription.fromXml',
          () => ServiceDescription.fromXml(device.services.first, notIt),
        ),
        ('Action.fromXml', () => Action.fromXml(device.services.first, notIt)),
        ('Argument.fromXml', () => Argument.fromXml(notIt)),
        ('StateVariable.fromXml', () => StateVariable.fromXml(notIt)),
      ]) {
        expect(build, throwsA(isA<FormatException>()), reason: name);
      }
    });
  });

  group('SCPD forms', () {
    // UDA 1.1 §2.2 leaves the prefix free, and service-1-0.xsd accepts both.
    for (final (form, xml) in [
      ('default namespace', scpdXml),
      ('namespace prefix', withNamespacePrefix(scpdXml, 's')),
    ]) {
      test('reads every element of an SCPD with a $form', () {
        final description = ServiceDescription.fromXml(
          device.services.first,
          XmlDocument.parse(xml).rootElement,
        );
        final arguments = description.actions.single.arguments;
        expect(description.actions.single.name, 'SetVolume');
        expect(arguments.map((a) => a.direction), [
          Direction.in_,
          Direction.out,
        ]);
        expect(arguments.last.isReturnValue, isTrue);
        expect(arguments.last.relatedStateVariable, 'Volume');
        final volume = description.stateVariables.first;
        expect(volume.dataType, DataType.ui2);
        expect(volume.defaultValue, '20');
        expect(volume.allowedValueRange!.maximum, 60);
        expect(description.stateVariables.last.allowedValues, [
          'NORMAL',
          'SHUFFLE',
        ]);
      });
    }
  });

  group('direction and dataType values', () {
    // UDA 1.1 §2.5: "values are not case sensitive except where noted", and
    // neither element is noted.
    Direction? direction(String text) => Argument.fromXml(
      XmlDocument.parse(
        '<argument><name>A</name><direction>$text</direction></argument>',
      ).rootElement,
    ).direction;

    DataType? dataType(String children) =>
        parseStateVariable(children: children).dataType;

    test('read a direction in any casing and padding', () {
      for (final text in ['in', 'IN', 'In', ' in ', '\n  in\n']) {
        expect(direction(text), Direction.in_, reason: '"$text"');
      }
      expect(direction('OUT'), Direction.out);
    });

    test('read a dataType in any casing and padding', () {
      expect(dataType('<dataType>String</dataType>'), DataType.string);
      expect(dataType('<dataType> ui2 </dataType>'), DataType.ui2);
      expect(
        dataType('<dataType>DATETIME.TZ</dataType>'),
        DataType.dateTime_tz,
      );
      expect(dataType('<dataType>Bin.Base64</dataType>'), DataType.bin_base64);
    });

    test('read an unknown value as null, as an absent one', () {
      expect(direction('inout'), isNull);
      expect(dataType('<dataType>int4</dataType>'), isNull);
      expect(dataType(''), isNull);
    });
  });
}
