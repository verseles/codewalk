import 'dart:math' as math;
import 'dart:typed_data';

/// Turns a stream of mono samples into another rate, for a microphone that
/// records at one of its own: a windowed sinc, which keeps what is above the
/// new rate from folding into the speech.
final class AudioResampler {
  AudioResampler({required this.from, required this.to})
    : _scale = math.min(1, to / from) {
    final divisor = from.gcd(to);
    _step = from ~/ divisor;
    _phases = to ~/ divisor;
    _half = (_zeros / _scale).ceil();
    _kernels = List.filled(_phases, null);
    // Silence before the first sample, so it has a full window.
    _held = Float32List(_half);
  }

  final int from;
  final int to;

  static const _zeros = 12;

  final double _scale;
  late final int _step;
  late final int _phases;
  late final int _half;
  late final List<Float32List?> _kernels;

  /// The samples a later window still needs, and the next output's place in
  /// them: `_at + _phase / _phases`.
  late Float32List _held;
  late int _at = _half;
  int _phase = 0;

  Float32List add(Float32List samples) {
    final input = Float32List(_held.length + samples.length)
      ..setAll(0, _held)
      ..setAll(_held.length, samples);
    final out = <double>[];
    while (_at + _half < input.length) {
      final kernel = _kernels[_phase] ??= _kernel(_phase / _phases);
      final start = _at - _half + 1;
      var sum = 0.0;
      for (var i = 0; i < kernel.length; i++) {
        sum += input[start + i] * kernel[i];
      }
      out.add(sum);
      _phase += _step;
      _at += _phase ~/ _phases;
      _phase %= _phases;
    }
    final drop = math.min(math.max(0, _at - _half), input.length);
    _held = Float32List.sublistView(input, drop);
    _at -= drop;
    return Float32List.fromList(out);
  }

  /// The weights of the samples from `_half - 1` before to `_half` after a
  /// point [offset] past one, adding up to 1.
  Float32List _kernel(double offset) {
    final out = Float32List(2 * _half);
    var total = 0.0;
    for (var i = 0; i < out.length; i++) {
      final x = i - _half + 1 - offset;
      final angle = math.pi * x * _scale;
      final sinc = angle.abs() < 1e-9 ? 1.0 : math.sin(angle) / angle;
      final window = x.abs() >= _half
          ? 0.0
          : 0.5 + 0.5 * math.cos(math.pi * x / _half);
      total += out[i] = sinc * window;
    }
    for (var i = 0; i < out.length; i++) {
      out[i] /= total;
    }
    return out;
  }
}
