import 'dart:io';

/// An [HttpClient] that connects to devices directly, whatever proxy the
/// environment names.
///
/// `HttpClient` reads `HTTP_PROXY` and `HTTPS_PROXY` by default, and its
/// `NO_PROXY` matching is by host suffix, so no CIDR entry can exempt a LAN.
/// Device URLs are local-network addresses, which a proxy usually cannot
/// reach and should not see.
HttpClient directHttpClient({required Duration connectionTimeout}) =>
    HttpClient()
      ..connectionTimeout = connectionTimeout
      ..findProxy = null;
