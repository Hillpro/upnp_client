import 'package:upnp_client/src/utils/user_agent.dart';

/// The `MX` for a multicast search whose responses are collected for
/// [timeout].
///
/// UDA 1.1 §1.3.2: a device MAY answer as late as MX seconds after the
/// search, and the control point SHOULD wait at least that long. Each answer
/// is followed by a description fetch, so MX is [timeout] less one second,
/// in whole seconds. It never drops below 1, the least §1.3.2 allows, so a
/// timeout under two seconds keeps less than that second. It never rises
/// above 3, the value searches always sent, within the 5 §1.3.2 recommends
/// as a maximum.
int mxFor(Duration timeout) =>
    (timeout - const Duration(seconds: 1)).inSeconds.clamp(1, 3);

/// A multicast M-SEARCH request, laid out as UDA 1.1 §1.3.2 lays it out,
/// down to the blank line that MUST follow the last header field.
String mSearchRequest({
  required String host,
  required String searchTarget,
  required int mx,
}) => [
  'M-SEARCH * HTTP/1.1',
  'HOST: $host',
  'MAN: "ssdp:discover"',
  'MX: $mx',
  'ST: $searchTarget',
  'USER-AGENT: $userAgent',
  '',
  '',
].join('\r\n');
