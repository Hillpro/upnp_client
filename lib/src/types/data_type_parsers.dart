import 'package:collection/collection.dart';

/// Whether [received] is the [standard] value, in any ASCII casing and
/// without surrounding whitespace.
///
/// UDA 1.1 makes values not case sensitive, in a description (§2.5) as in a
/// control message (§3.2.2), and pretty-printed documents pad them.
bool isUpnpValue(String? received, String standard) =>
    received != null && equalsIgnoreAsciiCase(received.trim(), standard);

/// The member of [values] whose [valueOf] is [text], as [isUpnpValue] matches
/// it, or null when [text] is absent or names no member.
T? parseUpnpEnum<T>(
  String? text,
  Iterable<T> values,
  String Function(T) valueOf,
) => values.firstWhereOrNull((value) => isUpnpValue(text, valueOf(value)));

/// Parses a UPnP boolean string per UDA 1.1 §2.5.
///
/// '1' is the canonical value; 'true' and 'yes' are deprecated UDA 1.0 values
/// that MUST still be accepted when received from older devices.
///
/// Matched case-insensitively. Every UDA version repeats that values are not
/// case sensitive except where noted - UDA 1.0 §2.1 and §2.3, UDA 1.1 §2.3,
/// §2.5, §3.2 and §4.3, UDA 2.0 §2.3 and §2.5 - and neither the `boolean`
/// data type nor the `sendEvents` attribute is ever noted as an exception, so
/// 'YES' means what 'yes' means. Whitespace around the value is dropped, as
/// the integer parsers below drop it.
///
/// Anything that is not a boolean, null included, reads as false;
/// [tryParseUpnpBool] tells the two apart.
bool parseUpnpBool(String? value) => tryParseUpnpBool(value) ?? false;

/// Parses a UPnP boolean string as [parseUpnpBool] does, or returns null when
/// [value] is not one of the six spellings UDA 1.1 §2.5 defines.
bool? tryParseUpnpBool(String? value) => switch (value?.trim().toLowerCase()) {
  '1' || 'true' || 'yes' => true,
  '0' || 'false' || 'no' => false,
  _ => null,
};

/// The largest `ui2` and `ui4`, unsigned two- and four-byte integers, and the
/// bounds of an `i4`, a signed four-byte one (UDA 1.1 §2.5).
const maxUi2 = 0xFFFF;
const maxUi4 = 0xFFFFFFFF;
const maxI4 = 0x7FFFFFFF;
const minI4 = -0x80000000;

/// UDA 1.1 §2.5 writes an unsigned type in the `int` format "without leading
/// sign", and an `int` as decimal digits that "MAY have leading sign": no
/// hexadecimal, unlike Dart's `int.parse`.
final _unsignedDigits = RegExp(r'^[0-9]+$');
final _signedDigits = RegExp(r'^[+-]?[0-9]+$');

/// [value] read in [digits] and kept when it lies in [min]..[max].
///
/// Whitespace around the digits is dropped, since pretty-printed responses
/// carry it; leading zeros are read as §2.5 says a recipient SHOULD.
int? _parseInteger(String? value, RegExp digits, int min, int max) {
  final text = value?.trim();
  if (text == null || !digits.hasMatch(text)) return null;
  final number = int.tryParse(text);
  return number != null && number >= min && number <= max ? number : null;
}

/// Parses a `ui2`, which UDA 1.1 §2.5 defines as an unsigned two-byte integer.
///
/// Returns null when the value is absent, not unsigned decimal digits, or
/// outside 0 to 65535 - a negative number is not a `ui2`, whatever the device
/// meant by it.
int? parseUpnpUi2(String? value) =>
    _parseInteger(value, _unsignedDigits, 0, maxUi2);

/// Parses a `ui4`, an unsigned four-byte integer (UDA 1.1 §2.5), as
/// [parseUpnpUi2] does a `ui2`.
int? parseUpnpUi4(String? value) =>
    _parseInteger(value, _unsignedDigits, 0, maxUi4);

/// Parses an `i4`, a signed four-byte integer (UDA 1.1 §2.5), or an
/// `xsd:int`, which has the same range.
///
/// Returns null when the value is absent, not decimal digits with an optional
/// sign, or outside -2147483648 to 2147483647.
int? parseUpnpI4(String? value) =>
    _parseInteger(value, _signedDigits, minI4, maxI4);

/// Parses an `r8`, which UDA 1.1 §2.5 defines as an IEEE 64-bit double.
///
/// §2.5 prints the `r8` limits as ±1.79769313486232E308, rounded up past the
/// largest double, so Dart reads the limits the spec itself gives as
/// infinite. A number too large for a double therefore reads as the largest
/// double of its sign. Returns null when the value is absent or not a number,
/// Dart's own `NaN` and `Infinity` spellings included: neither is a number in
/// the `float` format §2.5 gives an `r8`.
double? parseUpnpR8(String? value) {
  final number = double.tryParse(value ?? '');
  if (number == null || number.isNaN || value!.contains('Infinity')) {
    return null;
  }
  return number.clamp(-double.maxFinite, double.maxFinite);
}

/// Parses a `ui4` count of seconds into a [Duration].
///
/// Several IGD state variables carry a plain seconds count with Eng. Units
/// "seconds" (WANIPConnection:1 §2.2) rather than a `time` string. Returns
/// null when the value is not a `ui4`, as [parseUpnpUi4] reads one, which a
/// compliant device never sends.
Duration? parseUpnpSeconds(String? value) {
  final seconds = parseUpnpUi4(value);
  return seconds == null ? null : Duration(seconds: seconds);
}
