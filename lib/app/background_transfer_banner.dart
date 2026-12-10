import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../sessions/background_transfer.dart';
import 'providers.dart';

/// Progress / completion card for non-blocking session transfers.
///
/// Shown from [RootShell] so it stays visible across Record ↔ Sessions tabs.
class BackgroundTransferBanner extends ConsumerWidget {
  const BackgroundTransferBanner({super.key, required this.state});

  final BackgroundTransferState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notifier = ref.read(backgroundTransferProvider.notifier);
    if (state.isRunning) {
      final p = state.progress;
      final queuedSuffix =
          state.queuedJobs > 0 ? ' (+${state.queuedJobs} queued)' : '';
      final detail = p == null
          ? 'Connecting…'
          : (p.error != null
              ? 'Error on ${p.fileName.isEmpty ? p.sessionFolder : "${p.sessionFolder}/${p.fileName}"} — continuing…'
              : (p.fileName.isEmpty
                  ? '${p.sessionFolder} · finishing…'
                  : p.skipped
                      ? '${p.sessionFolder}/${p.fileName} skipped (${p.fileIndex}/${p.fileCount})'
                      : '${p.sessionFolder}/${p.fileName} (${p.fileIndex}/${p.fileCount})'));

      return Card(
        margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Uploading to ${state.activeDestination ?? "server"}$queuedSuffix',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                  TextButton(
                    onPressed: notifier.cancelActive,
                    child: const Text('Cancel'),
                  ),
                ],
              ),
              Text(
                detail,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 6),
              LinearProgressIndicator(
                value: (p != null && p.bytesTotal > 0) ? p.fraction : null,
              ),
            ],
          ),
        ),
      );
    }

    final report = state.lastReport;
    if (report == null) return const SizedBox.shrink();

    final hasIssues = report.hasFailures || report.cancelled;
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      color: hasIssues ? Colors.orange.shade50 : null,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 8, 6, 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Icon(
                hasIssues
                    ? Icons.warning_amber_rounded
                    : Icons.check_circle_outline,
                size: 20,
                color: hasIssues
                    ? Colors.orange.shade900
                    : Colors.green.shade700,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    report.summaryLine(),
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                  if (report.failures.length > 1)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        report.failures
                            .skip(1)
                            .take(2)
                            .map((f) => f.label)
                            .join('\n'),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Dismiss',
              onPressed: notifier.dismissReport,
              icon: const Icon(Icons.close, size: 18),
            ),
          ],
        ),
      ),
    );
  }
}
