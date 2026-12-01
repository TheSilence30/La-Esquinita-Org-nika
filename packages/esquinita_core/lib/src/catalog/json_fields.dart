/// Payload readers shared by the catalog commands and edits. Not exported.
library;

/// [m]'s [k], required and of type [T]; else a [FormatException].
T reqField<T>(Map<String, Object?> m, String k) => switch (m[k]) {
  final T v => v,
  _ => throw FormatException('$k: missing or wrong type'),
};

/// [m]'s [k] of type [T], or null; a [FormatException] for another type.
T? optField<T>(Map<String, Object?> m, String k) => switch (m[k]) {
  null => null,
  final T v => v,
  _ => throw FormatException('$k: wrong type'),
};

/// [m]'s [k], a list of JSON objects.
List<Map<String, Object?>> objectList(Map<String, Object?> m, String k) => [
  for (final e in reqField<List<Object?>>(m, k))
    e is Map<String, Object?> ? e : throw FormatException('$k: objects'),
];
