import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Plays the "new order" chime on the Primary terminal.
///
/// The counter is a noisy place and nobody watches the screen continuously, so
/// the sound — not the popup — is what actually gets an order noticed.
class NotificationSound {
  NotificationSound._();
  static final NotificationSound instance = NotificationSound._();

  final AudioPlayer _player = AudioPlayer();
  bool _muted = false;
  bool _isHardwarePlaying = false;
  bool _hardwareReplayQueued = false;
  DateTime? _lastHardwarePlayAt;

  /// Minimum interval between overlapping real audio chimes so simultaneous
  /// orders coalesce cleanly instead of crashing/cutting off native audio.
  static const Duration _minHardwareChimeGap = Duration(milliseconds: 400);

  /// Test seam to intercept audio playback in headless unit/widget tests.
  @visibleForTesting
  Future<void> Function()? playOverride;

  bool get isMuted => _muted;
  void setMuted(bool value) => _muted = value;

  /// Plays the chime, falling back to the platform alert sound.
  ///
  /// Concurrent hardware playback requests are serialized and rapid bursts are
  /// coalesced so native audio channels never overlap or distort.
  Future<void> playNewOrder() async {
    if (_muted) return;

    if (playOverride != null) {
      await playOverride!();
      return;
    }

    if (_isHardwarePlaying) {
      _hardwareReplayQueued = true;
      return;
    }

    final now = DateTime.now();
    if (_lastHardwarePlayAt != null &&
        now.difference(_lastHardwarePlayAt!) < _minHardwareChimeGap) {
      return;
    }

    _isHardwarePlaying = true;
    try {
      do {
        _hardwareReplayQueued = false;
        final startedAt = DateTime.now();
        if (_lastHardwarePlayAt != null &&
            startedAt.difference(_lastHardwarePlayAt!) < _minHardwareChimeGap) {
          continue;
        }
        _lastHardwarePlayAt = startedAt;
        try {
          await _player.stop();
          await _player.play(AssetSource('sounds/new_order.wav'));
        } catch (error) {
          debugPrint('Chime unavailable, falling back to system alert: $error');
          try {
            await SystemSound.play(SystemSoundType.alert);
          } catch (_) {
            // Nothing further to try — stay silent rather than throw.
          }
        }
      } while (_hardwareReplayQueued);
    } finally {
      _isHardwarePlaying = false;
    }
  }

  Future<void> dispose() async {
    await _player.dispose();
  }
}
