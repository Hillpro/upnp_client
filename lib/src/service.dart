import 'dart:convert';
import 'dart:io';
import 'package:upnp_client/src/services/av_transport.dart';
import 'package:upnp_client/src/services/connection_manager.dart';
import 'package:upnp_client/src/services/rendering_control.dart';
import 'package:upnp_client/src/services/wan_connection.dart';
import 'package:upnp_client/src/action.dart';
import 'package:upnp_client/src/device.dart';
import 'package:upnp_client/src/upnp_exception.dart';
import 'package:upnp_client/src/utils/http_client.dart';
import 'package:upnp_client/src/types/data_type.dart';
import 'package:upnp_client/src/types/data_type_parsers.dart';
import 'package:upnp_client/src/types/upnp_service_type.dart';
import 'package:upnp_client/src/utils/diagnostics.dart';
import 'package:upnp_client/src/utils/xml_utils.dart';
import 'package:xml/xml.dart';

const String _soapEnvelopeNs = 'http://schemas.xmlsoap.org/soap/envelope/';
const String _soapEncodingNs = 'http://schemas.xmlsoap.org/soap/encoding/';

/// UDA 1.1 §3.2.2 — actions must complete within 30 seconds.
const _actionTimeout = Duration(seconds: 30);

/// An UPnP Service
class Service {
  /// The device that provides this service
  final Device device;

  /// The xml element the properties of this object were initialized from
  final XmlElement xml;

  /// The service type, as the `<serviceType>` element declares it, including
  /// its version.
  String? type;

  /// The standard type this service implements, whatever version [type]
  /// declares, or null when it is a vendor service the package does not know.
  ///
  /// Prefer this over comparing [type] directly: UDA 1.1 §1.3.2 makes a higher
  /// version compatible with the one it extends, so a literal string match
  /// against `...:AVTransport:1` misses an `...:AVTransport:2` device that
  /// answers the same actions.
  UpnpServiceType? get standardType => UpnpServiceType.tryParse(type);

  /// The service ID
  String? id;

  /// The location of the service description
  String? url;

  /// The location for service control
  String? controlUrl;

  /// The location for service eventing
  String? eventSubUrl;

  /// Builds a [Service], returning the subclass matching its `serviceType`.
  ///
  /// Throws a [FormatException] when [xml] is not a `<service>` element.
  static Service fromXmlTyped(Device device, XmlElement xml) =>
      switch (UpnpServiceType.tryParse(xml.upnpUri('serviceType'))) {
        UpnpServiceType.renderingControl => RenderingControlService.fromXml(
          device,
          xml,
        ),
        UpnpServiceType.connectionManager => ConnectionManagerService.fromXml(
          device,
          xml,
        ),
        UpnpServiceType.avTransport => AvTransportService.fromXml(device, xml),
        UpnpServiceType.wanIpConnection => WanIpConnectionService.fromXml(
          device,
          xml,
        ),
        UpnpServiceType.wanPppConnection => WanPppConnectionService.fromXml(
          device,
          xml,
        ),
        _ => Service.fromXml(device, xml),
      };

  /// Builds a plain [Service].
  ///
  /// Throws a [FormatException] when [xml] is not a `<service>` element. The
  /// type, ID and URLs are `xsd:anyURI`, so their surrounding whitespace is
  /// dropped.
  Service.fromXml(this.device, this.xml) {
    xml.expectName('service');

    type = xml.upnpUri('serviceType');
    id = xml.upnpUri('serviceId');
    url = xml.upnpUri('SCPDURL');
    controlUrl = xml.upnpUri('controlURL');
    eventSubUrl = xml.upnpUri('eventSubURL');
  }

