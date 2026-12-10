import 'package:xml/xml.dart';

extension XmlElementUtils on XmlElement {
  /// Builds a [T] from each `<itemName>` child of the `<listName>` child.
  ///
  /// UDA 1.1 §2.3 and §2.5: control points MUST ignore unknown elements, so
  /// only children named [itemName] as written are built, and a vendor's
  /// `<v:service>` is skipped.
  List<T> loadList<T>(
    String listName,
    String itemName,
    T Function(XmlElement) create,
  ) {
    final xmlList = getElement(listName);
    if (xmlList == null) return [];
    return [for (final item in xmlList.findElements(itemName)) create(item)];
  }

  /// Finds a child element by [localName]: one in [namespace] first, then one
  /// in no namespace, then one in any namespace.
  ///
  /// The order keeps a vendor's `errorCode`, prefixed or in its own default
  /// namespace, from winning over the real one of the same parent.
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
