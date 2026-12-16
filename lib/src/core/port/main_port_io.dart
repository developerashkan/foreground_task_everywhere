import 'dart:async';
import 'dart:isolate';
import 'dart:ui';

/// The port the UI isolate listens on for data from the task isolate
/// (Android, iOS and desktop run the task in another isolate).
class MainPort {
  MainPort._(this._port, this._subscription);

  final ReceivePort _port;
  final StreamSubscription<Object?> _subscription;

  /// Registers a new port under [name] and calls [onData] for each message.
  /// Returns null when the name could not be registered.
  static MainPort? open(String name, void Function(Object data) onData) {
    final ReceivePort port = ReceivePort();
    IsolateNameServer.removePortNameMapping(name);
    if (!IsolateNameServer.registerPortWithName(port.sendPort, name)) {
      port.close();
      return null;
    }
    // send() only takes non-null data.
    return MainPort._(port, port.listen((Object? data) => onData(data!)));
  }

  void close() {
    _subscription.cancel();
    _port.close();
  }

  /// Sends [data] to the port registered under [name], from any isolate.
  /// Returns false when no port is registered.
  static bool send(String name, Object data) {
    final SendPort? port = IsolateNameServer.lookupPortByName(name);
    if (port == null) return false;
    port.send(data);
    return true;
  }
}
