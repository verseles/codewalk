/// The part of `native/include/tinyasr.h` CodeWalk calls.
library;

import 'dart:ffi';

import 'package:ffi/ffi.dart';

final class NativeModels extends Opaque {}

final class NativeSession extends Opaque {}

@Native<Uint32 Function()>(symbol: 'tinyasr_version')
external int version();

@Native<
  Pointer<NativeModels> Function(
    Pointer<Uint8>,
    Size,
    Pointer<Uint8>,
    Size,
    Pointer<Utf8>,
    Size,
  )
>(symbol: 'tinyasr_load')
external Pointer<NativeModels> load(
  Pointer<Uint8> asr,
  int asrLength,
  Pointer<Uint8> vad,
  int vadLength,
  Pointer<Utf8> error,
  int errorLength,
);

@Native<Void Function(Pointer<NativeModels>)>(symbol: 'tinyasr_free')
external void free(Pointer<NativeModels> models);

@Native<Uint32 Function(Pointer<NativeModels>)>(symbol: 'tinyasr_lang_count')
external int langCount(Pointer<NativeModels> models);

@Native<Pointer<Utf8> Function(Pointer<NativeModels>, Uint32)>(
  symbol: 'tinyasr_lang',
)
external Pointer<Utf8> lang(Pointer<NativeModels> models, int index);

@Native<Void Function(Pointer<NativeModels>, Uint32)>(
  symbol: 'tinyasr_set_threads',
)
external void setThreads(Pointer<NativeModels> models, int threads);

@Native<
  Pointer<NativeSession> Function(
    Pointer<NativeModels>,
    Pointer<Utf8>,
    Pointer<Utf8>,
    Pointer<NativeFunction<Double Function()>>,
    Uint32,
    Int,
  )
>(symbol: 'tinyasr_session_new')
external Pointer<NativeSession> sessionNew(
  Pointer<NativeModels> models,
  Pointer<Utf8> langs,
  Pointer<Utf8> startLang,
  Pointer<NativeFunction<Double Function()>> clock,
  int beam,
  int lowCpu,
);

@Native<Pointer<Utf8> Function(Pointer<NativeSession>, Pointer<Float>, Size)>(
  symbol: 'tinyasr_session_push',
)
external Pointer<Utf8> sessionPush(
  Pointer<NativeSession> session,
  Pointer<Float> samples,
  int count,
);

@Native<Pointer<Utf8> Function(Pointer<NativeSession>)>(
  symbol: 'tinyasr_session_finish',
)
external Pointer<Utf8> sessionFinish(Pointer<NativeSession> session);

@Native<Void Function(Pointer<NativeSession>)>(symbol: 'tinyasr_session_free')
external void sessionFree(Pointer<NativeSession> session);
