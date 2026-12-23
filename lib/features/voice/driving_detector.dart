import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../shared/voice/driving_sensors.dart';
import '../../shared/voice/driving_watch.dart';

/// What to watch: which signs besides Android Auto.
typedef DrivingWish = ({bool activity, bool speed, String? car});

/// Watches for a car only while the app shows and somebody [want]s to know
/// (#667).
class DrivingDetector {
  DrivingDetector(this.sensors, this._onChanged) {
    _signs = sensors.signs.listen(_watch.add);
  }

  final DrivingSensors sensors;
  final VoidCallback _onChanged;
  late final _watch = DrivingWatch(_onChanged);
  late final StreamSubscription<DrivingSign> _signs;
  AppLifecycleListener? _lifecycle;
  bool _visible = true;
  bool _disposed = false;

  DrivingWish? _wish;
  DrivingWish? _running;

  /// Whether physical activity may be used; null until the device said.
  DrivingAccess? get access => _access;
  DrivingAccess? _access;

  bool get driving => _watch.driving;

  Future<void> start() async {
    if (_disposed || _lifecycle != null) return;
    _lifecycle = AppLifecycleListener(
      onHide: () {
        _visible = false;
        _apply();
      },
      onShow: () {
        _visible = true;
        _watch.resume();
        _apply();
      },
      // The user may come back from the system's settings.
      onResume: () => unawaited(_readAccess()),
    );
    await _readAccess();
  }

  Future<void> _readAccess() async {
    final read = await sensors.activityAccess();
    // Only a request tells that the system no longer asks.
    _set(
      read == DrivingAccess.ask && _access == DrivingAccess.blocked
          ? DrivingAccess.blocked
          : read,
    );
  }

  Future<void> requestActivity() async => _set(await sensors.requestActivity());

  void _set(DrivingAccess access) {
    if (_disposed || access == _access) return;
    _access = access;
    _apply();
    _onChanged();
  }

  /// Null wants nothing.
  void want(DrivingWish? wish) {
    _wish = wish;
    _apply();
  }

  /// Keeps what was noticed a while longer.
  void hold() => _watch.hold();

  void _apply() {
    final wish = _wish;
    final next = _disposed || !_visible || wish == null
        ? null
        : (
            activity: wish.activity && _access == DrivingAccess.granted,
            speed: wish.speed,
            car: wish.car,
          );
    if (next == _running) return;
    _running = next;
    if (next == null) {
      unawaited(sensors.unwatch());
      _watch.pause();
    } else {
      unawaited(
        sensors.watch(
          activity: next.activity,
          speed: next.speed,
          car: next.car,
        ),
      );
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    if (_running != null) unawaited(sensors.unwatch());
    _running = null;
    _lifecycle?.dispose();
    unawaited(_signs.cancel());
    _watch.dispose();
  }
}
