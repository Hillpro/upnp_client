import 'package:upnp_client/src/services/wan_connection/wan_connection_service.dart';

/// An UPnP WANPPPConnection service, for a WAN connection that is PPP based
/// (IGD:1 Table 1), over DSL or POTS for instance. It routes like the IP one:
/// `IP_Routed` is a required connection type (Table 1.1).
/// https://upnp.org/specs/gw/UPnP-gw-WANPPPConnection-v1-Service.pdf
class WanPppConnectionService extends WanConnectionService {
  WanPppConnectionService.fromXml(super.device, super.xml) : super.fromXml();
}
