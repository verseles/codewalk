/// A two-way byte stream, independent of the underlying transport.
abstract interface class ByteChannel {
  /// Ends when the other side or the connection does.
  Stream<List<int>> get input;
  void add(List<int> bytes);
  Future<void> close();
}
