import 'dart:async';
import 'dart:io';

import 'package:just_audio/just_audio.dart';

/// Plays recorded readings. An interface so tests can run without audio.
abstract class ReadingPlayer {
  /// Called when a reading ends or when something outside the app, such as a
  /// phone call, pauses or resumes it.
  set onFinished(void Function() callback);
  set onPlayingChanged(void Function(bool playing) callback);

  Future<void> open(File file, {required double speed});
  void play();
  Future<void> pause();
  Future<void> stop();
  Future<void> setSpeed(double speed);
  Future<void> dispose();
}

class JustAudioReadingPlayer implements ReadingPlayer {
  JustAudioReadingPlayer() {
    _subscription = _player.playerStateStream.listen((state) {
      if (state.processingState == ProcessingState.completed) {
        _onFinished?.call();
      } else if (state.processingState == ProcessingState.ready) {
        _onPlayingChanged?.call(state.playing);
      }
    }, onError: (Object _) => _onFinished?.call());
  }

  final AudioPlayer _player = AudioPlayer();
  late final StreamSubscription<PlayerState> _subscription;
  void Function()? _onFinished;
  void Function(bool)? _onPlayingChanged;

  @override
  set onFinished(void Function() callback) => _onFinished = callback;

  @override
  set onPlayingChanged(void Function(bool) callback) => _onPlayingChanged = callback;

  @override
  Future<void> open(File file, {required double speed}) async {
    await _player.setFilePath(file.path);
    await _player.setSpeed(speed);
  }

  // The future of AudioPlayer.play only completes when playback ends.
  @override
  void play() => unawaited(_player.play());

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> stop() => _player.stop();

  @override
  Future<void> setSpeed(double speed) => _player.setSpeed(speed);

  @override
  Future<void> dispose() async {
    await _subscription.cancel();
    await _player.dispose();
  }
}
