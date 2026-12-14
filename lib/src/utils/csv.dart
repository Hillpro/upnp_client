/// Splits a UPnP CSV list into its entries and undoes the escaping of
/// ContentDirectory:1 §2.3.1: `\,` is a comma inside an entry and `\\` a
/// backslash.
///
/// A backslash before any other character, or at the very end, is kept as it
/// is, so a device that never escapes reads as before unless a literal
/// backslash precedes a comma or another backslash. Entries are
/// neither trimmed nor dropped when empty; that is the caller's choice, since
/// §2.5.1.1 makes white space part of a non-numeric value.
List<String> splitUpnpCsv(String csv) {
  final entries = <String>[];
  final entry = StringBuffer();
  for (var i = 0; i < csv.length; i++) {
    final char = csv[i];
    if (char == ',') {
      entries.add(entry.toString());
      entry.clear();
    } else if (char == r'\' && i + 1 < csv.length && _escapable(csv[i + 1])) {
      entry.write(csv[++i]);
    } else {
      entry.write(char);
    }
  }
  entries.add(entry.toString());
  return entries;
}

bool _escapable(String char) => char == ',' || char == r'\';
