import 'dart:ui';

import 'package:flutter/foundation.dart';

import 'timeline_controller.dart';
import 'track_datasource.dart';

/// Handle returned from [TimelineTrackHost.addTrack].
class TrackHandle {
  TrackHandle({
    required this.id,
    required this.datasource,
    this.syncGroup = 'primary',
    this.height = 120,
    this.collapsed = false,
    this.color = const Color(0xFF546E7A),
  });

  final String id;
  final TrackDatasource datasource;
  final String syncGroup;
  double height;
  bool collapsed;
  Color color;
}

/// Registers tracks against a shared [TimelineController].
///
/// Conceptual match for pyPhoTimeline `TrackRenderingMixin` /
/// `SimpleTimelineWidget.add_tracks_from_datasources`.
class TimelineTrackHost extends ChangeNotifier {
  TimelineTrackHost({TimelineController? controller})
      : controller = controller ?? TimelineController();

  final TimelineController controller;
  final List<TrackHandle> _tracks = <TrackHandle>[];

  List<TrackHandle> get tracks => List.unmodifiable(_tracks);

  TrackHandle addTrack(TrackDatasource datasource, {String syncGroup = 'primary', double height = 120, bool adoptViewport = true, bool collapsed = false, Color color = const Color(0xFF546E7A)}) {
    final handle = TrackHandle(
      id: datasource.id,
      datasource: datasource,
      syncGroup: syncGroup,
      height: height,
      collapsed: collapsed,
      color: color,
    );
    _tracks.add(handle);
    final range = datasource.totalRange;
    final ds = controller.dataStart;
    final de = controller.dataEnd;
    controller.dataStart =
        ds == null ? range.$1 : (ds < range.$1 ? ds : range.$1);
    controller.dataEnd = de == null ? range.$2 : (de > range.$2 ? de : range.$2);
    if (adoptViewport && _tracks.length == 1) {
      controller.setViewport(range.$1, range.$2, notify: false);
    }
    notifyListeners();
    return handle;
  }

  void removeTrack(String id) {
    _tracks.removeWhere((t) => t.id == id);
    notifyListeners();
  }

  void clearTracks() {
    _tracks.clear();
    notifyListeners();
  }
}
