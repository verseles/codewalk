import 'dart:async';
import 'dart:io' show pid;

import 'package:dbus/dbus.dart';

import '../../shared/media/media_controls.dart';

/// Linux's media controls: MPRIS, the freedesktop standard GNOME, KDE and
/// `playerctl` speak. The app is on the bus only while something plays or is
/// paused, so desktops show no empty player.
final class MprisMediaControls implements MediaControlsPort {
  MprisMediaControls({
    DBusClient Function()? connect,
    DateTime Function()? clock,
  }) : _connect = connect ?? DBusClient.session,
       _clock = clock ?? DateTime.now;

  final DBusClient Function() _connect;
  final DateTime Function() _clock;
  final _commands = StreamController<MediaCommand>.broadcast();
  DBusClient? _bus;
  _Player? _player;

  /// One for each window: each runs a process of its own.
  static final busName = 'org.mpris.MediaPlayer2.codewalk.instance$pid';

  @override
  bool get controlsReadAloud => false;

  @override
  Stream<MediaServiceEvent> get serviceEvents => const Stream.empty();

  @override
  Stream<MediaCommand> get commands => _commands.stream;

  @override
  Future<int?> start() async => null;

  @override
  Future<void> show(NowPlaying now) => _try(() async {
    final shown = _player;
    if (shown != null) return shown.update(now);
    final bus = _bus ??= _connect();
    final player = _Player(now, _clock, _commands.add);
    await bus.registerObject(player);
    _player = player;
    await bus.requestName(busName);
  });

  @override
  Future<void> clear() => _try(() async {
    final player = _player;
    if (player == null) return;
    _player = null;
    await _bus?.releaseName(busName);
    await _bus?.unregisterObject(player);
  });

  @override
  Future<void> dispose() async {
    await clear();
    await _try(() async => _bus?.close());
    _bus = null;
    await _commands.close();
  }

  /// A desktop without a session bus has no controls.
  Future<void> _try(Future<void> Function() act) async {
    try {
      await act();
    } on Object {
      // What plays goes on.
    }
  }
}

final class _Player extends DBusObject {
  _Player(this._now, this._clock, this._command)
    : _at = _clock(),
      super(DBusObjectPath('/org/mpris/MediaPlayer2'));

  static const _root = 'org.mpris.MediaPlayer2';
  static const _interface = 'org.mpris.MediaPlayer2.Player';
  static const _buttons = [
    'Play',
    'Pause',
    'PlayPause',
    'Stop',
    'Next',
    'Previous',
  ];

  final DateTime Function() _clock;
  final void Function(MediaCommand) _command;
  NowPlaying _now;
  DateTime _at;

  DBusObjectPath get _track =>
      DBusObjectPath('/com/verseles/codewalk/track/${_now.token}');

  Duration get _position {
    if (!_now.playing) return _now.position;
    final at = _now.position + _clock().difference(_at);
    return _now.canSeek && at > _now.duration ? _now.duration : at;
  }

  Future<void> update(NowPlaying now) async {
    final before = _player;
    final expected = _position;
    // While paused, any move is a jump.
    final still = !_now.playing && !now.playing;
    final jumped =
        now.token == _now.token &&
        (now.position - expected).abs() >
            (still ? Duration.zero : const Duration(seconds: 1));
    _now = now;
    _at = _clock();
    final changed = {
      for (final MapEntry(:key, :value) in _player.entries)
        // Clients extrapolate the position, and ask for it when they need it.
        if (key != 'Position' && before[key] != value) key: value,
    };
    if (changed.isNotEmpty) {
      await emitPropertiesChanged(_interface, changedProperties: changed);
    }
    if (jumped) {
      await emitSignal(_interface, 'Seeked', [
        DBusInt64(now.position.inMicroseconds),
      ]);
    }
  }

  Map<String, DBusValue> get _about => {
    'Identity': const DBusString('CodeWalk'),
    'DesktopEntry': const DBusString('com.verseles.codewalk'),
    'CanQuit': const DBusBoolean(false),
    'CanRaise': const DBusBoolean(false),
    'HasTrackList': const DBusBoolean(false),
    'SupportedUriSchemes': DBusArray.string(const []),
    'SupportedMimeTypes': DBusArray.string(const []),
  };

