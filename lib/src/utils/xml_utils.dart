import 'package:collection/collection.dart';
import 'package:xml/xml.dart';

extension XmlElementUtils on XmlElement {
  /// Throws a [FormatException] unless this element's local name is [name].
  ///
  /// Only the local name counts, so `<d:device>` passes for `device` (UDA 1.1
  /// §2.2: namespace prefixes are free).
  void expectName(String name) {
    if (this.name.local != name) {
      throw FormatException(
        'Expected a <$name> element, got <${this.name.qualified}>',
      );
    }
  }

  /// The children named [localName] in no namespace, in this element's, or
  /// in a UPnP description namespace.
  ///
  /// Matching the local name accepts a description written with a prefix
  /// (UDA 1.1 §2.2), and matching the namespace keeps a vendor element of the
  /// same name in another namespace out (§2.3 and §2.5 have control points
  /// ignore it). A UDA 1.0 description with no namespace still matches.
  /// For descriptions and SCPDs; SOAP bodies use [getElementAnyNs].
  Iterable<XmlElement> upnpElements(String localName) {
    final namespace = name.namespaceUri;
    return childElements.where((child) {
      final childNamespace = child.name.namespaceUri;
      return child.name.local == localName &&
          (childNamespace == null ||
              childNamespace == namespace ||
              _descriptionNamespaces.contains(childNamespace));
    });
  }

  static const _descriptionNamespaces = {
    'urn:schemas-upnp-org:device-1-0',
    'urn:schemas-upnp-org:service-1-0',
  };

  /// The first of [upnpElements], or null.
  XmlElement? upnpElement(String localName) =>
      upnpElements(localName).firstOrNull;

  /// The text of [upnpElement], as sent.
  String? upnpText(String localName) => upnpElement(localName)?.innerText;

  /// The text of [upnpElement] without surrounding whitespace, for the
  /// `xsd:anyURI` elements, whose schema type collapses it.
  String? upnpUri(String localName) => upnpText(localName)?.trim();

  /// The member of [values] whose [valueOf] is the text of [upnpElement],
  /// matched in any ASCII casing and without surrounding whitespace, since
  /// UDA 1.1 §2.5 makes values case insensitive. Null when the element is
  /// absent or names no member.
  T? upnpEnum<T>(
    String localName,
    Iterable<T> values,
    String Function(T) valueOf,
  ) {
    final text = upnpText(localName)?.trim();
    if (text == null) return null;
    return values.firstWhereOrNull(
      (value) => equalsIgnoreAsciiCase(valueOf(value), text),
    );
  }

  /// Builds a [T] from each `<itemName>` child of the `<listName>` child.
  ///
  /// UDA 1.1 §2.3 and §2.5: control points MUST ignore unknown elements, so
  /// only children named [itemName] in the UPnP namespace are built, and a
  /// vendor's `<v:service>` is skipped.
  List<T> loadList<T>(
    String listName,
    String itemName,
    T Function(XmlElement) create,
  ) {
    final xmlList = upnpElement(listName);
    if (xmlList == null) return [];
    return [for (final item in xmlList.upnpElements(itemName)) create(item)];
  }

  /// Finds a child element by [localName]: one in [namespace] first, then one
  /// in no namespace, then one in any namespace.
  ///
  /// The order keeps a vendor's `errorCode`, prefixed or in its own default
  /// namespace, from winning over the real one of the same parent. For SOAP
  /// bodies; descriptions use [upnpElements], which skips foreign elements.
  XmlElement? getElementAnyNs(String localName, {String? namespace}) {
    final named = childElements.where((e) => e.name.local == localName);
    return (namespace == null
            ? null
            : named
                  .where((e) => e.name.namespaceUri == namespace)
                  .firstOrNull) ??
        named.where((e) => e.name.namespaceUri == null).firstOrNull ??
        named.firstOrNull;
  }
}
