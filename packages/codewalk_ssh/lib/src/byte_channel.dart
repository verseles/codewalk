/// A two-way byte stream, independent of the underlying transport.
abstract interface class ByteChannel {
  /// Ends when the other side or the connection does.
  Stream<List<int>> get input;
  void add(List<int> bytes);
  Future<void> close();
}

/// A [ByteChannel] through a program that stands between the two sides. It may
/// go on when the other side is gone, and notice only when something is
/// written.
abstract interface class RelayedByteChannel implements ByteChannel {}
