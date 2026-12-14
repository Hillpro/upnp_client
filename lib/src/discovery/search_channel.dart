import 'dart:async';
import 'dart:io';

import 'package:upnp_client/src/discovery/ssdp.dart';

/// One address family of a started search: what `SsdpSearch.start` was asked
/// for, and the socket bound for it, bound again after the system closes it.
///
/// [close] is final: a closed channel never gets a socket again, and a bind
/// that completes after it closes its own socket.
final class SearchChannel {
  /// [onReadable] is called with the socket that has a datagram to read, and
  /// [onError] with what a socket reports before the system closes it, until
  /// [close].
  SearchChannel(
    this.family,
    this._port,
    this._multicastHops, {
    required void Function(RawDatagramSocket socket) onReadable,
    required void Function(Object error, StackTrace stack) onError,
  }) : _onReadable = onReadable,
       _onError = onError;

  final SsdpFamily family;
  final int _port;
  final int _multicastHops;
  final void Function(RawDatagramSocket socket) _onReadable;
  final void Function(Object error, StackTrace stack) _onError;

  /// The zone of the `SsdpSearch.start` that made this channel, where every
  /// socket of it listens: one bound again by a later search still fetches
  /// descriptions under the `HttpOverrides` the start was given.
  final _zone = Zone.current;

  /// Whether a bind failure skips this channel rather than failing the
  /// search: IPv6 is optional for a control point (UDA 1.1 §A.2).
  bool get optional => family.bindAddress.type == InternetAddressType.IPv6;

  /// Null while no socket is open.
  RawDatagramSocket? get socket => _socket;
  RawDatagramSocket? _socket;

  Future<AsyncError?>? _bindInProgress;

  bool get closed => _closed;
  var _closed = false;

  void close() {
    _closed = true;
    _socket?.close();
    _socket = null;
  }

  /// Binds a socket unless one is open or this channel has closed, and
  /// returns what went wrong with the bind this call started, or null.
  ///
  /// A call that finds a bind in progress waits for it and returns null: its
  /// failure belongs to the call that started it, so overlapping searches
  /// report one failure once.
  Future<AsyncError?> ensureBound() async {
    if (_closed || _socket != null) return null;
    final inProgress = _bindInProgress;
    if (inProgress != null) {
      await inProgress;
      return null;
    }

    // The failure leaves the zone as a value: a future's error does not cross
    // into another error zone, where the caller would wait forever.
    final bind = _bindInProgress = _zone.run(
      () => _bind().then<AsyncError?>((_) => null, onError: AsyncError.new),
    );
    final failure = await bind;
    _bindInProgress = null;
    return failure;
  }

  Future<void> _bind() async {
    final socket = await _openSocket();
    if (_closed) {
      socket.close();
      return;
    }
    _socket = socket;

    // dart:io closes a datagram socket after any error it reports.
    void forget() {
      if (_socket == socket) _socket = null;
    }

    socket.listen(
      (event) {
        if (event == RawSocketEvent.read) _onReadable(socket);
      },
      onError: (Object error, StackTrace stack) {
        forget();
        // dart:io can deliver an error after close(), which asked for quiet.
        if (!_closed) _onError(error, stack);
      },
      onDone: forget,
    );
  }

  /// A socket bound for this channel, closed again if the system refuses
  /// its hop limit.
  Future<RawDatagramSocket> _openSocket() async {
    final socket = await RawDatagramSocket.bind(family.bindAddress, _port);
    try {
      // UDA 1.1 §1.3.2: TTL SHOULD default to 2 and SHOULD be configurable.
      socket.multicastHops = _multicastHops;
    } catch (_) {
      socket.close();
      rethrow;
    }
    return socket;
  }
}
