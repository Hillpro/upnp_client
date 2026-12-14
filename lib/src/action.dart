import 'package:upnp_client/src/service.dart';
import 'package:upnp_client/src/utils/diagnostics.dart';
import 'package:upnp_client/src/utils/xml_utils.dart';
import 'package:xml/xml.dart';

/// An UPnP Action
class Action {
  /// The service that provides this action
  final Service service;

  /// The xml element the properties of this object were initialized from
  final XmlElement xml;

  /// The name of this action
  String? name;

  /// The list of arguments of this action
  List<Argument> arguments = [];

  /// Throws a [FormatException] when [xml] is not an `<action>` element.
  Action.fromXml(this.service, this.xml) {
    xml.expectName('action');

    name = xml.upnpText('name');
    arguments = xml.loadList('argumentList', 'argument', Argument.fromXml);
  }

  @override
  String toString() =>
      buildDescription(runtimeType, describeFields(), describeChildren());

  Map<String, dynamic> describeFields() => {'name': name};

  Map<String, List> describeChildren() => {'arguments': arguments};
}

/// An UPnP Action Argument
class Argument {
  /// The xml element the properties of this object were initialized from
  final XmlElement xml;

  /// The name of this argument
  String? name;

  /// The direction of this argument
  ///
  /// Null when `<direction>` is absent or neither `in` nor `out`, in any
  /// casing; [xml] keeps the text the device sent.
  Direction? direction;

  /// Whether this argument is the action's return value
  ///
  /// Parsed from the `<retval/>` marker. UDA 1.1 §2.5 makes it OPTIONAL and
  /// allows it on at most one argument, the first out argument.
  bool isReturnValue = false;

  /// The name of the state variable related to this argument
  String? relatedStateVariable;

  /// Throws a [FormatException] when [xml] is not an `<argument>` element.
  Argument.fromXml(this.xml) {
    xml.expectName('argument');

    name = xml.upnpText('name');
    direction = xml.upnpEnum(
      'direction',
      Direction.values,
      (value) => value.value,
    );
    isReturnValue = xml.upnpElement('retval') != null;
    relatedStateVariable = xml.upnpText('relatedStateVariable') ?? '';
  }

  @override
  String toString() {
    return buildDescription(runtimeType, describeFields());
  }

  Map<String, dynamic> describeFields() => {
    'name': name,
    'direction': direction,
    'isReturnValue': isReturnValue,
    'relatedStateVariable': relatedStateVariable,
  };
}

/// The direction of an UPnP Action Argument
enum Direction {
  in_('in'),
  out('out');

  const Direction(this.value);

  final String value;
}
