import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../acquisition/acquisition_session.dart';
import '../acquisition/background_disconnect_alert.dart';
import '../domain/acquisition_state.dart';
import '../plot/live_eeg_ring_buffer.dart';
import '../sessions/background_transfer.dart';
import '../sessions/bookmark_store.dart';
import '../sessions/dropbox_sync.dart';
import '../sessions/server_bookmark.dart';
import '../sessions/session_library.dart';
import 'build_info.dart';
import 'settings.dart';

/// Starts the background disconnect alert coordinator for the acquisition session.
final backgroundDisconnectAlertProvider =
    Provider<BackgroundDisconnectAlert>((ref) {
  final alert = BackgroundDisconnectAlert();
  alert.start(ref.watch(acquisitionSessionProvider));
  ref.onDispose(alert.dispose);
  return alert;
});

final buildInfoProvider = FutureProvider<BuildInfo>((ref) => loadBuildInfo());

final settingsRepositoryProvider = Provider<AppSettingsRepository>((ref) {
  return AppSettingsRepository();
});

final settingsProvider =
    NotifierProvider<SettingsNotifier, AppSettings>(SettingsNotifier.new);

class SettingsNotifier extends Notifier<AppSettings> {
  @override
  AppSettings build() {
    Future.microtask(_load);
    return const AppSettings();
  }

  Future<void> _load() async {
    state = await ref.read(settingsRepositoryProvider).load();
  }

  Future<void> save(AppSettings next) async {
    state = next;
    await ref.read(settingsRepositoryProvider).save(next);
  }

  /// Apply settings already persisted elsewhere (e.g. preferred device).
  void applyLocal(AppSettings next) {
    state = next;
  }
}

final dropboxSyncProvider = Provider<DropboxSync>((ref) {
  return DropboxSync();
});

final dropboxLinkedProvider = FutureProvider<bool>((ref) async {
  return ref.watch(dropboxSyncProvider).isLinked();
});

final acquisitionSessionProvider = Provider<AcquisitionSession>((ref) {
  final bookmarks = ref.read(bookmarkRepositoryProvider);
  final session = AcquisitionSession(
    initialSettings: ref.read(settingsProvider),
    dropboxSync: ref.read(dropboxSyncProvider),
    loadBookmarks: bookmarks.load,
    readPassword: bookmarks.readPassword,
    persistSettings: (settings) async {
      await ref.read(settingsRepositoryProvider).save(settings);
      ref.read(settingsProvider.notifier).applyLocal(settings);
    },
  );
  ref.listen<AppSettings>(settingsProvider, (prev, next) {
    unawaited(session.updateSettings(next));
  });
  ref.onDispose(() {
    unawaited(session.dispose());
  });
  return session;
});

final acquisitionStateProvider = StreamProvider<AcquisitionState>((ref) {
  final session = ref.watch(acquisitionSessionProvider);
  // Seed with current state so UI is not stuck loading forever.
  return Stream<AcquisitionState>.multi((controller) {
    controller.add(session.state);
    final sub = session.stateStream.listen(
      controller.add,
      onError: controller.addError,
      onDone: controller.close,
    );
    controller.onCancel = sub.cancel;
  });
});

/// Live EEG/CQ plot controller: drains SampleHub into a history ring, emits
/// coalesced (<=20 Hz) viewport snapshots, and owns follow-live / scrub state.
final liveEegPlotProvider =
    NotifierProvider<LiveEegPlotNotifier, LiveEegPlotUiState>(
  LiveEegPlotNotifier.new,
);

/// Latest painted plot snapshot (always available; starts empty).
final liveEegPlotSnapshotProvider = Provider<LiveEegPlotSnapshot>((ref) {
  return ref.watch(liveEegPlotProvider).snapshot;
});

class LiveEegPlotNotifier extends Notifier<LiveEegPlotUiState> {
  static const _frameInterval = Duration(milliseconds: 50); // 20 Hz max

