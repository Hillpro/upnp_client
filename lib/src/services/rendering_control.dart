import 'package:upnp_client/src/service.dart';
import 'package:upnp_client/src/types/data_type_parsers.dart';

/// An UPnP RenderingControl service
/// https://upnp.org/specs/av/UPnP-av-RenderingControl-v1-Service.pdf
class RenderingControlService extends Service {
  RenderingControlService.fromXml(super.device, super.xml) : super.fromXml();

  /// The volume of [channel], from 0 to a device-specific maximum, or null
  /// when `CurrentVolume` is missing or not a `ui2` (RenderingControl:1
  /// §2.4.29).
  ///
  /// UDA 1.1 §3.2.2 obliges a device to send every out argument, so null means
  /// the device broke that rule; no volume is made up in its place. The action
  /// is optional, and a renderer without it answers with a fault.
  Future<int?> getVolumeOrNull({
    int instanceId = 0,
    String channel = 'Master',
  }) async {
    final args = await invokeAction('GetVolume', {
      'InstanceID': instanceId,
      'Channel': channel,
    });
    return parseUpnpUi2(args['CurrentVolume']);
  }

  /// The volume of [channel].
  ///
  /// Deprecated: use [getVolumeOrNull]. An unreadable `CurrentVolume` used to
  /// come back as `-1`; it now throws a [FormatException].
  @Deprecated('Use getVolumeOrNull')
  Future<int> getVolume({
    int instanceId = 0,
    String channel = 'Master',
  }) async =>
      await getVolumeOrNull(instanceId: instanceId, channel: channel) ??
      (throw const FormatException(
        'GetVolume returned no readable CurrentVolume',
      ));

  Future<void> setVolume({
    int instanceId = 0,
    String channel = 'Master',
    int volume = 0,
  }) async {
    await invokeAction('SetVolume', {
      'InstanceID': instanceId,
      'Channel': channel,
      'DesiredVolume': volume,
    });
  }

  /// Whether [channel] is muted, or null when `CurrentMute` is missing or not
  /// a boolean (RenderingControl:1 §2.4.27).
  ///
  /// Null has the meaning it has for [getVolumeOrNull], and this action is
  /// optional too.
  Future<bool?> getMuteOrNull({
    int instanceId = 0,
    String channel = 'Master',
  }) async {
    final args = await invokeAction('GetMute', {
      'InstanceID': instanceId,
      'Channel': channel,
    });
    return tryParseUpnpBool(args['CurrentMute']);
  }

  /// Whether [channel] is muted.
  ///
  /// Deprecated: use [getMuteOrNull]. An unreadable `CurrentMute` used to come
  /// back as false; it now throws a [FormatException].
  @Deprecated('Use getMuteOrNull')
  Future<bool> getMute({int instanceId = 0, String channel = 'Master'}) async =>
      await getMuteOrNull(instanceId: instanceId, channel: channel) ??
      (throw const FormatException('GetMute returned no readable CurrentMute'));

  Future<void> setMute({
    int instanceId = 0,
    String channel = 'Master',
    bool mute = false,
  }) async {
    await invokeAction('SetMute', {
      'InstanceID': instanceId,
      'Channel': channel,
      'DesiredMute': mute ? '1' : '0',
    });
  }
}
