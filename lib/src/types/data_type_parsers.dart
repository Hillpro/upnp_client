/// Parses a UPnP boolean string per UDA 1.1 §2.5.
///
/// '1' is the canonical value; 'true' and 'yes' are deprecated UDA 1.0 values
/// that MUST still be accepted when received from older devices.
///
/// Matched case-insensitively. Every UDA version repeats that values are not
/// case sensitive except where noted - UDA 1.0 §2.1 and §2.3, UDA 1.1 §2.3,
/// §2.5, §3.2 and §4.3, UDA 2.0 §2.3 and §2.5 - and neither the `boolean`
/// data type nor the `sendEvents` attribute is ever noted as an exception, so
/// 'YES' means what 'yes' means.
///
/// Anything that is not a boolean, null included, reads as false;
/// [tryParseUpnpBool] tells the two apart.
bool parseUpnpBool(String? value) => tryParseUpnpBool(value) ?? false;

/// Parses a UPnP boolean string as [parseUpnpBool] does, or returns null when
/// [value] is not one of the six spellings UDA 1.1 §2.5 defines.
bool? tryParseUpnpBool(String? value) => switch (value?.toLowerCase()) {
  '1' || 'true' || 'yes' => true,
  '0' || 'false' || 'no' => false,
  _ => null,
};

/// The largest `ui2` and `ui4`, unsigned two- and four-byte integers, and the
/// largest `i4`, a signed four-byte one (UDA 1.1 §2.5).
const maxUi2 = 0xFFFF;
const maxUi4 = 0xFFFFFFFF;
const maxI4 = 0x7FFFFFFF;

/// Parses a `ui2`, which UDA 1.1 §2.5 defines as an unsigned two-byte integer.
///
/// Returns null when the value is absent, not an integer, or outside 0 to
/// 65535 - a negative number is not a `ui2`, whatever the device meant by it.
int? parseUpnpUi2(String? value) {
  final number = int.tryParse(value ?? '');
  return number != null && number >= 0 && number <= maxUi2 ? number : null;
}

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
/// null when the value is absent or not an integer, which a compliant device
/// never sends.
Duration? parseUpnpSeconds(String? value) {
  final seconds = int.tryParse(value ?? '');
  return seconds == null ? null : Duration(seconds: seconds);
}
