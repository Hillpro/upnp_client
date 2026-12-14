import 'package:test/test.dart';
import 'package:upnp_client/src/utils/csv.dart';

// ContentDirectory:1 §2.3.1: "\\" is a backslash and "\," a comma inside a
// CSV entry. Table 6 gives "Smith\, Fred,Jones\, Davey" as a list of 2 names.
void main() {
  group('splitUpnpCsv', () {
    test('splits a plain list on every comma', () {
      expect(splitUpnpCsv('a,b,c'), ['a', 'b', 'c']);
    });

    test('keeps an escaped comma inside its entry', () {
      expect(splitUpnpCsv(r'Smith\, Fred,Jones\, Davey'), [
        'Smith, Fred',
        'Jones, Davey',
      ]);
    });

    test('reads an escaped backslash as one backslash', () {
      expect(splitUpnpCsv(r'C:\\media,x'), [r'C:\media', 'x']);
    });

    test('ends the entry after an escaped backslash before a comma', () {
      expect(splitUpnpCsv(r'a\\,b'), [r'a\', 'b']);
    });

    test('keeps a backslash before any other character', () {
      expect(splitUpnpCsv(r'C:\media,a\b'), [r'C:\media', r'a\b']);
    });

    test('keeps a trailing lone backslash', () {
      expect(splitUpnpCsv(r'a,b\'), ['a', r'b\']);
    });

    test('keeps empty entries and white space for the caller', () {
      expect(splitUpnpCsv(' a,,b '), [' a', '', 'b ']);
      expect(splitUpnpCsv(''), ['']);
    });
  });
}
