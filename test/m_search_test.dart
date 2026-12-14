import 'package:test/test.dart';
import 'package:upnp_client/src/discovery/m_search.dart';
import 'package:upnp_client/src/utils/user_agent.dart';

void main() {
  // UDA 1.1 §1.3.2: MX MUST be at least 1, a device MAY answer as late as MX
  // seconds after the search, and the control point SHOULD wait that long.
  group('mxFor', () {
    test('leaves a second of the timeout for the description fetch', () {
      expect(mxFor(const Duration(seconds: 2)), 1);
      expect(mxFor(const Duration(seconds: 3)), 2);
      expect(mxFor(const Duration(milliseconds: 3999)), 2);
    });

    test('stays at 3, the value searches always sent, for longer timeouts', () {
      expect(mxFor(const Duration(seconds: 4)), 3);
      expect(mxFor(const Duration(seconds: 5)), 3, reason: 'the default');
      expect(mxFor(const Duration(minutes: 1)), 3);
    });

    test('is 1, the least MX may be, for a timeout under two seconds', () {
      expect(mxFor(const Duration(milliseconds: 1999)), 1);
      expect(mxFor(const Duration(milliseconds: 200)), 1);
      expect(mxFor(Duration.zero), 1);
    });
  });

  group('mSearchRequest', () {
    test('follows the §1.3.2 template, blank line included', () {
      expect(
        mSearchRequest(
          host: '239.255.255.250:1900',
          searchTarget: 'ssdp:all',
          mx: 2,
        ),
        'M-SEARCH * HTTP/1.1\r\n'
        'HOST: 239.255.255.250:1900\r\n'
        'MAN: "ssdp:discover"\r\n'
        'MX: 2\r\n'
        'ST: ssdp:all\r\n'
        'USER-AGENT: $userAgent\r\n'
        '\r\n',
      );
    });
  });
}
