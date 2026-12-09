import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';

/// A singleton service to manage audio feedback for scanning and other interactions.
/// Lazily allocates native AudioPlayer instances on first playback to save RAM at boot.
class AudioService {
  static final AudioService _instance = AudioService._internal();
  static AudioService get instance => _instance;

  AudioPlayer? _successPlayer;
  AudioPlayer? _errorPlayer;
  Future<void>? _initFuture;

  AudioService._internal();

  Future<void> _ensureInitialized() {
    return _initFuture ??= _initialize();
  }

  Future<void> _initialize() async {
    try {
      debugPrint('AudioService: Pre-loading audio assets...');
      final success = AudioPlayer();
      final error = AudioPlayer();
      await success.setReleaseMode(ReleaseMode.stop);
      await error.setReleaseMode(ReleaseMode.stop);
      await success.setSource(AssetSource('audio/Scan Confirm.mp3'));
      await error.setSource(AssetSource('audio/Scan Reject.mp3'));
      await success.setVolume(1.0);
      await error.setVolume(1.0);
      _successPlayer = success;
      _errorPlayer = error;
    } catch (e) {
      debugPrint('AudioService: Initialization error: $e');
      _initFuture = null;
    }
  }

  /// Plays the success chime.
  Future<void> playSuccess() async {
    try {
      await _ensureInitialized();
      final player = _successPlayer;
      if (player == null) return;
      debugPrint('AudioService: Playing success sound');
      if (player.state == PlayerState.playing) {
        await player.stop();
      }
      await player.seek(Duration.zero);
      await player.resume();
    } catch (e) {
      debugPrint('AudioService: Error playing success sound: $e');
    }
  }

  /// Plays the error/invalid chime.
  Future<void> playError() async {
    try {
      await _ensureInitialized();
      final player = _errorPlayer;
      if (player == null) return;
      debugPrint('AudioService: Playing error sound');
      if (player.state == PlayerState.playing) {
        await player.stop();
      }
      await player.seek(Duration.zero);
      await player.resume();
    } catch (e) {
      debugPrint('AudioService: Error playing error sound: $e');
    }
  }

  void dispose() {
    _successPlayer?.dispose();
    _errorPlayer?.dispose();
    _successPlayer = null;
    _errorPlayer = null;
    _initFuture = null;
  }
}
