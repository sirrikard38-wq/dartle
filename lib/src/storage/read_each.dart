/// Each readable item of [list] (a JSON list of objects), read by [read]. One
/// that cannot be read (a field missing, or of another kind - written by an
/// older or newer version, or broken) is left out alone: never the whole
/// book, which every phone would then take for an empty one.
List<T> readEach<T>(Object? list, T Function(Map<String, Object?> item) read) {
  final out = <T>[];
  if (list is! List) return out;
  for (final item in list) {
    if (item is! Map) continue;
    try {
      out.add(read(item.cast<String, Object?>()));
    } on Object {
      // Left out.
    }
  }
  return out;
}

/// [value] when it is a [T]; else null (a field of another kind is as good as
/// none).
T? readAs<T>(Object? value) => value is T ? value : null;
