// Blanket suppression, tests only: this file reads XML through xml's
// deprecated `namespace` argument (see pubspec.yaml). Safe to widen here
// because it cannot hide this package's own deprecations, which report under
// the separate `deprecated_member_use_from_same_package` name. lib/ keeps
// line-level ignores, where an unrelated deprecation must still surface.
// ignore_for_file: deprecated_member_use

import 'dart:io';

import 'package:xml/xml.dart';

/// A device description exercising metadata, icons, several service types and
/// an embedded device. Uses the real default namespace, as devices do.
///
/// The tolerant case: it declares specVersion 1.0 and puts modelDescription
/// after modelName, an order UDA 1.0 §2.1 calls insignificant and UDA 1.1
/// Appendix B.1 tells control points to expect, though device-1-0.xsd
/// rejects it. [uda11DescriptionXml] is the schema-valid counterpart.
const deviceDescriptionXml = '''
<?xml version="1.0"?>
<root xmlns="urn:schemas-upnp-org:device-1-0">
  <specVersion><major>1</major><minor>0</minor></specVersion>
  <URLBase>http://192.168.1.50:8080/base/</URLBase>
  <device>
    <deviceType>urn:schemas-upnp-org:device:MediaRenderer:1</deviceType>
    <friendlyName>Living Room</friendlyName>
    <manufacturer>Acme</manufacturer>
    <manufacturerURL>http://acme.example</manufacturerURL>
    <modelName>Speaker</modelName>
    <modelNumber>S-1</modelNumber>
    <modelDescription>A speaker</modelDescription>
    <modelURL>http://acme.example/s1</modelURL>
    <serialNumber>SN123</serialNumber>
    <UDN>uuid:11111111-2222-3333-4444-555555555555</UDN>
    <UPC>012345678905</UPC>
    <iconList>
      <icon>
        <mimetype>image/png</mimetype>
        <width>48</width><height>48</height><depth>24</depth>
        <url>/icon48.png</url>
      </icon>
    </iconList>
    <serviceList>
      <service>
        <serviceType>urn:schemas-upnp-org:service:AVTransport:1</serviceType>
        <serviceId>urn:upnp-org:serviceId:AVTransport</serviceId>
        <SCPDURL>AVTransport.xml</SCPDURL>
        <controlURL>AVTransport/control</controlURL>
        <eventSubURL>AVTransport/event</eventSubURL>
      </service>
      <service>
        <serviceType>urn:schemas-upnp-org:service:RenderingControl:1</serviceType>
        <serviceId>urn:upnp-org:serviceId:RenderingControl</serviceId>
        <SCPDURL>/abs/RenderingControl.xml</SCPDURL>
        <controlURL>/abs/RenderingControl/control</controlURL>
        <eventSubURL>/abs/RenderingControl/event</eventSubURL>
      </service>
      <service>
        <serviceType>urn:schemas-upnp-org:service:ConnectionManager:2</serviceType>
        <serviceId>urn:upnp-org:serviceId:ConnectionManager</serviceId>
        <SCPDURL>ConnectionManager.xml</SCPDURL>
        <controlURL>ConnectionManager/control</controlURL>
        <eventSubURL>ConnectionManager/event</eventSubURL>
      </service>
      <service>
        <serviceType>urn:schemas-upnp-org:service:SomethingElse:1</serviceType>
        <serviceId>urn:upnp-org:serviceId:SomethingElse</serviceId>
        <SCPDURL>Other.xml</SCPDURL>
        <controlURL>Other/control</controlURL>
        <eventSubURL>Other/event</eventSubURL>
      </service>
    </serviceList>
    <deviceList>
      <device>
        <deviceType>urn:schemas-upnp-org:device:Embedded:1</deviceType>
        <friendlyName>Embedded</friendlyName>
        <manufacturer>Acme</manufacturer>
        <modelName>Embedded speaker</modelName>
        <UDN>uuid:99999999-8888-7777-6666-555555555555</UDN>
        <serviceList>
          <service>
            <serviceType>urn:schemas-upnp-org:service:AVTransport:1</serviceType>
            <serviceId>urn:upnp-org:serviceId:AVTransport</serviceId>
            <SCPDURL>embedded/AVTransport.xml</SCPDURL>
            <controlURL>embedded/control</controlURL>
            <eventSubURL>embedded/event</eventSubURL>
          </service>
        </serviceList>
      </device>
    </deviceList>
    <presentationURL>/presentation.html</presentationURL>
  </device>
</root>
''';

