import 'package:xml/xml.dart';

extension XmlElementUtils on XmlElement {
  /// Builds a [T] from each `<itemName>` child of the `<listName>` child.
  ///
  /// UDA 1.1 §2.3: control points MUST ignore unknown elements, so only items
  /// named [itemName], unprefixed, are built: the same rule the item
  /// constructors check, so a vendor's `<v:service>` is skipped, not fatal.
  List<T> loadList<T>(
    String listName,
    String itemName,
    T Function(XmlElement) create,
  ) {
    final xmlList = getElement(listName);
    if (xmlList == null) return [];
    return [for (final item in xmlList.findElements(itemName)) create(item)];
  }

  /// Finds a child element by [localName]: one in [namespace] first, then an
  /// unprefixed one, then one with any prefix.
  ///
  /// The order keeps a vendor's `<v:errorCode>` from winning over the real,
  /// unprefixed `<errorCode>` of the same parent.
  XmlElement? getElementAnyNs(String localName, {String? namespace}) {
    final named = childElements.where((e) => e.name.local == localName);
    return named
            .where((e) => namespace != null && e.name.namespaceUri == namespace)
            .firstOrNull ??
        named.where((e) => e.name.prefix == null).firstOrNull ??
        named.firstOrNull;
  }
}
