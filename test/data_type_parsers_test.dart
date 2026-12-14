import 'package:test/test.dart';
import 'package:upnp_client/src/types/data_type.dart';
import 'package:upnp_client/src/types/data_type_parsers.dart';

void main() {
  group('parseUpnpSeconds', () {
    test('reads a seconds count as a Duration', () {
      expect(parseUpnpSeconds('0'), Duration.zero);
      expect(parseUpnpSeconds('3661'), const Duration(seconds: 3661));
    });

    test('is null for a missing or non-integer value', () {
      expect(parseUpnpSeconds(null), isNull);
      expect(parseUpnpSeconds(''), isNull);
      expect(parseUpnpSeconds('1.5'), isNull);
      expect(parseUpnpSeconds('soon'), isNull);
    });

    test('distinguishes zero from absent', () {
      // A permanent port mapping reports 0; both must not read alike.
      expect(parseUpnpSeconds('0'), isNotNull);
      expect(parseUpnpSeconds(null), isNull);
    });

    test('is null for a value that is not a ui4', () {
      // Regression: '-5' read as a negative lease, 4294967296 as 1193046 h,
      // and 2^63 - 1 wrapped to -1 s in the microsecond product.
      for (final raw in ['-5', '4294967296', '9223372036854775807', '0x10']) {
        expect(parseUpnpSeconds(raw), isNull, reason: raw);
      }
      expect(
        parseUpnpSeconds('4294967295'),
        const Duration(seconds: 4294967295),
      );
    });
  });

  group('parseUpnpBool', () {
    test('accepts the canonical UDA 1.1 value', () {
      expect(parseUpnpBool('1'), isTrue);
      expect(parseUpnpBool('0'), isFalse);
    });

    test('accepts the deprecated UDA 1.0 spellings', () {
      expect(parseUpnpBool('true'), isTrue);
      expect(parseUpnpBool('yes'), isTrue);
      expect(parseUpnpBool('false'), isFalse);
      expect(parseUpnpBool('no'), isFalse);
    });

    // Every UDA version says values are not case sensitive except where
    // noted, and neither the `boolean` data type (UDA 1.1 §2.5) nor the
    // `sendEvents` attribute is ever noted as an exception.
    test('ignores case, as the spec requires of values', () {
      expect(parseUpnpBool('TRUE'), isTrue);
      expect(parseUpnpBool('True'), isTrue);
      expect(parseUpnpBool('YES'), isTrue);
      expect(parseUpnpBool('Yes'), isTrue);
      expect(parseUpnpBool('FALSE'), isFalse);
      expect(parseUpnpBool('No'), isFalse);
    });

    test('is false for null and unknown values', () {
      expect(parseUpnpBool(null), isFalse);
      expect(parseUpnpBool(''), isFalse);
      expect(parseUpnpBool('maybe'), isFalse);
      expect(parseUpnpBool('2'), isFalse);
    });
  });

  group('tryParseUpnpBool', () {
    // UDA 1.1 §2.5 defines six spellings and no others.
    test('reads the six spellings the spec defines', () {
      for (final raw in ['1', 'true', 'yes', 'TRUE', 'Yes']) {
        expect(tryParseUpnpBool(raw), isTrue, reason: raw);
      }
      for (final raw in ['0', 'false', 'no', 'FALSE', 'No']) {
        expect(tryParseUpnpBool(raw), isFalse, reason: raw);
      }
    });

    // Pretty-printed responses pad values, as the integer parsers allow.
    test('drops whitespace around the value', () {
      expect(tryParseUpnpBool(' 1 '), isTrue);
      expect(tryParseUpnpBool('\n\tNo\n'), isFalse);
    });

    test('is null where parseUpnpBool would answer false', () {
      for (final raw in [null, '', ' ', 'maybe', '2', 'y e s']) {
        expect(tryParseUpnpBool(raw), isNull, reason: '$raw');
        expect(parseUpnpBool(raw), isFalse, reason: '$raw');
      }
    });
  });

  group('parseUpnpUi2', () {
    test('reads the whole unsigned two-byte range', () {
      expect(parseUpnpUi2('0'), 0);
      expect(parseUpnpUi2('42'), 42);
      expect(parseUpnpUi2('65535'), 65535);
    });

    // UDA 1.1 §2.5: "Unsigned 2 Byte int. Same format as int without leading
    // sign." A value outside it is not a ui2, even though it is a number.
    test('is null outside the range of the type', () {
      expect(parseUpnpUi2('-1'), isNull);
      expect(parseUpnpUi2('65536'), isNull);
    });

    test('is null for a missing or non-integer value', () {
      expect(parseUpnpUi2(null), isNull);
      expect(parseUpnpUi2(''), isNull);
      expect(parseUpnpUi2('4.0'), isNull);
      expect(parseUpnpUi2('loud'), isNull);
    });
  });

  // UDA 1.1 §2.5: an int is decimal digits that "MAY have leading sign" and
  // "MAY have leading zeros", and ui2 and ui4 take the same format "without
  // leading sign". Dart's int.tryParse also reads hexadecimal and a sign.
  group('integer grammar', () {
    final readers = {
      'ui2': parseUpnpUi2,
      'ui4': parseUpnpUi4,
      'i4': parseUpnpI4,
    };

    test('reads decimal digits, leading zeros and surrounding whitespace', () {
      readers.forEach((type, read) {
        expect(read('080'), 80, reason: type);
        expect(read(' 7 '), 7, reason: type);
        expect(read('\n  12\n'), 12, reason: type);
      });
    });

    test('is null for hexadecimal, inner blanks or a fraction', () {
      readers.forEach((type, read) {
        for (final raw in ['0x10', '0X1F', '1 2', '1.0', '1e3', '']) {
          expect(read(raw), isNull, reason: '$type "$raw"');
        }
      });
    });

    test('takes a sign on i4 only', () {
      expect(parseUpnpI4('+5'), 5);
      expect(parseUpnpI4('-5'), -5);
      for (final raw in ['+5', '-0']) {
        expect(parseUpnpUi2(raw), isNull, reason: 'ui2 "$raw"');
        expect(parseUpnpUi4(raw), isNull, reason: 'ui4 "$raw"');
      }
    });

    test('bounds each type to its range', () {
      expect(parseUpnpUi4('4294967295'), 4294967295);
      expect(parseUpnpUi4('4294967296'), isNull);
      expect(parseUpnpI4('2147483647'), 2147483647);
      expect(parseUpnpI4('-2147483648'), -2147483648);
      expect(parseUpnpI4('2147483648'), isNull);
      expect(parseUpnpI4('-2147483649'), isNull);
      expect(parseUpnpI4('99999999999999999999'), isNull);
    });
  });

  group('parseUpnpR8', () {
    test('reads the float forms §2.5 allows', () {
      expect(parseUpnpR8('42'), 42);
      expect(parseUpnpR8('-0.5'), -0.5);
      expect(parseUpnpR8('+1.5E2'), 150);
      expect(parseUpnpR8('007.25'), 7.25);
    });

    // Regression: Dart rounds both limits UDA 1.1 §2.5 prints for an r8 to
    // infinity, so a range copied from the spec read as having no bounds.
    test('reads the r8 limits §2.5 prints as the largest doubles', () {
      expect(parseUpnpR8('1.79769313486232E308'), double.maxFinite);
      expect(parseUpnpR8('-1.79769313486232E308'), -double.maxFinite);
    });

    test('is null for the spellings of infinity and NaN', () {
      expect(parseUpnpR8('NaN'), isNull);
      expect(parseUpnpR8('Infinity'), isNull);
      expect(parseUpnpR8('-Infinity'), isNull);
      expect(parseUpnpR8(' Infinity '), isNull);
      expect(parseUpnpR8('INF'), isNull, reason: "xsd:double's infinity");
    });

    test('is null for a missing or non-numeric value', () {
      expect(parseUpnpR8(null), isNull);
      expect(parseUpnpR8(''), isNull);
      expect(parseUpnpR8('1,5'), isNull);
      expect(parseUpnpR8('loud'), isNull);
      expect(parseUpnpR8('0x10'), isNull);
    });
  });

  group('DataType', () {
    test('wire values match UDA 1.1 Table 2-5', () {
      // Regression: fixed_14_4 was 'float.14.4', so it never matched.
      expect(DataType.fixed_14_4.value, 'fixed.14.4');
      expect(DataType.bin_base64.value, 'bin.base64');
      expect(DataType.bin_hex.value, 'bin.hex');
      expect(DataType.dateTime_tz.value, 'dateTime.tz');
      expect(DataType.time_tz.value, 'time.tz');
    });

    test('every value is distinct', () {
      final values = DataType.values.map((d) => d.value).toList();
      expect(values.toSet().length, values.length);
    });
  });
}
