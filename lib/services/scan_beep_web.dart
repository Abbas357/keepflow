import 'dart:js_interop';

@JS('AudioContext')
extension type _Audio._(JSObject _) implements JSObject {
  external factory _Audio();
  external _Oscillator createOscillator();
  external _Gain createGain();
  external JSObject get destination;
  external double get currentTime;
}

extension type _Oscillator._(JSObject _) implements JSObject {
  external _Param get frequency;
  external set type(String value);
  external void connect(JSObject node);
  external void start(double when);
  external void stop(double when);
}

extension type _Gain._(JSObject _) implements JSObject {
  external _Param get gain;
  external void connect(JSObject node);
}

extension type _Param._(JSObject _) implements JSObject {
  external set value(double v);
}

_Audio? _audio;

void beep({required bool known}) {
  try {
    final a = _audio ??= _Audio();
    final notes = known ? [(1760.0, 0.0)] : [(330.0, 0.0), (330.0, 0.16)];
    for (final (hz, delay) in notes) {
      final osc = a.createOscillator()..type = 'square';
      osc.frequency.value = hz;
      final gain = a.createGain();
      gain.gain.value = 0.08;
      osc.connect(gain);
      gain.connect(a.destination);
      final at = a.currentTime + delay;
      osc.start(at);
      osc.stop(at + 0.09);
    }
  } catch (_) {
    // No sound where the browser has no audio.
  }
}
