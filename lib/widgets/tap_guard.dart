import 'dart:async';

final Expando<bool> _running = Expando('tap guard');

/// Runs [action] unless an earlier tap with the same [key] is still running.
///
/// A second tap on Save while the first is still working does nothing, so
/// one tap makes one record. Use the screen's State (or any object that
/// lives as long as the button) as [key].
Future<void> once(Object key, FutureOr<void> Function() action) async {
  if (_running[key] == true) return;
  _running[key] = true;
  try {
    await action();
  } finally {
    _running[key] = null;
  }
}

/// Whether an action guarded by [once] with [key] is running now.
bool isRunning(Object key) => _running[key] == true;
