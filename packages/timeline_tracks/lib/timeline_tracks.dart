/// Reusable Flutter timeline track plot library (pyPhoTimeline-inspired).
library;

export 'src/axis/datetime_axis.dart';

export 'src/core/detail_renderer.dart';
export 'src/core/plot_insets.dart';
export 'src/core/timeline_controller.dart';
export 'src/core/timeline_track_host.dart';
export 'src/core/track_datasource.dart';
export 'src/core/track_interval.dart';

export 'src/eeg/eeg_track_config.dart';
export 'src/eeg/eeg_track_datasource.dart';
export 'src/eeg/eeg_track_painter.dart';

export 'src/motion/motion_normalize.dart';
export 'src/motion/motion_series.dart';
export 'src/motion/motion_track_config.dart';
export 'src/motion/motion_track_datasource.dart';
export 'src/motion/motion_track_painter.dart';

export 'src/series/series_painters.dart';

export 'src/quality/quality_track_datasource.dart';
export 'src/quality/quality_track_painter.dart';

export 'src/spectrogram/spectrogram_live.dart';
export 'src/spectrogram/spectrogram_result.dart';
export 'src/spectrogram/spectrogram_track_config.dart';
export 'src/spectrogram/spectrogram_track_datasource.dart';
export 'src/spectrogram/spectrogram_track_painter.dart';
export 'src/spectrogram/stft.dart';

export 'src/util/downsample.dart';

export 'src/widgets/datetime_axis_bar.dart';
export 'src/widgets/overview_interval_strip.dart';
export 'src/widgets/timeline_view.dart';
export 'src/widgets/track_pane.dart';
