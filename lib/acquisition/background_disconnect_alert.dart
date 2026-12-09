import 'dart:async';

import 'package:flutter/widgets.dart';

import '../domain/acquisition_state.dart';
import 'acquisition_session.dart';
import 'background_disconnect_notifications.dart';

/// Creates a one-shot [Timer]; injectable so unit tests can drive the clock.
typedef DisconnectAlertTimerFactory =
    Timer Function(Duration duration, void Function() callback);

/// Pure arm/fire/cancel policy for background headset-disconnect alerts.
///
/// Arms when acquisition is disconnected (`Reconnecting` / `Failed`) while the
/// app is backgrounded, fires once after [grace] if still disconnected, and
/// clears the episode when streaming/idle/stopping resumes.
class BackgroundDisconnectAlertController {
  BackgroundDisconnectAlertController({
    this.grace = const Duration(seconds: 3),
    required this.onFire,
    required this.onDismiss,
    DisconnectAlertTimerFactory? createTimer,
  }) : _createTimer = createTimer ?? ((d, cb) => Timer(d, cb));

  final Duration grace;
  final FutureOr<void> Function() onFire;
  final FutureOr<void> Function() onDismiss;
  final DisconnectAlertTimerFactory _createTimer;

  bool _isBackground = false;
  bool _notifiedThisEpisode = false;
  Timer? _timer;
  AcquisitionState _state = const AcquisitionIdle();

  /// True while a grace timer is pending.
  bool get isArmed => _timer != null;

  /// True after a notification was shown for the current disconnect episode.
  bool get notifiedThisEpisode => _notifiedThisEpisode;

  /// Whether [state] counts as a sustained headset disconnect for alerting.
  static bool isDisconnectedState(AcquisitionState state) =>
      state is AcquisitionReconnecting || state is AcquisitionFailed;

  /// Updates the background/foreground gate.
  ///
  /// Only `paused` / `hidden` / `detached` are treated as background; `inactive`
  /// stays foreground so system sheets do not arm the timer.
  void setBackground(bool background) {
    final wasBackground = _isBackground;
    _isBackground = background;
    if (!background) {
      _cancelTimer();
      // Dismiss only when leaving the background (resume), not on redundant
      // foreground updates, so connect-time Failed states stay quiet.
      if (wasBackground) {
        unawaited(Future.sync(onDismiss));
      }
      return;
    }
    if (!wasBackground) {
      _maybeArm();
    }
  }

  /// Forwards an [AppLifecycleState] into [setBackground].
  void onLifecycle(AppLifecycleState lifecycle) {
    final background = lifecycle == AppLifecycleState.paused ||
        lifecycle == AppLifecycleState.hidden ||
        lifecycle == AppLifecycleState.detached;
    setBackground(background);
  }

  /// Observes acquisition FSM transitions.
  void onAcquisitionState(AcquisitionState next) {
    _state = next;
    if (next is AcquisitionStreaming ||
        next is AcquisitionIdle ||
        next is AcquisitionStopping) {
      _cancelTimer();
      _notifiedThisEpisode = false;
      return;
    }
    if (isDisconnectedState(next)) {
      _maybeArm();
    }
  }

  void dispose() {
    _cancelTimer();
  }

  void _maybeArm() {
    if (!_isBackground) return;
    if (!isDisconnectedState(_state)) return;
    if (_notifiedThisEpisode) return;
    if (_timer != null) return;

    _timer = _createTimer(grace, _onGraceElapsed);
  }

  void _onGraceElapsed() {
    _timer = null;
    if (!_isBackground) return;
    if (!isDisconnectedState(_state)) return;
    if (_notifiedThisEpisode) return;
    _notifiedThisEpisode = true;
    unawaited(Future.sync(onFire));
  }

  void _cancelTimer() {
    _timer?.cancel();
    _timer = null;
  }
}

/// Lifecycle + acquisition wiring that shows a local notification via
/// [BackgroundDisconnectNotifications].
class BackgroundDisconnectAlert with WidgetsBindingObserver {
  BackgroundDisconnectAlert({
    BackgroundDisconnectNotifications? notifications,
    BackgroundDisconnectAlertController? controller,
    Duration grace = const Duration(seconds: 3),
  }) : _notifications =
            notifications ?? BackgroundDisconnectNotifications.instance {
    _controller = controller ??
        BackgroundDisconnectAlertController(
          grace: grace,
          onFire: _notifications.showDisconnected,
          onDismiss: _notifications.dismiss,
        );
  }

  final BackgroundDisconnectNotifications _notifications;
  late final BackgroundDisconnectAlertController _controller;
  StreamSubscription<AcquisitionState>? _stateSub;
  bool _observingLifecycle = false;

  BackgroundDisconnectAlertController get controller => _controller;

  /// Starts listening to [session] and app lifecycle.
  void start(AcquisitionSession session) {
    _controller.onAcquisitionState(session.state);
    _stateSub?.cancel();
    _stateSub = session.stateStream.listen(_controller.onAcquisitionState);
    if (!_observingLifecycle) {
      WidgetsBinding.instance.addObserver(this);
      _observingLifecycle = true;
      _controller.onLifecycle(WidgetsBinding.instance.lifecycleState ??
          AppLifecycleState.resumed);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _controller.onLifecycle(state);
  }

  void dispose() {
    _stateSub?.cancel();
    _stateSub = null;
    if (_observingLifecycle) {
      WidgetsBinding.instance.removeObserver(this);
      _observingLifecycle = false;
    }
    _controller.dispose();
  }
}
