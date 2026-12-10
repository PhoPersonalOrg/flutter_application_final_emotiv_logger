import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../acquisition/acquisition_session.dart';
import '../acquisition/background_disconnect_alert.dart';
import '../domain/acquisition_state.dart';
import '../plot/live_eeg_ring_buffer.dart';
import '../plot/plot_isolation.dart';
import '../plot/plot_prep_pipeline.dart';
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
/// coalesced (<=20 Hz) viewport snapshots via [PlotPrepPipeline], and owns
/// follow-live / scrub state. See `lib/plot/plot_isolation.dart`.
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
  PlotPrepPipeline? _prep;
  Timer? _flushTimer;
  StreamSubscription<void>? _uiSub;
  StreamSubscription<AcquisitionState>? _stateSub;
  StreamSubscription<LiveEegPlotSnapshot>? _prepSub;
  bool _dirty = false;
  bool _followingLive = true;
  bool _plotsEnabled = true;
  int _appliedRevision = 0;
  int _lastPrepMicros = 0;
  LiveEegPlotSnapshot _latestSnap = LiveEegPlotSnapshot.empty;

  /// Absolute exclusive end index of the visible window when not following.
  int _frozenViewEndAbsolute = 0;

  @override
  LiveEegPlotUiState build() {
    _flushTimer?.cancel();
    _flushTimer = null;
    final priorUi = _uiSub;
    final priorState = _stateSub;
    final priorPrep = _prepSub;
    final priorPipeline = _prep;
    _uiSub = null;
    _stateSub = null;
    _prepSub = null;
    _prep = null;
    if (priorUi != null) unawaited(priorUi.cancel());
    if (priorState != null) unawaited(priorState.cancel());
    if (priorPrep != null) unawaited(priorPrep.cancel());
    if (priorPipeline != null) unawaited(priorPipeline.dispose());

    _ring = LiveEegRingBuffer();
    _followingLive = true;
    _frozenViewEndAbsolute = 0;
    _dirty = false;
    _appliedRevision = 0;
    _lastPrepMicros = 0;
    _latestSnap = LiveEegPlotSnapshot.empty;

    final settings = ref.watch(settingsProvider);
    _plotsEnabled = livePlotsEnabled(settings: settings);

    final prep = PlotPrepPipeline();
    _prep = prep;
    unawaited(prep.start());
    _prepSub = prep.results.listen(_onPrepResult);

    final session = ref.watch(acquisitionSessionProvider);

    void drainAvailable() {
      if (!_plotsEnabled) return;
      while (true) {
        final batch = session.hub.takeUiEeg(max: 64);
        if (batch.isEmpty) break;
        _ring.pushAll(batch);
        _scheduleFlush();
      }
    }

    if (_plotsEnabled) {
      drainAvailable();
      _uiSub = session.hub.uiAvailable.listen((_) => drainAvailable());
    } else {
      // Kill switch: do not subscribe — leave UI queue to drop-oldest alone.
      _uiSub = null;
    }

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
          _latestSnap = LiveEegPlotSnapshot.empty;
          _appliedRevision = 0;
          state = _buildUiStateFromSnap(_latestSnap);
        }
      }
    });

    ref.onDispose(() {
      _flushTimer?.cancel();
      _flushTimer = null;
      unawaited(_uiSub?.cancel() ?? Future<void>.value());
      unawaited(_stateSub?.cancel() ?? Future<void>.value());
      unawaited(_prepSub?.cancel() ?? Future<void>.value());
      unawaited(_prep?.dispose() ?? Future<void>.value());
      _uiSub = null;
      _stateSub = null;
      _prepSub = null;
      _prep = null;
    });

    return _buildUiStateFromSnap(_latestSnap);
  }

  void _onPrepResult(LiveEegPlotSnapshot snap) {
    if (snap.revision < _appliedRevision) return;
    _appliedRevision = snap.revision;
    _latestSnap = snap;
    _lastPrepMicros = snap.prepMicros;
    PlotPaintBudget.recordPrep(snap.prepMicros);
    state = _buildUiStateFromSnap(snap);
  }

  int get _currentLagSamples {
    if (_followingLive) return 0;
    final lag = _ring.totalPushed - _frozenViewEndAbsolute;
    return _ring.clampLagSamples(lag);
  }

  LiveEegPlotUiState _buildUiStateFromSnap(LiveEegPlotSnapshot snap) {
    final lag = _currentLagSamples;
    if (!_followingLive) {
      final clampedLag = lag;
      _frozenViewEndAbsolute = _ring.totalPushed - clampedLag;
      if (clampedLag == 0) {
        _followingLive = true;
      }
    }
    return LiveEegPlotUiState(
      snapshot: snap,
      followingLive: _followingLive,
      lagSamples: snap.lagSamples,
      historyLength: snap.historyLength > 0 ? snap.historyLength : _ring.length,
      viewWindowSamples: snap.viewWindowSamples > 0
          ? snap.viewWindowSamples
          : _ring.viewWindowSamples,
      maxLagSamples: _ring.maxLagSamples,
      plotsEnabled: _plotsEnabled,
      lastPrepMicros: _lastPrepMicros,
    );
  }

  void _emitNow() {
    _dirty = false;
    if (!_plotsEnabled) {
      state = _buildUiStateFromSnap(LiveEegPlotSnapshot.empty).copyWithPlots(
        plotsEnabled: false,
      );
      return;
    }
    final lag = _followingLive ? 0 : _currentLagSamples;
    if (!_followingLive) {
      _frozenViewEndAbsolute = _ring.totalPushed - lag;
      if (lag == 0) _followingLive = true;
    }
    final job = _ring.buildPrepJob(lagSamples: _followingLive ? 0 : lag);
    _prep?.submit(job);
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
    if (!_plotsEnabled) return;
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
    if (!_plotsEnabled) return;
    if (deltaSamples == 0 || _ring.length == 0) return;

    final currentEnd =
        _followingLive ? _ring.totalPushed : _frozenViewEndAbsolute;
    final viewWin = _ring.viewWindowSamples < _ring.length
        ? _ring.viewWindowSamples
        : _ring.length;
    final minEnd = _ring.oldestAbsoluteIndex + viewWin;
    final maxEnd = _ring.totalPushed;
    final nextEnd = (currentEnd + deltaSamples).clamp(minEnd, maxEnd);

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
    if (!_plotsEnabled) return;
    _followingLive = true;
    _frozenViewEndAbsolute = _ring.totalPushed;
    _emitNow();
  }
}

extension on LiveEegPlotUiState {
  LiveEegPlotUiState copyWithPlots({bool? plotsEnabled}) {
    return LiveEegPlotUiState(
      snapshot: snapshot,
      followingLive: followingLive,
      lagSamples: lagSamples,
      historyLength: historyLength,
      viewWindowSamples: viewWindowSamples,
      maxLagSamples: maxLagSamples,
      plotsEnabled: plotsEnabled ?? this.plotsEnabled,
      lastPrepMicros: lastPrepMicros,
    );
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
        (async) => async.value?.activeCsvSessionPath,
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
