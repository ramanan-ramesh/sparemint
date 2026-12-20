abstract class Clock {
  DateTime nowUtc();
}

class SystemClock implements Clock {
  const SystemClock();

  @override
  DateTime nowUtc() => DateTime.now().toUtc();
}

class FixedClock implements Clock {
  FixedClock(DateTime now) : current = now.toUtc();

  DateTime current;

  @override
  DateTime nowUtc() => current;

  void advance(Duration by) => current = current.add(by);
}
