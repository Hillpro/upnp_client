import 'dart:io';

import 'package:test/test.dart';
import 'package:upnp_client/src/discovery/ssdp.dart';

void main() {
  group('searchResponseLocation', () {
    List<String> response({
      String status = 'HTTP/1.1 200 OK',
      String location = 'LOCATION: http://192.168.1.20:49152/desc.xml',
    }) => [
      status,
      'CACHE-CONTROL: max-age=1800',
      'ST: upnp:rootdevice',
      location,
      '',
      '',
    ];

    test('reads LOCATION as the device wrote it', () {
      expect(
        searchResponseLocation(
          response(location: 'Location:  http://HOST:80/Desc.xml '),
        ),
        'http://HOST:80/Desc.xml',
        reason: 'field names are not case sensitive (UDA 1.1 §1.3.3)',
      );
    });

    test('accepts https', () {
      expect(
        searchResponseLocation(response(location: 'LOCATION: https://h/d')),
        'https://h/d',
      );
    });

    test('ignores a status other than 200 OK', () {
      expect(
        searchResponseLocation(response(status: 'HTTP/1.1 404 Not Found')),
        isNull,
      );
    });

    test('ignores a response with no LOCATION', () {
      expect(searchResponseLocation(response(location: 'SERVER: x')), isNull);
    });

    test('matches LOCATION only at the start of a line', () {
      // UDA 2.0 §1.3.3 allows SECURELOCATION.UPNP.ORG in a search response.
      expect(
        searchResponseLocation(
          response(location: 'SECURELOCATION.UPNP.ORG: https://h/d'),
        ),
        isNull,
      );
    });

    test('ignores a non-http scheme', () {
      expect(
        searchResponseLocation(response(location: 'LOCATION: ftp://h/d.xml')),
        isNull,
      );
    });

    test('ignores a LOCATION that is not an absolute URL', () {
      expect(
        searchResponseLocation(response(location: 'LOCATION: not-a-url')),
        isNull,
      );
    });

    test('throws on a LOCATION that does not parse', () {
      expect(
        () => searchResponseLocation(response(location: 'LOCATION: http://[')),
        throwsFormatException,
      );
    });

    test('ignores an empty datagram', () {
      expect(searchResponseLocation([]), isNull);
    });
  });

  group('search families', () {
    test('IPv4 searches 239.255.255.250:1900 from any address', () {
      expect(ipv4SearchFamily.bindAddress, InternetAddress.anyIPv4);
      expect(
        ipv4SearchFamily.targets.map(
          (t) => (t.address.address, t.port, t.host),
        ),
        [('239.255.255.250', 1900, '239.255.255.250:1900')],
      );
    });

    test('IPv6 searches FF02::C and FF05::C on port 1900', () {
      expect(ipv6SearchFamily.bindAddress, InternetAddress.anyIPv6);
      expect(ipv6SearchFamily.targets.map((t) => (t.address, t.port, t.host)), [
        (InternetAddress('FF02::C'), 1900, '[FF02::C]:1900'),
        (InternetAddress('FF05::C'), 1900, '[FF05::C]:1900'),
      ]);
    });
  });
}
