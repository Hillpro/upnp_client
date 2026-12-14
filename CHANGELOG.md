# Changelog

All notable changes to this project will be documented in this file.

## 1.9.0

- **FIX**: `addPortMapping()` sends a zero lease to a `WANIPConnection:2` gateway as one week and refuses more, where it sent any value (WANIPConnection:2 §2.5.16.3)
- **FIX**: `addPortMapping()` rounds a lease up to whole seconds, where 900 ms was sent as 0, a permanent mapping on version 1 (WANIPConnection:1 §2.2.14)
- **FIX**: Out-of-range ports, table index and lease throw `RangeError` before sending, where they went to the gateway (WANIPConnection:1 §2.2)
- **FIX**: `listPortMappings()` skips an entry the gateway refuses with 606, where one hidden entry failed the whole call (WANIPConnection:2 §2.5.14.3)
- **FIX**: `getProtocolInfo()` and `getCurrentTransportActions()` keep an escaped comma inside its entry (ContentDirectory:1 §2.3.1, AVTransport:3 §4.1.2)
- **FIX**: `getConnectionTypeInfo()` keeps an escaped comma inside a type, not split on it (WANIPConnection:2 §1.3.2.1)
- **FIX**: `TransportInfo` and `TransportSettings` read a state, status or play mode in any casing, where another casing read as null (UDA 1.1 §3.2.2)
- **FIX**: `getDevices()` binds a new socket after a failed send closed the old one, where every later search on that address family sent nothing
- **FIX**: `getDevices()` offers an M-SEARCH copy the socket refuses again, where the copy was dropped (UDA 1.1 §1.3.2)
- **FIX**: `getDevices()` also searches on a socket that `start()` opens while it is sending, where a `stop()` then `start()` left it unsearched
- **FIX**: `start()` skips and reports an IPv6 socket it cannot set up, where it threw and left the IPv4 socket open (UDA 1.1 §A.2)
- **FIX**: A failed `start()` closes every socket it opened, where they stayed bound, one of them out of reach of `stop()`
- **FIX**: A `stop()` that lands while `start()` is binding also closes the sockets `start()` opens afterwards, where they stayed open
- **FIX**: A socket bind that fails after `stop()` is not reported, where `start()` threw it
- **FIX**: A socket error delivered after `stop()` is not reported, where `errors` still carried it
- **FIX**: `stop()` and `dispose()` abandon description fetches in flight, where one stalled device kept the process alive up to 30 s
- **FIX**: Descriptions and SCPDs written with a namespace prefix are read, where discovery dropped the device and `getDescription()` threw (UDA 1.1 §2.2)
- **FIX**: Type, UDN and URL elements lose surrounding whitespace, where a padded `controlURL` broke every call and a padded `deviceType` lost the profile
- **FIX**: `Argument.direction` and `StateVariable.dataType` read a value in any casing or padding, where `IN` or `String` read as null (UDA 1.1 §2.5)
- **FIX**: AVTransport values and `PortMappingProtocol.tryParse()` ignore surrounding whitespace, where a padded `PLAYING` or `TCP` read as null
- **FIX**: `UpnpDeviceType.tryParse()` and `UpnpServiceType.tryParse()` match a type in any casing, so `fromXmlTyped` returns the typed profile (UDA 1.1 §2.3)
- **FIX**: `DeviceDescription.uuid` strips the `uuid:` prefix in any casing, where `UUID:` was kept (UDA 1.1 §2.3)
- **FIX**: Integers from devices are read as decimal within their UDA type, so `0x10`, an unsigned `+5` or port 65536 read as null, not as numbers (UDA 1.1 §2.5)
- **FIX**: Booleans from devices are read without surrounding whitespace, where a padded ` 1 ` read as false and `getMuteOrNull()` as null
- **FIX**: Devices whose UDNs differ only in casing compare equal, where `getDevices()` kept both (UDA 1.1 §2.3)
- **FIX**: A description with no `<device>` is reported on `errors`, where discovery dropped it silently, and one whose root is not `<root>` is refused (UDA 1.1 §2.3)
- **FIX**: A description that is not well-formed XML is reported on `errors` as a `FormatException` naming its URL, where the error named no device
- **FIX**: A description nesting more than 16 levels of embedded devices throws `FormatException`, where a deep enough one overflowed the stack
- **FIX**: Description and SCPD constructors throw `FormatException` naming the wrong element, instead of an `Exception` carrying its whole XML
- **FEAT**: `OrNull` getters on `PositionInfo` and `MediaInfo` read an unsupported time, duration or counter as null (AVTransport:1 §2.2.14 to §2.2.25)
- **FEAT**: `PositionInfo.isEndOfMedia`, true where `AbsTime` is `END_OF_MEDIA` (AVTransport:1 §2.2.23)
- **FEAT**: `TransportInfo` and `TransportSettings` gain `raw*` fields keeping a vendor-defined value the enums read as null (AVTransport:3 §5.2.2)
- **INFO**: `deletePortMapping()` documents that a mapping already gone throws 714; only `getSpecificPortMappingEntry()` reads 714 as null
- **INFO**: The WAN connection docs fix the status values, error code owners and spec citations, and note that a table changing mid-walk can skip an entry
- **INFO**: `port_forward_example.dart` and `example.md` delete the mapping even when a step after the add throws
- **INFO**: `media_cast_example.dart` and `example.md` print the position through `relTimeOrNull`, not `NOT_IMPLEMENTED` as if it were one
- **INFO**: `getDevices()` and `example.md` say the result holds every device seen during the wait, not only those answering its search target


