import 'package:collection/collection.dart';
import 'package:upnp_client/src/service.dart';
import 'package:upnp_client/src/types/data_type_parsers.dart';
import 'package:upnp_client/src/utils/csv.dart';
import 'package:upnp_client/src/utils/diagnostics.dart';

/// What AVTransport:1 has a device report for a feature it lacks, in the
/// string variables §2.2.4 to §2.2.23 name.
const _notImplemented = 'NOT_IMPLEMENTED';

/// What `AbsoluteTimePosition` reads on a device that cannot tell the time
/// but knows it has reached the end (AVTransport:1 §2.2.23).
const _endOfMedia = 'END_OF_MEDIA';

/// The `i4` maximum, which AVTransport:1 §2.2.24 and §2.2.25 have a device
/// report for a counter it does not support.
const _counterNotImplemented = maxI4;

/// Whether [received] is the [standard] value in any casing: UDA 1.1 §3.2.2
/// makes XML values not case sensitive. Surrounding whitespace, which
/// pretty-printed responses carry, is ignored.
bool _isValue(String? received, String standard) =>
    received != null && equalsIgnoreAsciiCase(received.trim(), standard);

String? _implementedOrNull(String? value) =>
    _isValue(value, _notImplemented) ? null : value;

int? _countOrNull(int? count) => count == _counterNotImplemented ? null : count;

/// An UPnP AVTransport service
/// https://upnp.org/specs/av/UPnP-av-AVTransport-v1-Service.pdf
///
/// UDA 1.1 §3.2.1 - `in` arguments are sent in the order the SCPD declares
/// them, so the order of the maps below is significant and must not change.
class AvTransportService extends Service {
  AvTransportService.fromXml(super.device, super.xml) : super.fromXml();

  Future<void> setAVTransportURI(
    String uri, {
    String metadata = '',
    int instanceId = 0,
  }) async {
    await invokeAction('SetAVTransportURI', {
      'InstanceID': instanceId,
      'CurrentURI': uri,
      'CurrentURIMetaData': metadata,
    });
  }

  Future<void> setNextAVTransportURI(
    String uri, {
    String metadata = '',
    int instanceId = 0,
  }) async {
    await invokeAction('SetNextAVTransportURI', {
      'InstanceID': instanceId,
      'NextURI': uri,
      'NextURIMetaData': metadata,
    });
  }

  Future<MediaInfo> getMediaInfo({int instanceId = 0}) async {
    final args = await invokeAction('GetMediaInfo', {'InstanceID': instanceId});
    return MediaInfo(
      nrTracks: args['NrTracks'],
      mediaDuration: args['MediaDuration'],
      currentURI: args['CurrentURI'],
      currentURIMetaData: args['CurrentURIMetaData'],
      nextURI: args['NextURI'],
      nextURIMetaData: args['NextURIMetaData'],
      playMedium: args['PlayMedium'],
      recordMedium: args['RecordMedium'],
      writeStatus: args['WriteStatus'],
    );
  }

  Future<TransportInfo> getTransportInfo({int instanceId = 0}) async {
    final args = await invokeAction('GetTransportInfo', {
      'InstanceID': instanceId,
    });
    return TransportInfo(
      currentTransportState: args['CurrentTransportState'],
      currentTransportStatus: args['CurrentTransportStatus'],
      currentSpeed: args['CurrentSpeed'],
    );
  }

  Future<PositionInfo> getPositionInfo({int instanceId = 0}) async {
    final args = await invokeAction('GetPositionInfo', {
      'InstanceID': instanceId,
    });
    return PositionInfo(
      track: args['Track'],
      trackDuration: args['TrackDuration'],
      trackMetaData: args['TrackMetaData'],
      trackURI: args['TrackURI'],
      relTime: args['RelTime'],
      absTime: args['AbsTime'],
      relCount: args['RelCount'],
      absCount: args['AbsCount'],
    );
  }

  Future<DeviceCapabilities> getDeviceCapabilities({int instanceId = 0}) async {
    final args = await invokeAction('GetDeviceCapabilities', {
      'InstanceID': instanceId,
    });
    return DeviceCapabilities(
      playMedia: args['PlayMedia'],
      recMedia: args['RecMedia'],
      recQualityModes: args['RecQualityModes'],
    );
  }

  Future<TransportSettings> getTransportSettings({int instanceId = 0}) async {
    final args = await invokeAction('GetTransportSettings', {
      'InstanceID': instanceId,
    });
    return TransportSettings(
      playMode: args['PlayMode'],
      recQualityMode: args['RecQualityMode'],
    );
  }