  Future<ServiceDescription> getDescription() async {
    if (device.urlBase == null || url == null) {
      throw Exception('ERROR: Invalid Device or Service URL!');
    }

    final httpClient = directHttpClient(connectionTimeout: _actionTimeout);
    try {
      return await _fetchDescription(httpClient).timeout(_actionTimeout);
    } finally {
      // force, or a connection the timeout abandoned mid-body stays open:
      // a plain close leaves active connections alone. Nothing is lost by it
      // here, since the client is built and discarded per call.
      httpClient.close(force: true);
    }
  }

  Future<ServiceDescription> _fetchDescription(HttpClient httpClient) async {
    final Uri descriptionUrl = _resolveUrl(url!);
    final HttpClientRequest request = await httpClient.getUrl(descriptionUrl);
    final HttpClientResponse response = await request.close();
    final String body = await response.transform(utf8.decoder).join();

    // UDA 1.1 §2.11 defines the description response as "200 OK";
    // anything else is an error page rather than XML.
    if (response.statusCode != 200) {
      throw Exception(
        'ERROR: Service description request failed with status '
        '${response.statusCode}: $descriptionUrl',
      );
    }

    final XmlElement serviceDescXml = XmlDocument.parse(body).rootElement;
    return ServiceDescription.fromXml(this, serviceDescXml);
  }

  Future<XmlElement> sendToControlUrl(String name, XmlElement body) async {
    if (device.urlBase == null || controlUrl == null) {
      throw Exception('ERROR: Invalid Device or Service Control URL');
    }

    final XmlBuilder builder = XmlBuilder();
    // UDA 1.1 §3.2.1: the request MUST follow the template, which opens with
    // `<?xml version="1.0"?>`.
    builder.declaration();
    builder.element(
      'Envelope',
      // ignore: deprecated_member_use
      namespace: _soapEnvelopeNs,
      // ignore: deprecated_member_use
      namespaces: {_soapEnvelopeNs: 's'},
      attributes: {'s:encodingStyle': _soapEncodingNs},
      nest: () {
        // ignore: deprecated_member_use
        builder.element('Body', namespace: _soapEnvelopeNs, nest: body);
      },
    );
    final String xmlReq = builder.buildDocument().toXmlString();

    final httpClient = directHttpClient(connectionTimeout: _actionTimeout);
    try {
      return await _postAction(
        httpClient,
        name,
        xmlReq,
      ).timeout(_actionTimeout);
    } finally {
      // See [getDescription]: force, or the timeout leaves a socket open.
      httpClient.close(force: true);
    }
  }

  Future<XmlElement> _postAction(
    HttpClient httpClient,
    String name,
    String xmlReq,
  ) async {
    final HttpClientRequest request = await httpClient.postUrl(
      _resolveUrl(controlUrl!),
    );
    request.headers.set('SOAPACTION', '"$type#$name"');
    request.headers.set('Content-Type', 'text/xml; charset="utf-8"');
    request.headers.set('Content-Length', utf8.encode(xmlReq).length);
    request.write(xmlReq);
    final HttpClientResponse response = await request.close();

    final String respBody = await response
        .cast<List<int>>()
        .transform(utf8.decoder)
        .join();

    XmlElement? soapBody;
    try {
      final XmlDocument xmlResp = XmlDocument.parse(respBody);
      if (xmlResp.rootElement.name.local == 'Envelope') {
        soapBody = xmlResp.rootElement.getElement(
          'Body',
          // ignore: deprecated_member_use
          namespace: _soapEnvelopeNs,
        );
      }
    } on XmlException {
      // Body is not XML (plain text or HTML error page).
    }

    // A fault is a fault whatever the status line says. UDA 1.1 §3.2.5 pairs
    // one with HTTP 500, but devices do return them under 200, and reading
    // the status first would drop the error code the device took the trouble
    // to send.
    if (soapBody != null) {
      final upnpEx = UPnPException.tryParseFromBody(soapBody, actionName: name);
      if (upnpEx != null) throw upnpEx;
    }

    if (response.statusCode != 200) {
      throw Exception(
        'ERROR: Failed posting action $name, HTTP '
        '${response.statusCode}!\n$respBody',
      );
    }

    if (soapBody == null) {
      throw Exception('ERROR: Invalid SOAP response!\n$respBody');
    }

    return soapBody;
  }

