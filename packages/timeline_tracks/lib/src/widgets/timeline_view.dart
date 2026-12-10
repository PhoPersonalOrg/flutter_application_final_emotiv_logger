import 'package:flutter/material.dart';

import '../core/timeline_controller.dart';
import '../core/timeline_track_host.dart';
import 'overview_interval_strip.dart';
import 'track_pane.dart';

/// Stacked multi-track timeline host widget.
///
/// Mirrors pyPhoTimeline `SimpleTimelineWidget` at a Flutter-native level:
/// shared [TimelineController] X axis, vertical track panes, optional overview.
class TimelineView extends StatelessWidget {
  const TimelineView({
    super.key,
    required this.host,
    this.showOverview = true,
    this.backgroundColor = const Color(0xFF0A0D12),
  });

  final TimelineTrackHost host;
  final bool showOverview;
  final Color backgroundColor;

  TimelineController get controller => host.controller;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([host, controller]),
      builder: (context, _) {
        final intervals = [
          for (final t in host.tracks) ...t.datasource.overviewIntervals(),
        ];
        return ColoredBox(
          color: backgroundColor,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (showOverview)
                OverviewIntervalStrip(
                  controller: controller,
                  intervals: intervals,
                ),
              Expanded(
                child: ListView(
                  children: [
                    for (final handle in host.tracks)
                      TrackPane(
                        key: ValueKey(handle.id),
                        handle: handle,
                        controller: controller,
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
