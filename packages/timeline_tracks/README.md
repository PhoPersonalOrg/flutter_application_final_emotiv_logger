# timeline_tracks

Reusable Flutter timeline track plot library modeled after
[pyPhoTimeline](https://github.com/PhoPersonalOrg/pyPhoTimeline).

## Features

- `TrackDatasource` / `DetailRenderer` protocols
- Shared Unix-seconds `TimelineController` + `TimelineView` host
- **MOTION** stacked-lane tracks (group min/max normalize, downsample)
- **SPECTROGRAM** tracks (Hann STFT via `fftea`, dB heatmap)

## Usage

```dart
import 'package:timeline_tracks/timeline_tracks.dart';

final host = TimelineTrackHost();
host.addTrack(MotionTrackDatasource(series: motionSeries));
host.addTrack(SpectrogramTrackDatasource(series: eegSeries));

return TimelineView(host: host);
```

App-specific loaders (CSV, XDF, LSL, Riverpod) stay outside this package.