## 1.8.1

- **FIX**: A search response with an invalid LOCATION port no longer ends the process. Any failed description fetch, an `Error` included, goes to `errors`
- **FIX**: Requests to devices ignore `HTTP_PROXY` and `HTTPS_PROXY`, where they were sent to the proxy
- **FIX**: `getDevices()` no longer throws `ConcurrentModificationError` when `stop()` lands during its search
- **FIX**: Unknown elements in a description's lists are ignored, where they dropped the device or became an empty icon or allowed value (UDA 1.1 §2.3 and §2.5)
- **FIX**: An empty `<URLBase>` falls back to the description URL, where every request to the device threw `ArgumentError` (UDA 1.0 §2.1)
- **FIX**: Devices with an empty `<UDN>` are told apart by their LOCATION, where they compared equal
- **FIX**: `DeviceDescription.uuid` trims surrounding whitespace, where a padded UDN kept it and its `uuid:` prefix
- **FIX**: A `UPnPError` whose children carry a namespace prefix keeps its error code (UDA 1.1 §3.2.5)
- **INFO**: `addPortMapping()` documents that a zero lease is permanent only on version 1 services; a `WANIPConnection:2` gateway grants its maximum (WANIPConnection:2 §2.3.16)


## 1.8.0

- **FIX**: SOAP requests open with the `<?xml version="1.0"?>` declaration of the request template (UDA 1.1 §3.2.1)
- **FIX**: The M-SEARCH `MX` follows the `getDevices()` timeout, less a second for the description fetch and between 1 and 3, where it was always 3 (UDA 1.1 §1.3.2)
- **FEAT**: `DeviceDescription.presentationUrl` (UDA 1.1 §2.3)
- **FEAT**: `Argument.isReturnValue`, from the `<retval/>` marker (UDA 1.1 §2.5)
- **FEAT**: `StateVariable.defaultValue`, `multicastAttribute` and `allowedValueRange`, the bounds and step of a numeric variable (UDA 1.1 §2.5)
- **INFO**: The README notes that discovery does not hear `ssdp:alive` and `ssdp:byebye`, and how to count port mappings


## 1.7.0

- **FIX**: `RenderingControlService.getVolume()` and `getMute()` throw `FormatException` on an unreadable value, where they returned `-1` and `false`
- **FEAT**: `getVolumeOrNull()` and `getMuteOrNull()`, null where the device's value is unreadable (RenderingControl:1 §2.4.29 and §2.4.27)
- **DEPRECATED**: `getVolume()` and `getMute()`, in favour of the `OrNull` readers


## 1.6.0

- **FEAT**: `WanConnectionService.getConnectionTypeInfo()`, the connection type in effect and the ones the gateway supports (WANIPConnection:1 §2.4.2)


## 1.5.0

- **FIX**: A `dispose()` landing mid-fetch threw `Bad state: Cannot add new events after calling close`; the event is dropped instead
- **FEAT**: `DeviceDiscoverer.errors` is `Stream<Never>`, not `Stream<void>`; it carries errors only. Callers are unaffected, a subclass overriding it is not
- **INFO**: The discovery tests re-send the SSDP datagram until the discoverer answers, so a dropped one no longer fails CI


## 1.4.1

- **FIX**: The SSDP `USER-AGENT` sends three sanitised product tokens (UDA 1.1 §1.3.2). The third token is now `upnp_client/<version>`, not `Dart/<version>`
- **INFO**: Silenced the four `constant_identifier_names` infos on the spec-named `DataType` constants
- **INFO**: Declared `topics` and `issue_tracker` in `pubspec.yaml`