  late final LiveEegRingBuffer _ring;
  Timer? _flushTimer;
  StreamSubscription<void>? _uiSub;
  StreamSubscription<AcquisitionState>? _stateSub;
  bool _dirty = false;
  bool _followingLive = true;

  /// Absolute exclusive end index of the visible window when not following.
  int _frozenViewEndAbsolute = 0;

  @override
  LiveEegPlotUiState build() {
    // Cancel prior listeners if Riverpod rebuilds this notifier.
    _flushTimer?.cancel();
    _flushTimer = null;
    final priorUi = _uiSub;
    final priorState = _stateSub;
    _uiSub = null;
    _stateSub = null;
    if (priorUi != null) unawaited(priorUi.cancel());
    if (priorState != null) unawaited(priorState.cancel());

    _ring = LiveEegRingBuffer();
    _followingLive = true;
    _frozenViewEndAbsolute = 0;
    _dirty = false;

    final session = ref.watch(acquisitionSessionProvider);

    void drainAvailable() {
      while (true) {
        final batch = session.hub.takeUiEeg(max: 64);
        if (batch.isEmpty) break;
        _ring.pushAll(batch);
        _scheduleFlush();
      }
    }

    drainAvailable();

    _uiSub = session.hub.uiAvailable.listen((_) => drainAvailable());
    _stateSub = session.stateStream.listen((acqState) {
      if (acqState is AcquisitionIdle ||
          acqState is AcquisitionScanning ||
          acqState is AcquisitionConnecting) {
        if (_ring.length > 0 || _ring.cqHistoryLength > 0) {
          _ring.clear();
          _followingLive = true;
          _frozenViewEndAbsolute = 0;
          _flushTimer?.cancel();
          _flushTimer = null;
          _dirty = false;
          state = _buildUiState();
        }
      }
    });

    ref.onDispose(() {
      _flushTimer?.cancel();
      _flushTimer = null;
      unawaited(_uiSub?.cancel() ?? Future<void>.value());
      unawaited(_stateSub?.cancel() ?? Future<void>.value());
      _uiSub = null;
      _stateSub = null;
    });

    return _buildUiState();
  }

  int get _currentLagSamples {
    if (_followingLive) return 0;
    final lag = _ring.totalPushed - _frozenViewEndAbsolute;
    return _ring.clampLagSamples(lag);
  }

  LiveEegPlotUiState _buildUiState() {
    final lag = _currentLagSamples;
    if (!_followingLive) {
      // Keep frozen end clamped as the ring overwrites oldest samples.
      final clampedLag = lag;
      _frozenViewEndAbsolute = _ring.totalPushed - clampedLag;
      if (clampedLag == 0) {
        _followingLive = true;
      }
    }
    final snap = _ring.snapshot(lagSamples: _followingLive ? 0 : lag);
    return LiveEegPlotUiState(
      snapshot: snap,
      followingLive: _followingLive,
      lagSamples: snap.lagSamples,
      historyLength: snap.historyLength,
      viewWindowSamples: snap.viewWindowSamples,
      maxLagSamples: _ring.maxLagSamples,
    );
  }

  void _emitNow() {
    _dirty = false;
    state = _buildUiState();
  }

  void _scheduleFlush() {
    _dirty = true;
    if (_flushTimer != null && _flushTimer!.isActive) return;
    _flushTimer = Timer(_frameInterval, () {
      _flushTimer = null;
      if (_dirty) {
        _emitNow();
      }
    });
  }

  /// Horizontal drag: positive [dx] (finger right) reveals older samples.
  void panByPixels({required double dx, required double plotWidth}) {
    if (plotWidth <= 0 || _ring.length <= 1) return;
    final viewWin = _ring.viewWindowSamples < _ring.length
        ? _ring.viewWindowSamples
        : _ring.length;
    final deltaSamples = (-dx / plotWidth * viewWin).round();
    if (deltaSamples == 0) return;
    panBySamples(deltaSamples);
  }

