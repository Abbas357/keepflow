import 'dart:isolate';
import 'dart:ui';

const _name = 'keepflow_reminder_presses';

/// Android runs the button of a notice in an isolate of its own; this wakes the app's, if it is running.
void wakeApp() => IsolateNameServer.lookupPortByName(_name)?.send(null);

void onWake(void Function() woken) {
  final port = ReceivePort()..listen((_) => woken());
  // One left by an engine that is gone.
  IsolateNameServer.removePortNameMapping(_name);
  IsolateNameServer.registerPortWithName(port.sendPort, _name);
}