  /// Resolves a relative service [path] against the device's URL base.
  ///
  /// Per UDA 1.1 §2.3, urlBase is either the absolute URLBase from the device
  /// description (UDA 1.0) or the LOCATION URL (UDA 1.1).
  Uri _resolveUrl(String path) => Uri.parse(device.urlBase!).resolve(path);

  Future<Map<String, String>> invokeAction(
    String name,
    Map<String, dynamic> args,
  ) async {
    if (type == null) throw Exception('ERROR: Invalid Service Type');

    final XmlBuilder builder = XmlBuilder();
    builder.element(
      name,
      // ignore: deprecated_member_use
      namespace: type!,
      // ignore: deprecated_member_use
      namespaces: {type!: 'u'},
      nest: () {
        for (final it in args.entries) {
          builder.element(it.key, nest: it.value);
        }
      },
    );

    final XmlElement respXml = await sendToControlUrl(
      name,
      builder.buildDocument().rootElement,
    );

    // Not by namespace alone (see getElementAnyNs for the order). UDA 1.1
    // §3.2.2 requires the device to echo the request namespace, so a `...:1`
    // request should come back in `...:1` - but a device that answers in
    // another version of its own service type is still answering, and
    // dropping the out arguments over it would undo the version-independent
    // matching.
    final XmlElement? respEl = respXml.getElementAnyNs(
      '${name}Response',
      namespace: type!,
    );

    // Its absence is the only signal that the body was not the response to
    // this action; an action with no out arguments returns the element empty.
    if (respEl == null) {
      throw Exception(
        'ERROR: SOAP response to $name carries no <${name}Response>!\n'
        '${respXml.toXmlString()}',
      );
    }

    final Map<String, String> map = <String, String>{};
    for (final arg in respEl.childElements) {
      map[arg.name.local] = arg.innerText;
    }
    return map;
  }

  @override
  String toString() => buildDescription(runtimeType, describeFields());

  Map<String, dynamic> describeFields() => {'type': type, 'id': id};
}

/// An UPnP Service Description
class ServiceDescription {
  /// The service this description belongs to
  final Service service;

  /// The xml element the properties of this object were initialized from
  final XmlElement xml;

  /// The list of actions provided by this service
  List<Action> actions = [];

  /// The list of state variables provided by this service
  List<StateVariable> stateVariables = [];

  /// Throws a [FormatException] when [xml] is not an `<scpd>` element.
  ServiceDescription.fromXml(this.service, this.xml) {
    xml.expectName('scpd');

    actions = xml.loadList(
      'actionList',
      'action',
      (xml) => Action.fromXml(service, xml),
    );
    stateVariables = xml.loadList(
      'serviceStateTable',
      'stateVariable',
      StateVariable.fromXml,
    );
  }

  @override
  String toString() =>
      buildDescription(runtimeType, describeFields(), describeChildren());

  Map<String, dynamic> describeFields() => {};

  Map<String, List> describeChildren() => {
    'actions': actions,
    'stateVariables': stateVariables,
  };
}

/// An UPnP State Variable
class StateVariable {
  /// The xml element the properties of this object were initialized from
  final XmlElement xml;

  /// The name of this state variable
  String? name;

  /// Whether event messages will be generated when the value of this state
  /// variable changes
  ///
  /// UDA 1.1 §2.5 - the `sendEvents` attribute is OPTIONAL and defaults to
  /// "yes", so a variable that omits it is evented.
  bool sendEventsAttribute = true;

  /// Whether events for this state variable are multicast as well as unicast
  ///
  /// UDA 1.1 §2.5 - the `multicast` attribute is OPTIONAL and defaults to
  /// "no". UDA 1.0 has no such attribute, so a 1.0 device never sets it.
  bool multicastAttribute = false;