/// An InternetGatewayDevice description, nesting the WAN connection service
/// two `deviceList` levels down as IGD:1 §2.2 requires. The root device holds
/// no connection service, which is the point.
const igdDescriptionXml = '''
<?xml version="1.0"?>
<root xmlns="urn:schemas-upnp-org:device-1-0">
  <specVersion><major>1</major><minor>0</minor></specVersion>
  <device>
    <deviceType>urn:schemas-upnp-org:device:InternetGatewayDevice:1</deviceType>
    <friendlyName>Gateway</friendlyName>
    <manufacturer>Acme</manufacturer>
    <modelName>Router</modelName>
    <UDN>uuid:aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee</UDN>
    <serviceList>
      <service>
        <serviceType>urn:schemas-upnp-org:service:Layer3Forwarding:1</serviceType>
        <serviceId>urn:upnp-org:serviceId:L3Forwarding1</serviceId>
        <SCPDURL>L3F.xml</SCPDURL>
        <controlURL>L3F/control</controlURL>
        <eventSubURL>L3F/event</eventSubURL>
      </service>
    </serviceList>
    <deviceList>
      <device>
        <deviceType>urn:schemas-upnp-org:device:WANDevice:1</deviceType>
        <friendlyName>WAN Device</friendlyName>
        <manufacturer>Acme</manufacturer>
        <modelName>Router</modelName>
        <UDN>uuid:11111111-1111-1111-1111-111111111111</UDN>
        <serviceList>
          <service>
            <serviceType>urn:schemas-upnp-org:service:WANCommonInterfaceConfig:1</serviceType>
            <serviceId>urn:upnp-org:serviceId:WANCommonIFC1</serviceId>
            <SCPDURL>WANCommonIFC.xml</SCPDURL>
            <controlURL>WANCommonIFC/control</controlURL>
            <eventSubURL>WANCommonIFC/event</eventSubURL>
          </service>
        </serviceList>
        <deviceList>
          <device>
            <deviceType>urn:schemas-upnp-org:device:WANConnectionDevice:1</deviceType>
            <friendlyName>WAN Connection Device</friendlyName>
            <manufacturer>Acme</manufacturer>
            <modelName>Router</modelName>
            <UDN>uuid:22222222-2222-2222-2222-222222222222</UDN>
            <serviceList>
              <service>
                <serviceType>urn:schemas-upnp-org:service:WANIPConnection:1</serviceType>
                <serviceId>urn:upnp-org:serviceId:WANIPConn1</serviceId>
                <SCPDURL>WANIPConn.xml</SCPDURL>
                <controlURL>WANIPConn/control</controlURL>
                <eventSubURL>WANIPConn/event</eventSubURL>
              </service>
            </serviceList>
          </device>
        </deviceList>
      </device>
    </deviceList>
  </device>
</root>
''';

