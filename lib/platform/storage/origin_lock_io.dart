Future<T> runExclusive<T>(String name, Future<T> Function() operation) =>
    operation();