## 1.4.0

- **FIX**: `manufacturerUrl` and `modelUrl` were permanently null; the elements are `<manufacturerURL>` and `<modelURL>` (UDA 1.1 §3.2.1)
- **FIX**: `sendEventsAttribute` defaults to true when the attribute is omitted, and accepts the `"1"`/`"0"` spelling (UDA 1.1 §2.5)
- **FIX**: UPnP boolean values match case-insensitively (UDA 1.1 §2.5 and §3.2)
- **FIX**: `PlayMode.direct1` sends `DIRECT_1`, not `"DIRECT 1"` (AVTransport:1 §3)
- **FIX**: `SeekMode.tapeIndex` sends `TAPE-INDEX`, not `TAPE_INDEX` (AVTransport:1 §3)
- **FIX**: `getCurrentTransportActions()` trims its entries (AVTransport:1 §2.2.26)
- **FIX**: A response body carrying no `<nameResponse>`, or a SOAP fault under HTTP 200, now throws instead of returning `{}` (UDA 1.1 §3.2.5). Callers previously got `-1` from `getVolume()` and `null` from `getExternalIpAddress()` where the response was unreadable
- **FIX**: The 30-second timeout covers the whole HTTP exchange, not just the wait for headers (UDA 1.1 §3.2.2). A device stalling mid-body previously hung forever
- **FIX**: `getProtocolInfo()` skips malformed entries instead of discarding every format that parsed
- **FEAT**: `ProtocolInfo.tryParse`, the lenient counterpart of `fromString`
- **FEAT**: `WanConnectionError` names twelve codes where it named five, adding 715, 716, 726 and 727 from WANIPConnection:1 and 728, 729 and 732 from WANIPConnection:2
- **DEPRECATED**: `DeviceDescription.modelType` — no UPnP version defines a `<modelType>` element. Still parses until removal
- **INFO**: Added the AVTransport:3 specification under `doc/`


## 1.3.1

- **INFO**: Silenced the `namespace`/`namespaces` deprecation warnings introduced by xml 7.0.1. No behaviour change: the replacements require Dart 3.11, above this package's 3.8 SDK floor.

## 1.3.0

- **FEAT**: IGD NAT port mapping through `WanConnectionService`, subclassed as `WanIpConnectionService` (`WANIPConnection`) and `WanPppConnectionService` (`WANPPPConnection`) because both declare the same actions: `addPortMapping()`, `deletePortMapping()`, `getSpecificPortMappingEntry()`, `getGenericPortMappingEntry()` and `listPortMappings()`
- **FEAT**: WAN connection state on the same services: `getExternalIpAddress()`, `getStatusInfo()` and `getNatRsipStatus()`. IGD error codes are named in `WanConnectionError`; 713 ends a mapping enumeration and 714 means "no such mapping", both surfacing as `null`
- **FEAT**: Typed device profiles `InternetGatewayDevice`, `WanDevice`, `WanConnectionDevice`, `MediaRenderer` and `MediaServer`, returned by the new `Device.fromXmlTyped()` that discovery now uses. The gateway tiers mirror IGD:1 §2.2, so `gateway.connections` walks the two `deviceList` levels the template requires rather than searching for the service
- **FEAT**: `UpnpDeviceType` and `UpnpServiceType` name every standard type URN this package references, matching version-independently per UDA 1.1 §1.3.2. `urn()` doubles as an SSDP search target: `getDevices(searchTarget: UpnpDeviceType.internetGatewayDevice.urn())`
- **FEAT**: `Device.findService<T>()`, `findServices<T>()` and `allServices` search a device's whole subtree, for devices that do not follow their template
- **FEAT**: `Device.serviceOfType()` and `Service.standardType` match on the UPnP service type rather than a Dart type, which is how to reach a service with no typed wrapper
- **DEPRECATED**: `Device.avTransportService()`, `renderingControlService()` and `connectionManagerService()` — these belong to a device profile rather than to every device. Use `MediaRenderer.avTransport`, `MediaRenderer.renderingControl` and `MediaRenderer.connectionManager`, or the `MediaServer` equivalents. The old methods still behave identically
- **INFO**: New `example/port_forward_example.dart` and `example/media_cast_example.dart`, with `example/example.md` as the entry point
- **INFO**: Added the InternetGatewayDevice, WANDevice, WANConnectionDevice, WANIPConnection and WANPPPConnection specifications under doc/
- **INFO**: Reorganised `lib/src/` into `devices/`, `services/`, `types/`, `utils/` and `didl/`.