  Future<void> stop({int instanceId = 0}) async {
    await invokeAction('Stop', {'InstanceID': instanceId});
  }

  Future<void> play({int instanceId = 0, String speed = '1'}) async {
    await invokeAction('Play', {'InstanceID': instanceId, 'Speed': speed});
  }

  Future<void> pause({int instanceId = 0}) async {
    await invokeAction('Pause', {'InstanceID': instanceId});
  }

  Future<void> record({int instanceId = 0}) async {
    await invokeAction('Record', {'InstanceID': instanceId});
  }

  Future<void> seek(SeekMode mode, String target, {int instanceId = 0}) async {
    await invokeAction('Seek', {
      'InstanceID': instanceId,
      'Unit': mode.value,
      'Target': target,
    });
  }

  Future<void> next({int instanceId = 0}) async {
    await invokeAction('Next', {'InstanceID': instanceId});
  }

  Future<void> previous({int instanceId = 0}) async {
    await invokeAction('Previous', {'InstanceID': instanceId});
  }

  Future<void> setPlayMode(PlayMode playMode, {int instanceId = 0}) async {
    await invokeAction('SetPlayMode', {
      'InstanceID': instanceId,
      'NewPlayMode': playMode.value,
    });
  }

  /// The transport actions that can be invoked on this instance right now,
  /// which a control point uses to enable or disable its own buttons.
  ///
  /// Entries are trimmed - AVTransport:1 §2.2.26 writes its own examples as
  /// `"Play, Stop"`, a space after each comma - and unescaped, since
  /// AVTransport:3 types the list as CSV (§4.1.2), where `\,` is a comma
  /// inside a name. Otherwise the names arrive as the device spelled them.
  ///
  /// Match case-insensitively, and do not assume the standard set: §2.2.26
  /// names `Play`, `Stop`, `Pause`, `Seek`, `Next`, `Previous` and `Record` in
  /// that casing, while AVTransport:3 §5.2.28 gives an `allowedValueList`
  /// spelling them `PLAY`, `STOP` and so on, and lets a device add
  /// vendor-defined names alongside them.
  Future<List<String>> getCurrentTransportActions({int instanceId = 0}) async {
    final args = await invokeAction('GetCurrentTransportActions', {
      'InstanceID': instanceId,
    });
    return splitUpnpCsv(args['Actions'] ?? '')
        .map((action) => action.trim())
        .where((action) => action.isNotEmpty)
        .toList();
  }
}

/// Returned by `GetMediaInfo`. Section references are to AVTransport:1.
class MediaInfo {
  final String? nrTracks;

  /// `NOT_IMPLEMENTED` when unsupported (§2.2.15); see [mediaDurationOrNull].
  final String? mediaDuration;

  final String? currentURI;

  /// `NOT_IMPLEMENTED` when the device does not support metadata (§2.2.19).
  final String? currentURIMetaData;

  /// `NOT_IMPLEMENTED` when the device does not support a next URI (§2.2.20).
  final String? nextURI;

  /// `NOT_IMPLEMENTED` when the device does not support metadata (§2.2.21).
  final String? nextURIMetaData;

  final String? playMedium;

  /// `NOT_IMPLEMENTED` when the device does not record (§2.2.4).
  final String? recordMedium;

  /// `NOT_IMPLEMENTED` when the device does not record (§2.2.9).
  final String? writeStatus;

  const MediaInfo({
    required this.nrTracks,
    required this.mediaDuration,
    required this.currentURI,
    required this.currentURIMetaData,
    required this.nextURI,
    required this.nextURIMetaData,
    required this.playMedium,
    required this.recordMedium,
    required this.writeStatus,
  });

  /// [mediaDuration] with `NOT_IMPLEMENTED` read as null. `00:00:00` passes
  /// through: no media loaded, or from AVTransport:2 on a duration the device
  /// can never determine (AVTransport:2 §2.2.16, AVTransport:3 §5.2.17).
  String? get mediaDurationOrNull => _implementedOrNull(mediaDuration);

  @override
  String toString() {
    return buildDescription(runtimeType, describeFields());
  }

  Map<String, dynamic> describeFields() => {
    'nrTracks': nrTracks,
    'mediaDuration': mediaDuration,
    'currentURI': currentURI,
    'currentURIMetaData': currentURIMetaData,
    'nextURI': nextURI,
    'nextURIMetaData': nextURIMetaData,
    'playMedium': playMedium,
    'recordMedium': recordMedium,
    'writeStatus': writeStatus,
  };
}

