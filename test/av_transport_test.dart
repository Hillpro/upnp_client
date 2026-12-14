import 'package:test/test.dart';
import 'package:upnp_client/upnp_client.dart';

PositionInfo positionWith({
  String? track = '1',
  String? trackDuration = '0:03:30',
  String? trackMetaData = 'meta',
  String? relTime = '0:00:05',
  String? absTime = '0:01:05',
  String? relCount = '5',
  String? absCount = '65',
}) => PositionInfo(
  track: track,
  trackDuration: trackDuration,
  trackMetaData: trackMetaData,
  trackURI: 'http://h/t.mp3',
  relTime: relTime,
  absTime: absTime,
  relCount: relCount,
  absCount: absCount,
);

MediaInfo mediaWith({String? mediaDuration}) => MediaInfo(
  nrTracks: '1',
  mediaDuration: mediaDuration,
  currentURI: null,
  currentURIMetaData: null,
  nextURI: null,
  nextURIMetaData: null,
  playMedium: null,
  recordMedium: null,
  writeStatus: null,
);

void main() {
  // AVTransport:1 §3: CurrentTrack is a ui4, and both counters are i4.
  group('PositionInfo integers', () {
    test('read the track as a ui4', () {
      expect(positionWith(track: ' 3 ').track, 3);
      for (final raw in ['-1', '4294967296', '0x10', '+3']) {
        expect(positionWith(track: raw).track, isNull, reason: raw);
      }
    });

    test('read the counters as i4, keeping the not-supported maximum', () {
      final position = positionWith(relCount: '-5', absCount: '2147483647');
      expect(position.relCount, -5);
      expect(position.absCount, 2147483647);
      for (final raw in ['0x10', '2147483648']) {
        expect(positionWith(relCount: raw).relCount, isNull, reason: raw);
        expect(positionWith(absCount: raw).absCount, isNull, reason: raw);
      }
    });
  });

  // AVTransport:1 §2.2.14 to §2.2.25: a device reports what it does not
  // support with NOT_IMPLEMENTED, END_OF_MEDIA or the i4 maximum.
  group('PositionInfo sentinels', () {
    test('the OrNull getters pass real values through', () {
      final position = positionWith();
      expect(position.trackDurationOrNull, '0:03:30');
      expect(position.trackMetaDataOrNull, 'meta');
      expect(position.relTimeOrNull, '0:00:05');
      expect(position.absTimeOrNull, '0:01:05');
      expect(position.relCountOrNull, 5);
      expect(position.absCountOrNull, 65);
      expect(position.isEndOfMedia, isFalse);
    });

    test('NOT_IMPLEMENTED reads as null, and the field keeps it', () {
      final position = positionWith(
        trackDuration: 'NOT_IMPLEMENTED',
        trackMetaData: 'NOT_IMPLEMENTED',
        relTime: 'NOT_IMPLEMENTED',
        absTime: 'NOT_IMPLEMENTED',
      );
      expect(position.trackDurationOrNull, isNull);
      expect(position.trackMetaDataOrNull, isNull);
      expect(position.relTimeOrNull, isNull);
      expect(position.absTimeOrNull, isNull);
      expect(position.isEndOfMedia, isFalse);
      expect(position.relTime, 'NOT_IMPLEMENTED');
    });

    test('END_OF_MEDIA is not a time but sets isEndOfMedia', () {
      final position = positionWith(absTime: 'END_OF_MEDIA');
      expect(position.absTimeOrNull, isNull);
      expect(position.isEndOfMedia, isTrue);
      expect(position.absTime, 'END_OF_MEDIA');
    });

    test('the i4 maximum reads as an unsupported counter', () {
      final position = positionWith(
        relCount: '2147483647',
        absCount: '2147483647',
      );
      expect(position.relCountOrNull, isNull);
      expect(position.absCountOrNull, isNull);
      expect(position.relCount, 2147483647);
    });

    test('a count one below the maximum is a position', () {
      final position = positionWith(absCount: '2147483646');
      expect(position.absCountOrNull, 2147483646);
    });

    test('a missing argument stays null', () {
      final position = positionWith(
        trackDuration: null,
        absTime: null,
        relCount: null,
      );
      expect(position.trackDurationOrNull, isNull);
      expect(position.absTimeOrNull, isNull);
      expect(position.isEndOfMedia, isFalse);
      expect(position.relCountOrNull, isNull);
    });

    // UDA 1.1 §3.2.2: XML values are not case sensitive.
    test('reads a sentinel in any casing', () {
      final position = positionWith(
        relTime: 'not_implemented',
        absTime: 'End_Of_Media',
      );
      expect(position.relTimeOrNull, isNull);
      expect(position.isEndOfMedia, isTrue);
      expect(position.relTime, 'not_implemented');
    });

    test('reads a padded sentinel', () {
      final position = positionWith(
        relTime: '\n  NOT_IMPLEMENTED\n',
        absTime: ' END_OF_MEDIA ',
      );
      expect(position.relTimeOrNull, isNull);
      expect(position.isEndOfMedia, isTrue);
    });
  });

  group('MediaInfo.mediaDurationOrNull', () {
    test('reads NOT_IMPLEMENTED as null', () {
      expect(
        mediaWith(mediaDuration: 'NOT_IMPLEMENTED').mediaDurationOrNull,
        isNull,
      );
    });

    // §2.2.15: no media loaded. Not a sentinel for an unsupported feature.
    test('passes 00:00:00 through', () {
      expect(
        mediaWith(mediaDuration: '00:00:00').mediaDurationOrNull,
        '00:00:00',
      );
    });
  });

  // AVTransport:3 Tables 7, 8 and 11 end in a vendor-defined row, and
  // AVTransport:1 §2.2.2 allows vendor TransportStatus values.
  group('raw values beside the enums', () {
    test('TransportInfo keeps a vendor value the enums do not know', () {
      final info = TransportInfo(
        currentTransportState: 'X_VENDOR_BUFFERING',
        currentTransportStatus: 'X_VENDOR_NETWORK_DOWN',
        currentSpeed: '1',
      );
      expect(info.currentTransportState, isNull);
      expect(info.rawTransportState, 'X_VENDOR_BUFFERING');
      expect(info.currentTransportStatus, isNull);
      expect(info.rawTransportStatus, 'X_VENDOR_NETWORK_DOWN');
    });

    test('TransportInfo tells a missing value from an unknown one', () {
      final info = TransportInfo(
        currentTransportState: null,
        currentTransportStatus: null,
        currentSpeed: null,
      );
      expect(info.currentTransportState, isNull);
      expect(info.rawTransportState, isNull);
      expect(info.rawTransportStatus, isNull);
    });

    // UDA 1.1 §3.2.2: XML values are not case sensitive.
    test('the enums match in any casing, the raw value keeps it', () {
      final info = TransportInfo(
        currentTransportState: 'Paused_Playback',
        currentTransportStatus: 'ok',
        currentSpeed: '1',
      );
      expect(info.currentTransportState, TransportState.pausedPlayback);
      expect(info.rawTransportState, 'Paused_Playback');
      expect(info.currentTransportStatus, TransportStatus.ok);
    });

    test('the enums match a padded value, the raw value keeps it', () {
      final info = TransportInfo(
        currentTransportState: '\n  PLAYING\n',
        currentTransportStatus: ' OK ',
        currentSpeed: '1',
      );
      expect(info.currentTransportState, TransportState.playing);
      expect(info.rawTransportState, '\n  PLAYING\n');
      expect(info.currentTransportStatus, TransportStatus.ok);
      expect(
        TransportSettings(playMode: ' NORMAL ', recQualityMode: null).playMode,
        PlayMode.normal,
      );
    });

    test('TransportSettings matches a play mode in any casing', () {
      final settings = TransportSettings(
        playMode: 'direct_1',
        recQualityMode: null,
      );
      expect(settings.playMode, PlayMode.direct1);
      expect(settings.rawPlayMode, 'direct_1');
    });

    test('TransportSettings keeps a vendor play mode', () {
      final settings = TransportSettings(
        playMode: 'X_VENDOR_PARTY',
        recQualityMode: 'NOT_IMPLEMENTED',
      );
      expect(settings.playMode, isNull);
      expect(settings.rawPlayMode, 'X_VENDOR_PARTY');
    });

    test('toString shows the raw value', () {
      final info = TransportInfo(
        currentTransportState: 'X_VENDOR_BUFFERING',
        currentTransportStatus: 'OK',
        currentSpeed: '1',
      );
      expect(
        info.toString(),
        contains('rawTransportState: X_VENDOR_BUFFERING'),
      );
    });
  });
}