  Map<String, DBusValue> get _player => {
    'PlaybackStatus': DBusString(_now.playing ? 'Playing' : 'Paused'),
    'Metadata': DBusDict.stringVariant({
      'mpris:trackid': _track,
      'xesam:title': DBusString(_now.title),
      'xesam:artist': DBusArray.string(const ['CodeWalk']),
      if (_now.canSeek) 'mpris:length': DBusInt64(_now.duration.inMicroseconds),
    }),
    'Position': DBusInt64(_position.inMicroseconds),
    'Rate': const DBusDouble(1),
    'MinimumRate': const DBusDouble(1),
    'MaximumRate': const DBusDouble(1),
    'Volume': const DBusDouble(1),
    'CanGoNext': const DBusBoolean(false),
    'CanGoPrevious': const DBusBoolean(false),
    'CanPlay': DBusBoolean(_now.canPlay),
    'CanPause': const DBusBoolean(true),
    'CanSeek': DBusBoolean(_now.canSeek),
    'CanControl': const DBusBoolean(true),
  };

  Map<String, DBusValue> _of(String interface) => switch (interface) {
    _root => _about,
    _interface => _player,
    _ => const {},
  };

  @override
  List<DBusIntrospectInterface> introspect() {
    DBusIntrospectMethod method(
      String name, [
      Map<String, String> takes = const {},
    ]) => DBusIntrospectMethod(
      name,
      args: [
        for (final MapEntry(key: name, value: type) in takes.entries)
          DBusIntrospectArgument(
            DBusSignature(type),
            DBusArgumentDirection.in_,
            name: name,
          ),
      ],
    );
    List<DBusIntrospectProperty> properties(Map<String, DBusValue> values) => [
      for (final MapEntry(:key, :value) in values.entries)
        DBusIntrospectProperty(
          key,
          value.signature,
          access: DBusPropertyAccess.read,
        ),
    ];
    return [
      DBusIntrospectInterface(
        _root,
        methods: [method('Raise'), method('Quit')],
        properties: properties(_about),
      ),
      DBusIntrospectInterface(
        _interface,
        methods: [
          for (final name in _buttons) method(name),
          method('Seek', {'Offset': 'x'}),
          method('SetPosition', {'TrackId': 'o', 'Position': 'x'}),
          method('OpenUri', {'Uri': 's'}),
        ],
        signals: [
          DBusIntrospectSignal(
            'Seeked',
            args: [
              DBusIntrospectArgument(
                DBusSignature('x'),
                DBusArgumentDirection.out,
                name: 'Position',
              ),
            ],
          ),
        ],
        properties: properties(_player),
      ),
    ];
  }

  @override
  Future<DBusMethodResponse> getProperty(String interface, String name) async {
    final value = _of(interface)[name];
    return value == null
        ? DBusMethodErrorResponse.unknownProperty()
        : DBusGetPropertyResponse(value);
  }

  @override
  Future<DBusMethodResponse> getAllProperties(String interface) async =>
      DBusGetAllPropertiesResponse(_of(interface));

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async {
    if (call.interface == _root) {
      // Neither is offered, and the standard has them do nothing then.
      return call.name == 'Raise' || call.name == 'Quit'
          ? DBusMethodSuccessResponse()
          : DBusMethodErrorResponse.unknownMethod();
    }
    if (call.interface != _interface) {
      return DBusMethodErrorResponse.unknownInterface();
    }
    void tell(MediaAction action, [Duration? position]) =>
        _command(MediaCommand(_now.token, action, position: position));
    switch ((call.name, call.values)) {
      case ('Play', _):
        tell(MediaAction.play);
      case ('Pause', _):
        tell(MediaAction.pause);
      case ('PlayPause', _):
        tell(MediaAction.toggle);
      case ('Stop', _):
        tell(MediaAction.stop);
      case ('Seek', [DBusInt64(value: final by)]):
        tell(MediaAction.seek, _position + Duration(microseconds: by));
      case (
        'SetPosition',
        [final DBusObjectPath track, DBusInt64(value: final at)],
      ):
        // One of another track, or out of it, is ignored by the standard.
        final to = Duration(microseconds: at);
        if (track == _track && !to.isNegative && to <= _now.duration) {
          tell(MediaAction.seek, to);
        }
      case ('Next' || 'Previous' || 'OpenUri', _):
        break;
      case ('Seek' || 'SetPosition', _):
        return DBusMethodErrorResponse.invalidArgs();
      default:
        return DBusMethodErrorResponse.unknownMethod();
    }
    return DBusMethodSuccessResponse();
  }
}
