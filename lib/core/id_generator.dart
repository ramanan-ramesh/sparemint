import 'dart:math';

class IdGenerator {
  IdGenerator({Random? random}) : _random = random ?? Random.secure();

  final Random _random;
  int _sequence = 0;

  String newId([String prefix = '']) {
    final time = DateTime.now().toUtc().microsecondsSinceEpoch.toRadixString(
      36,
    );
    final sequence = (_sequence++ % 1296).toRadixString(36).padLeft(2, '0');
    final noise = _random.nextInt(1679616).toRadixString(36).padLeft(4, '0');
    return '$prefix$time$sequence$noise';
  }
}