  /// Move the view-end by [deltaSamples] (negative = older / scrub back).
  void panBySamples(int deltaSamples) {
    if (deltaSamples == 0 || _ring.length == 0) return;

    final currentEnd = _followingLive
        ? _ring.totalPushed
        : _frozenViewEndAbsolute;
    final viewWin = _ring.viewWindowSamples < _ring.length
        ? _ring.viewWindowSamples
        : _ring.length;
    final minEnd = _ring.oldestAbsoluteIndex + viewWin;
    final maxEnd = _ring.totalPushed;
    var nextEnd = (currentEnd + deltaSamples).clamp(minEnd, maxEnd);

    if (nextEnd >= maxEnd) {
      syncToLive();
      return;
    }

    _followingLive = false;
    _frozenViewEndAbsolute = nextEnd;
    _emitNow();
  }

  /// Re-sync the viewport to the newest samples and resume live follow.
  void syncToLive() {
    _followingLive = true;
    _frozenViewEndAbsolute = _ring.totalPushed;
    _emitNow();
  }
}

/// Emits the latest sample wallClock when fresh EEG data reaches the UI plot path.
final uiEegActivityProvider = Provider<DateTime?>((ref) {
  return ref.watch(liveEegPlotSnapshotProvider).lastWallClock;
});

final bookmarkRepositoryProvider = Provider<BookmarkStore>((ref) {
  return BookmarkStore();
});

final bookmarkStoreProvider =
    AsyncNotifierProvider<BookmarkStoreNotifier, BookmarkStoreState>(
  BookmarkStoreNotifier.new,
);

class BookmarkStoreNotifier extends AsyncNotifier<BookmarkStoreState> {
  @override
  Future<BookmarkStoreState> build() {
    return ref.read(bookmarkRepositoryProvider).load();
  }

  Future<void> upsert(ServerBookmark bookmark, {String? password}) async {
    final store = ref.read(bookmarkRepositoryProvider);
    final current = state.value ?? await store.load();
    await store.upsert(bookmark, password: password, current: current);
    state = AsyncData(await store.load());
  }

  Future<void> delete(String id) async {
    final store = ref.read(bookmarkRepositoryProvider);
    final current = state.value ?? await store.load();
    state = AsyncData(await store.delete(id, current: current));
  }

  Future<void> setLastUsed(String id) async {
    final store = ref.read(bookmarkRepositoryProvider);
    final current = state.value ?? await store.load();
    await store.setLastUsed(id, current);
    state = AsyncData(await store.load());
  }

  Future<String?> readPassword(String bookmarkId) {
    return ref.read(bookmarkRepositoryProvider).readPassword(bookmarkId);
  }
}

final sessionListProvider =
    AsyncNotifierProvider<SessionListNotifier, List<SessionRecord>>(
  SessionListNotifier.new,
);

class SessionListNotifier extends AsyncNotifier<List<SessionRecord>> {
  @override
  Future<List<SessionRecord>> build() async {
    final settings = ref.watch(settingsProvider);
    // Only rebuild when the active CSV path changes (start/stop), not on every
    // streaming health tick (~128 Hz packet counters).
    final activePath = ref.watch(
      acquisitionStateProvider.select(
        (async) => async.valueOrNull?.activeCsvSessionPath,
      ),
    );
    return SessionLibrary.listSessions(
      saveDirectory: settings.saveDirectory,
      // Only mark active while CSV is open / flushing — not after Idle Stop.
      activeSessionPath: activePath,
    );
  }

  Future<void> refresh() async {
    ref.invalidateSelf();
    await future;
  }
}

final backgroundTransferProvider =
    NotifierProvider<BackgroundTransferNotifier, BackgroundTransferState>(
  BackgroundTransferNotifier.new,
);
