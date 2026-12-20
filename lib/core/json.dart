typedef Json = Map<String, dynamic>;

DateTime? dateFromJson(Object? value) =>
    value == null ? null : DateTime.parse(value as String).toUtc();

String? dateToJson(DateTime? value) => value?.toUtc().toIso8601String();

T enumFromJson<T extends Enum>(List<T> values, Object? name, T fallback) {
  for (final value in values) {
    if (value.name == name) return value;
  }
  return fallback;
}

List<String> stringListFromJson(Object? value) =>
    value == null ? <String>[] : List<String>.from(value as List);