/// A UDA 1.1 description that validates against device-1-0.xsd: template
/// order, every REQUIRED element, and vendor elements at each point the
/// schema leaves open to another namespace.
///
/// Every device here carries a serviceList, which device-1-0.xsd requires
/// although UDA 1.1 §2.3 makes it OPTIONAL.
const uda11DescriptionXml = '''
<?xml version="1.0"?>
<root xmlns="urn:schemas-upnp-org:device-1-0" configId="7">
  <specVersion><major>1</major><minor>1</minor></specVersion>
  <device>
    <deviceType>urn:schemas-upnp-org:device:MediaRenderer:1</deviceType>
    <friendlyName>Kitchen</friendlyName>
    <manufacturer>Acme</manufacturer>
    <manufacturerURL>http://acme.example</manufacturerURL>
    <modelDescription>A speaker</modelDescription>
    <modelName>Speaker</modelName>
    <modelNumber>S-2</modelNumber>
    <modelURL>http://acme.example/s2</modelURL>
    <serialNumber>SN456</serialNumber>
    <UDN>uuid:33333333-4444-5555-6666-777777777777</UDN>
    <UPC>012345678905</UPC>
    <iconList>
      <icon>
        <mimetype>image/png</mimetype>
        <width>48</width><height>48</height><depth>24</depth>
        <url>/icon48.png</url>
      </icon>
      <v:X_icon xmlns:v="urn:example-com:vendor">x</v:X_icon>
    </iconList>
    <serviceList>
      <service>
        <serviceType>urn:schemas-upnp-org:service:AVTransport:1</serviceType>
        <serviceId>urn:upnp-org:serviceId:AVTransport</serviceId>
        <SCPDURL>/AVTransport.xml</SCPDURL>
        <controlURL>/AVTransport/control</controlURL>
        <eventSubURL>/AVTransport/event</eventSubURL>
      </service>
      <service>
        <serviceType>urn:schemas-upnp-org:service:RenderingControl:1</serviceType>
        <serviceId>urn:upnp-org:serviceId:RenderingControl</serviceId>
        <SCPDURL>/RenderingControl.xml</SCPDURL>
        <controlURL>/RenderingControl/control</controlURL>
        <eventSubURL>/RenderingControl/event</eventSubURL>
      </service>
      <service>
        <serviceType>urn:schemas-upnp-org:service:ConnectionManager:1</serviceType>
        <serviceId>urn:upnp-org:serviceId:ConnectionManager</serviceId>
        <SCPDURL>/ConnectionManager.xml</SCPDURL>
        <controlURL>/ConnectionManager/control</controlURL>
        <eventSubURL>/ConnectionManager/event</eventSubURL>
      </service>
      <v:X_service xmlns:v="urn:example-com:vendor">x</v:X_service>
    </serviceList>
    <deviceList>
      <device>
        <deviceType>urn:example-com:device:Satellite:1</deviceType>
        <friendlyName>Satellite</friendlyName>
        <manufacturer>Acme</manufacturer>
        <modelName>Satellite speaker</modelName>
        <UDN>uuid:88888888-9999-aaaa-bbbb-cccccccccccc</UDN>
        <serviceList>
          <service>
            <serviceType>urn:example-com:service:Satellite:1</serviceType>
            <serviceId>urn:example-com:serviceId:Satellite</serviceId>
            <SCPDURL>/Satellite.xml</SCPDURL>
            <controlURL>/Satellite/control</controlURL>
            <eventSubURL>/Satellite/event</eventSubURL>
          </service>
        </serviceList>
      </device>
      <v:X_device xmlns:v="urn:example-com:vendor">x</v:X_device>
    </deviceList>
    <presentationURL>/presentation.html</presentationURL>
    <v:X_extension xmlns:v="urn:example-com:vendor">x</v:X_extension>
  </device>
  <v:X_root xmlns:v="urn:example-com:vendor">x</v:X_root>
</root>
''';

/// A `<device>` with [depth] embedded devices nested one in another.
String nestedDevicesXml(int depth) =>
    '${'<device><deviceList>' * depth}<device/>'
    '${'</deviceList></device>' * depth}';

/// [xml] rewritten so that every element in its default namespace carries
/// [prefix] instead, the form UDA 1.1 §2.2 allows and the schemas accept.
/// Elements already prefixed, such as the vendor ones, are left alone.
String withNamespacePrefix(String xml, String prefix) => xml
    .replaceFirst(RegExp(r' xmlns="'), ' xmlns:$prefix="')
    .replaceAllMapped(
      RegExp(r'<(/?)([A-Za-z_][\w.-]*)(?=[\s/>])'),
      (match) => '<${match[1]}$prefix:${match[2]}',
    );

/// An SCPD with one action and two state variables, one bounded by a range
/// and the other by a list.
///
/// It spells sendEvents "yes"/"no" as the UDA 1.1 §2.5 template prints it,
/// where service-1-0.xsd allows only "1"/"0". Devices send both forms.
const scpdXml = '''
<?xml version="1.0"?>
<scpd xmlns="urn:schemas-upnp-org:service-1-0">
  <specVersion><major>1</major><minor>0</minor></specVersion>
  <actionList>
    <action>
      <name>SetVolume</name>
      <argumentList>
        <argument>
          <name>InstanceID</name>
          <direction>in</direction>
          <relatedStateVariable>A_ARG_TYPE_InstanceID</relatedStateVariable>
        </argument>
        <argument>
          <name>CurrentVolume</name>
          <direction>out</direction>
          <retval/>
          <relatedStateVariable>Volume</relatedStateVariable>
        </argument>
      </argumentList>
    </action>
  </actionList>
  <serviceStateTable>
    <stateVariable sendEvents="yes">
      <name>Volume</name>
      <dataType>ui2</dataType>
      <defaultValue>20</defaultValue>
      <allowedValueRange>
        <minimum>0</minimum>
        <maximum>60</maximum>
        <step>1</step>
      </allowedValueRange>
    </stateVariable>
    <stateVariable sendEvents="no">
      <name>PlayMode</name>
      <dataType>string</dataType>
      <allowedValueList>
        <allowedValue>NORMAL</allowedValue>
        <allowedValue>SHUFFLE</allowedValue>
      </allowedValueList>
    </stateVariable>
  </serviceStateTable>
</scpd>
''';