## 1.2.2

- **FIX**: `Device` equality and hashCode disagreed when one device had a UDN and the other did not (UDA 1.1 §2.3)


## 1.2.0

- **FEAT**: Widened the `xml` constraint to `>=6.6.1 <8.0.0`, so packages depending on xml 7 are no longer blocked
- **INFO**: Added a test suite, and CI running analyze, tests and packaging checks on pull requests


## 1.1.1

- **FIX**: Check the HTTP status before parsing device and service descriptions (UDA 1.1 §2.11)


## 1.1.0

- **FEAT**: New `MusicTrack.protocolInfo` for the required `res@protocolInfo` attribute
- **FIX**: DIDL-Lite element order, `dc:title` precedes `upnp:class` (ContentDirectory:1)
- **FIX**: SOAP `in` argument order now follows the SCPD (UDA 1.1 §3.2.1)
- **FIX**: `eventSubURL` element name (UDA 1.1 §2.3)
- **INFO**: Added UPnP specs and XML schemas under doc/, with an index


## 1.0.5

- **FIX**: Excluded `doc/` from the published package (1.0.4 shipped 4.5 MB of spec PDFs)


## 1.0.4

- **INFO**: Moved UPnP specs to doc/spec
- **FEAT**: Improved sendToControlUrl() statusCode handling
- **FEAT**: Faster device discovery stream deduplication
- **FIX**: ProtocolInfo colons parsing (ConnectionManager:1 §2.5.2)
- **FIX**: Added random delay between UDP retransmission (UDA 1.1 §1.3.2)
- **FIX**: Only check for `200 OK` response in status line (UDA 1.1 §1.3.3)
- **FIX**: Device equality and hashCode for UUID-less devices
- **FIX**: fixed_14_4 DataType value


## 1.0.3

- **INFO**: Updated the SDK lower bound to 3.8
- **FIX**: UPnP v1.0 boolean handling (UDA 1.1 §2.3.9)
- **FIX**: URLBase retrieval in Discoverer (UDA 1.1 §2.3)
- **FIX**: Service url resolution (UDA 1.1 §2.3)
- **FIX**: RangeError on invalid LOCATION header (UDA 1.1 §1.3.3)

## 1.0.2

- **INFO**: Stable release
- **INFO**: Added documentation for UPnP Device Architecture (UDA 1.0 and UDA 1.1)  
- **FEAT**: New method to dispose the discoverer
- **FEAT**: New UPnPException to parse the error SOAP
- **FEAT**: Configurable multicastHops in the discoverer (UDA 1.1 §1.3.2:)
- **FIX**: Discovering devices on IPv6 networks
- **FIX**: HttpClient(s) never closed
- **FIX**: Removed HTTP version and ServiceType version restrictions
- **FIX**: Adjusted UPnP 1.0 device handling (UDA 1.1 §1.1.4)
- **FIX**: Missing USER-AGENT header (UDA 1.1)
- **FIX**: No timeout on requests (UDA 1.1 §3.2.2)

## 1.0.1

- **FEAT**: Improving error handling

## 1.0.0

- **FEAT**: First DLNA Implementation for media casting
- **INFO**: Add Documentation for Android permissions

## 0.0.12

- **FEAT**: Add searchTarget in discovery getDevices() method
- **FIX**: Skip closed connections and partial reponses details

## 0.0.11

- **FEAT**: New method to stop the discoverer

## 0.0.10

- **INFO**: Add dart fix to workflow

## 0.0.9

- **INFO**: Automatic publish workflow
            Adjust dart formatting

## 0.0.8

- **FEAT**: Bump dart sdk constraint to >=3.0.0 <4.0.0
            Updated dependencies

## 0.0.7

- **FEAT**: Bump dart sdk constraint to >=2.19.0

## 0.0.6

- **NEW**: Devices now support embedded devices, loaded in constructor
- **FIX**: urlBase default value and removed it from device constructor

## 0.0.5

- **BREAKING**: Device xml constructor now needs to receive a \<device/> node to be considerer valid
- **NEW**: Added Service class with constructor/loader from xml
- **FEAT**: Icon List now loading in Device class

## 0.0.4

- **FEAT**: Decrease dart sdk constraint to >=2.12.0

## 0.0.3

- **BREAKING**: Discoverer search function now private
- **NEW**: Added Device class with constructor/loader from xml
- **NEW**: Added getDevices method in DeviceDiscoverer to get list of devices

## 0.0.2

- **NEW**: SSDP Discovery M-Search request

## 0.0.1

- First attemp to publish package