enum TransportState {
  stopped('STOPPED'),
  playing('PLAYING'),
  transitioning('TRANSITIONING'),
  pausedPlayback('PAUSED_PLAYBACK'),
  pausedRecording('PAUSED_RECORDING'),
  recording('RECORDING'),
  noMediaPresent('NO_MEDIA_PRESENT');

  const TransportState(this.value);

  final String value;
}

enum TransportStatus {
  ok('OK'),
  errorOccurred('ERROR_OCCURRED');

  const TransportStatus(this.value);

  final String value;
}

/// Returned by `GetTransportInfo`.
///
/// The enum fields match the device's value in any casing (UDA 1.1 §3.2.2)
/// and are null both when the value is missing and when it is none of the
/// standard ones. The raw fields keep what the device sent, to tell those
/// apart.
class TransportInfo {
  /// AVTransport:3 allows vendor-defined states (§5.2.2); see
  /// [rawTransportState].
  final TransportState? currentTransportState;

  /// AVTransport:1 (§2.2.2) and AVTransport:3 (§5.2.3, Table 8) allow
  /// vendor-defined values; see [rawTransportStatus].
  final TransportStatus? currentTransportStatus;

  final String? currentSpeed;

  /// `CurrentTransportState` as the device sent it, or null when missing.
  final String? rawTransportState;

  /// `CurrentTransportStatus` as the device sent it, or null when missing.
  final String? rawTransportStatus;

  TransportInfo({
    required String? currentTransportState,
    required String? currentTransportStatus,
    required this.currentSpeed,
  }) : rawTransportState = currentTransportState,
       rawTransportStatus = currentTransportStatus,
       currentTransportState = TransportState.values.firstWhereOrNull(
         (state) => _isValue(currentTransportState, state.value),
       ),
       currentTransportStatus = TransportStatus.values.firstWhereOrNull(
         (status) => _isValue(currentTransportStatus, status.value),
       );

  @override
  String toString() {
    return buildDescription(runtimeType, describeFields());
  }

  Map<String, dynamic> describeFields() => {
    'currentTransportState': currentTransportState,
    'currentTransportStatus': currentTransportStatus,
    'currentSpeed': currentSpeed,
    'rawTransportState': rawTransportState,
    'rawTransportStatus': rawTransportStatus,
  };
}

/// Returned by `GetPositionInfo`. Section references are to AVTransport:1.
class PositionInfo {
  final int? track;

  /// `NOT_IMPLEMENTED` when unsupported (§2.2.14); see [trackDurationOrNull].
  final String? trackDuration;

  /// `NOT_IMPLEMENTED` when unsupported (§2.2.16); see [trackMetaDataOrNull].
  final String? trackMetaData;

  final String? trackURI;

  /// `NOT_IMPLEMENTED` when unsupported (§2.2.22); see [relTimeOrNull].
  final String? relTime;

  /// `NOT_IMPLEMENTED` when unsupported, `END_OF_MEDIA` at the end of the
  /// media on a device that cannot tell the time (§2.2.23); see
  /// [absTimeOrNull] and [isEndOfMedia].
  final String? absTime;

  /// The `i4` maximum, 2147483647, when unsupported (§2.2.24); see
  /// [relCountOrNull].
  final int? relCount;

  /// The `i4` maximum, 2147483647, when unsupported (§2.2.25); see
  /// [absCountOrNull].
  final int? absCount;

  PositionInfo({
    required String? track,
    required this.trackDuration,
    required this.trackMetaData,
    required this.trackURI,
    required this.relTime,
    required this.absTime,
    required String? relCount,
    required String? absCount,
  }) : track = parseUpnpUi4(track),
       relCount = parseUpnpI4(relCount),
       absCount = parseUpnpI4(absCount);

  /// [trackDuration] with `NOT_IMPLEMENTED` read as null. `00:00:00` passes
  /// through, though from AVTransport:2 on it may mean a duration the device
  /// can never determine (AVTransport:2 §2.2.15, AVTransport:3 §5.2.16).
  String? get trackDurationOrNull => _implementedOrNull(trackDuration);

  /// [trackMetaData] with `NOT_IMPLEMENTED` read as null.
  String? get trackMetaDataOrNull => _implementedOrNull(trackMetaData);

