import 'package:xml/xml.dart';

extension XmlElementUtils on XmlElement {
  /// Builds a [T] from each `<itemName>` child of the `<listName>` child.
  ///
  /// UDA 1.1 §2.3: control points MUST ignore unknown elements, so only items
  /// named [itemName] in the list's own namespace are built.
  List<T> loadList<T>(
    String listName,
    String itemName,
    T Function(XmlElement) create,
  ) {
    final xmlList = getElement(listName);
    if (xmlList == null) return [];
    return [
      for (final item in xmlList.childElements)
        if (item.name.local == itemName &&
            item.name.namespaceUri == xmlList.name.namespaceUri)
          create(item),
    ];
  }

  /// Finds a child element by [localName], trying [namespace] first and
  /// falling back to a local-name-only scan.
  XmlElement? getElementAnyNs(String localName, {String? namespace}) =>
      // ignore: deprecated_member_use
      getElement(localName, namespace: namespace) ??
      childElements.where((e) => e.name.local == localName).firstOrNull;
}