const soapEnvelopeNs = 'http://schemas.xmlsoap.org/soap/envelope/';

/// A SOAP envelope whose body is [inner].
String soapResponse(String inner) =>
    '''
<?xml version="1.0"?>
<s:Envelope xmlns:s="$soapEnvelopeNs" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">
  <s:Body>$inner</s:Body>
</s:Envelope>''';

/// A SOAP fault carrying a UPnPError with [errorCode], as returned with
/// HTTP 500. [description] defaults to `Error <errorCode>`.
///
/// Its UPnPError children sit in the element's default namespace, as the
/// UDA 1.1 §3.2.5 template prints them, where control-1-0.xsd, which has no
/// elementFormDefault, wants them unqualified. Devices send both forms.
String soapFault(int errorCode, [String? description]) => soapResponse('''
<s:Fault>
  <faultcode>s:Client</faultcode>
  <faultstring>UPnPError</faultstring>
  <detail>
    <UPnPError xmlns="urn:schemas-upnp-org:control-1-0">
      <errorCode>$errorCode</errorCode>
      <errorDescription>${description ?? 'Error $errorCode'}</errorDescription>
    </UPnPError>
  </detail>
</s:Fault>''');

/// AVTransport's 701 fault, for a transition its current state does not allow.
final soapFaultXml = soapFault(701, 'Transition not available');

/// The `<Body>` of a SOAP [envelope].
XmlElement bodyOf(String envelope) => XmlDocument.parse(
  envelope,
).rootElement.getElement('Body', namespace: soapEnvelopeNs)!;

/// The action element of a SOAP request [envelope].
XmlElement actionOf(String envelope) => bodyOf(envelope).childElements.single;

/// The name and value of every argument of a SOAP request [envelope], in the
/// order sent.
List<(String, String)> argumentsOf(String envelope) => [
  for (final argument in actionOf(envelope).childElements)
    (argument.name.local, argument.innerText),
];

/// A vendor element in its own namespace, an unknown one in the UPnP
/// namespace, and vendor elements named like every list item: UDA 1.1 §2.3
/// has control points ignore them all.
final vendorElements = [
  '<v:extra xmlns:v="urn:example-com:vendor"><v:item/></v:extra>',
  '<X_unknown>1</X_unknown>',
  for (final item in [
    'service',
    'device',
    'icon',
    'action',
    'argument',
    'stateVariable',
    'allowedValue',
  ])
    '<v:$item xmlns:v="urn:example-com:vendor">x</v:$item>',
].join();

/// [xml] with [vendorElements] appended to the first `<listName>`.
String withVendorElements(String xml, List<String> listNames) {
  for (final listName in listNames) {
    xml = xml.replaceFirst('</$listName>', '$vendorElements</$listName>');
  }
  return xml;
}

/// A proxy on loopback that counts what reaches it and answers 502.
///
/// As overrides, it is the proxy every HttpClient reading the environment
/// is sent to, as `HTTP_PROXY=127.0.0.1:<port>` would do.
class RecordingProxy extends HttpOverrides {
  final HttpServer _server;
  var requests = 0;

  RecordingProxy._(this._server) {
    _server.listen((request) {
      requests++;
      request.response.statusCode = HttpStatus.badGateway;
      request.response.close();
    });
  }

  static Future<RecordingProxy> start() async =>
      RecordingProxy._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  @override
  String findProxyFromEnvironment(Uri url, Map<String, String>? environment) =>
      'PROXY 127.0.0.1:${_server.port}';

  Future<void> close() => _server.close(force: true);
}