  /// [relTime] with `NOT_IMPLEMENTED` read as null.
  String? get relTimeOrNull => _implementedOrNull(relTime);

  /// [absTime] with `NOT_IMPLEMENTED` and `END_OF_MEDIA` read as null.
  String? get absTimeOrNull =>
      isEndOfMedia ? null : _implementedOrNull(absTime);

  /// Whether [absTime] is `END_OF_MEDIA`.
  bool get isEndOfMedia => _isValue(absTime, _endOfMedia);

  /// [relCount] with the `i4` maximum read as null, although no version
  /// bounds a real relative count below it.
  int? get relCountOrNull => _countOrNull(relCount);

  /// [absCount] with the `i4` maximum read as null. From AVTransport:2 on a
  /// real absolute count is bounded below it (AVTransport:2 §2.2.26,
  /// AVTransport:3 §5.2.27); version 1 does not bound it.
  int? get absCountOrNull => _countOrNull(absCount);

  @override
  String toString() {
    return buildDescription(runtimeType, describeFields());
  }

  Map<String, dynamic> describeFields() => {
    'track': track,
    'trackDuration': trackDuration,
    'trackMetaData': trackMetaData,
    'trackURI': trackURI,
    'relTime': relTime,
    'absTime': absTime,
    'relCount': relCount,
    'absCount': absCount,
  };
}

/// Returned by `GetDeviceCapabilities`. Section references are to
/// AVTransport:1.
class DeviceCapabilities {
  final String? playMedia;

  /// `NOT_IMPLEMENTED` when the device does not record (§2.2.6).
  final String? recMedia;

  /// `NOT_IMPLEMENTED` when the device does not record (§2.2.11).
  final String? recQualityModes;

  const DeviceCapabilities({
    required this.playMedia,
    required this.recMedia,
    required this.recQualityModes,
  });

  @override
  String toString() {
    return buildDescription(runtimeType, describeFields());
  }

  Map<String, dynamic> describeFields() => {
    'playMedia': playMedia,
    'recMedia': recMedia,
    'recQualityModes': recQualityModes,
  };
}

/// Returned by `GetTransportSettings`.
class TransportSettings {
  /// Null when missing or not a standard mode, matched in any casing (UDA 1.1
  /// §3.2.2). AVTransport:3 allows vendor-defined modes (Table 11); see
  /// [rawPlayMode].
  final PlayMode? playMode;

  /// `NOT_IMPLEMENTED` when the device does not record (AVTransport:1
  /// §2.2.10).
  final String? recQualityMode;

  /// `PlayMode` as the device sent it, or null when missing.
  final String? rawPlayMode;

  TransportSettings({required String? playMode, required this.recQualityMode})
    : rawPlayMode = playMode,
      playMode = PlayMode.values.firstWhereOrNull(
        (mode) => _isValue(playMode, mode.value),
      );

  @override
  String toString() {
    return buildDescription(runtimeType, describeFields());
  }

  Map<String, dynamic> describeFields() => {
    'playMode': playMode,
    'recQualityMode': recQualityMode,
    'rawPlayMode': rawPlayMode,
  };
}

/// The play modes of an AVTransport, as `CurrentPlayMode` names them.
///
/// AVTransport:1 - the `CurrentPlayMode` `allowedValueList` in the §3 XML
/// service description is the normative spelling, and what a device validates
/// `SetPlayMode` against.
enum PlayMode {
  normal('NORMAL'),
  shuffle('SHUFFLE'),
  repeatOne('REPEAT_ONE'),
  repeatAll('REPEAT_ALL'),
  random('RANDOM'),
  direct1('DIRECT_1'),
  intro('INTRO');

  const PlayMode(this.value);

  final String value;
}

/// The seek units of an AVTransport, as `A_ARG_TYPE_SeekMode` names them.
///
/// AVTransport:1 - the `allowedValueList` in the §3 XML service description is
/// the normative spelling, and what a device validates `Seek` against. Which
/// units a device actually supports is device-dependent; only `TRACK_NR` is
/// required, and an unsupported one answers `710 Seek mode not supported`.
enum SeekMode {
  trackNr('TRACK_NR'),
  absTime('ABS_TIME'),
  relTime('REL_TIME'),
  absCount('ABS_COUNT'),
  relCount('REL_COUNT'),
  channelFreq('CHANNEL_FREQ'),
  tapeIndex('TAPE-INDEX'),
  frame('FRAME');

  const SeekMode(this.value);

  final String value;
}
