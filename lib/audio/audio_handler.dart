import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';

/// The bridge between the single shared [AudioPlayer] and Android's media
/// session / notification (audio_service).
///
/// Why this exists instead of `just_audio_background`: that package hard-wires
/// the headset / Bluetooth *next* and *previous* keys to "next / previous
/// file", and offers no way to change the notification buttons. Here they are
/// rewind / fast-forward by the lengths from Settings > Playback, and the
/// notification is a regular media-style one (rewind, play/pause, forward).
///
/// The handler is created in `main()` before the first frame, so it exists even
/// when Android starts the app headless for a media button. [PlayerController]
/// plugs its own behaviour in through the hooks below as soon as it is built.
class LoreAudioHandler extends BaseAudioHandler with SeekHandler {
  LoreAudioHandler(this.player, {this.fallbackForward = 30, this.fallbackBack = 30}) {
    _subs.addAll([
      player.playbackEventStream.listen((_) => _broadcast()),
      player.playingStream.listen((_) => _broadcast()),
      player.speedStream.listen((_) => _broadcast()),
      player.sequenceStateStream.listen((s) {
        final tag = s?.currentSource?.tag;
        // Duration probing loads throw-away sources tagged `probe:`; they must
        // never reach the notification.
        final item = tag is MediaItem && !tag.id.startsWith('probe:') ? tag : null;
        if (_item != item) mediaItem.add(item);
        _broadcast();
      }),
    ]);
  }

  final AudioPlayer player;

  /// Skip lengths (seconds) used only until [PlayerController] has registered
  /// its hooks (a headless start). Afterwards the live Settings values apply.
  final int fallbackForward, fallbackBack;

  /// Set by [PlayerController]; they carry the app's own behaviour (auto-rewind
  /// after a break, skipping across track boundaries, the Settings lengths).
  Future<void> Function()? onPlay, onSkipForward, onSkipBack;

  final _subs = <StreamSubscription>[];

  final _ready = Completer<void>();

  /// Called once startup has loaded the last audiobook (or found none).
  void markReady() {
    if (!_ready.isCompleted) _ready.complete();
  }

  /// A widget or headset button can start the app cold: hold the command until
  /// there is something to play.
  Future<void> _loaded() async {
    if (_item == null) await _ready.future.timeout(const Duration(seconds: 15), onTimeout: () {});
  }

  // `mediaItem` is unseeded: reading `.value` before the first item throws.
  MediaItem? get _item => mediaItem.hasValue ? mediaItem.value : null;

  // ------------------------------------------------------------- transport
  @override
  Future<void> play() async {
    await _loaded();
    final hook = onPlay;
    if (hook != null) return hook();
    // Not awaited on purpose: just_audio's play() completes only when playback
    // stops again, which would block the media-button handling.
    unawaited(player.play());
  }

  @override
  Future<void> pause() => player.pause();

  @override
  Future<void> stop() async {
    await player.pause();
    await super.stop(); // idle state removes the notification
  }

  @override
  Future<void> seek(Duration position) => player.seek(position);

  // Headset / Bluetooth / lock-screen "next" and "previous" are the book's
  // forward and rewind. fastForward / rewind (the notification buttons and the
  // dedicated keys some headsets have) do the same.
  @override
  Future<void> skipToNext() => fastForward();

  @override
  Future<void> skipToPrevious() => rewind();

  @override
  Future<void> fastForward() async {
    await _loaded();
    final hook = onSkipForward;
    return hook != null ? hook() : _seekBy(fallbackForward);
  }

  @override
  Future<void> rewind() async {
    await _loaded();
    final hook = onSkipBack;
    return hook != null ? hook() : _seekBy(-fallbackBack);
  }

  Future<void> _seekBy(int seconds) {
    var target = player.position + Duration(seconds: seconds);
    if (target < Duration.zero) target = Duration.zero;
    return player.seek(target);
  }

  // ------------------------------------------------------------ media state
  void _broadcast() {
    final state = player.processingState;
    // Like a finished book: not "playing" any more, even though just_audio
    // keeps its playing flag set until the next pause.
    final playing = player.playing && state != ProcessingState.idle && state != ProcessingState.completed;
    // No media item (nothing loaded, or only a duration probe): report idle so
    // Android shows no notification at all.
    final hasItem = _item != null;
    playbackState.add(PlaybackState(
      controls: [
        MediaControl.rewind,
        if (playing) MediaControl.pause else MediaControl.play,
        MediaControl.fastForward,
      ],
      // Android 13+ builds the lock-screen / quick-settings buttons from these
      // actions: previous / next slots call skipToPrevious / skipToNext above.
      systemActions: const {
        MediaAction.seek,
        MediaAction.rewind,
        MediaAction.fastForward,
        MediaAction.skipToPrevious,
        MediaAction.skipToNext,
      },
      androidCompactActionIndices: const [0, 1, 2],
      processingState: !hasItem
          ? AudioProcessingState.idle
          : const {
              ProcessingState.idle: AudioProcessingState.idle,
              ProcessingState.loading: AudioProcessingState.loading,
              ProcessingState.buffering: AudioProcessingState.buffering,
              ProcessingState.ready: AudioProcessingState.ready,
              ProcessingState.completed: AudioProcessingState.completed,
            }[state]!,
      playing: playing,
      updatePosition: player.position,
      bufferedPosition: player.bufferedPosition,
      speed: player.speed,
      queueIndex: player.currentIndex,
    ));
  }
}

/// Overridden in `main()` with the handler returned by `AudioService.init`.
final audioHandlerProvider = Provider<LoreAudioHandler>((ref) => throw UnimplementedError('audioHandlerProvider is overridden in main()'));
