/// Two-way bytes to a Codex app-server, whatever carries them.
abstract interface class ByteChannel {
  /// Ends when the other side or the connection does.
  Stream<List<int>> get input;
  void add(List<int> bytes);
  Future<void> close();
}
