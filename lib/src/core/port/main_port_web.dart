/// The web has one isolate: the task runs in the page, and
/// `FlutterForegroundTask.sendDataToMain` calls the data callbacks directly.
/// This stands in for the isolate port so the web build does not import
/// `dart:isolate`.
class MainPort {
  MainPort._();

  static MainPort? open(String name, void Function(Object data) onData) => null;

  void close() {}

  static bool send(String name, Object data) => false;
}