  /// The data type of this state variable
  ///
  /// Null when `<dataType>` is absent or names no type UDA defines, in any
  /// casing; [xml] keeps the text the device sent.
  DataType? dataType;

  /// The expected initial value of this state variable, as the device wrote it
  ///
  /// Parsed from `<defaultValue>`, which UDA 1.1 §2.5 RECOMMENDS.
  String? defaultValue;

  /// The list of allowed values of this state variable
  List<String> allowedValues = [];

  /// The bounds of this numeric state variable, or null when it declares none
  ///
  /// UDA 1.1 §2.5 allows at most one of `<allowedValueList>` and
  /// `<allowedValueRange>`. Both are read as sent, so a device that breaks
  /// the rule fills both this and [allowedValues].
  AllowedValueRange? allowedValueRange;

  /// Throws a [FormatException] when [xml] is not a `<stateVariable>`
  /// element.
  StateVariable.fromXml(this.xml) {
    xml.expectName('stateVariable');

    name = xml.upnpText('name');
    // UDA 1.1 §2.5 - `sendEvents` is OPTIONAL and its default is "yes", so an
    // absent attribute means the variable IS evented; §4.4 says the same in
    // as many words. The normative text spells the values "yes"/"no" while
    // UDA 1.1's own appendix B schema spells them "1"/"0", so a device may
    // send either form and [parseUpnpBool] accepts both.
    sendEventsAttribute = parseUpnpBool(
      xml.getAttribute('sendEvents') ?? 'yes',
    );
    // Spelled both ways too, and the schema's default is "0".
    multicastAttribute = parseUpnpBool(xml.getAttribute('multicast') ?? 'no');
    dataType = xml.upnpEnum('dataType', DataType.values, (type) => type.value);
    defaultValue = xml.upnpText('defaultValue');
    allowedValues = xml.loadList(
      'allowedValueList',
      'allowedValue',
      (xml) => xml.innerText,
    );
    final range = xml.upnpElement('allowedValueRange');
    allowedValueRange = range == null ? null : AllowedValueRange.fromXml(range);
  }

  @override
  String toString() {
    return buildDescription(runtimeType, describeFields());
  }

  Map<String, dynamic> describeFields() => {
    'name': name,
    'sendEventsAttribute': sendEventsAttribute,
    'multicastAttribute': multicastAttribute,
    'dataType': dataType,
    'defaultValue': defaultValue,
    'allowedValues': allowedValues,
    'allowedValueRange': allowedValueRange,
  };
}

/// The bounds a numeric state variable's value must fall within
///
/// Parsed from `<allowedValueRange>`. UDA 1.1 §2.5 gives each bound in the
/// variable's own type, and the service schema types all three as
/// `xsd:double`, the IEEE double an `r8` is. A bound that is absent or not a
/// number reads as null.
///
/// A double holds every integer only up to 2^53, and about 15 significant
/// digits in all, so the extremes of a `ui8`, `i8` or `fixed.14.4` range are
/// rounded: a `ui8` maximum of 18446744073709551615 reads as 2^64. The text
/// the device sent stays in [StateVariable.xml].
class AllowedValueRange {
  /// The inclusive lower bound, REQUIRED by §2.5
  final double? minimum;

  /// The inclusive upper bound, REQUIRED by §2.5
  final double? maximum;

  /// The increment between allowed values, RECOMMENDED by §2.5
  ///
  /// When it is null, §2.5 makes the step 1 for an integer type and allows
  /// any value within the bounds for any other.
  final double? step;

  AllowedValueRange.fromXml(XmlElement xml)
    : minimum = parseUpnpR8(xml.upnpText('minimum')),
      maximum = parseUpnpR8(xml.upnpText('maximum')),
      step = parseUpnpR8(xml.upnpText('step'));

  @override
  String toString() => buildDescription(runtimeType, describeFields());

  Map<String, dynamic> describeFields() => {
    'minimum': minimum,
    'maximum': maximum,
    'step': step,
  };
}
