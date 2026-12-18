import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../acquisition/acquisition_feature_flags.dart';
import '../sessions/background_transfer.dart';
import 'background_transfer_banner.dart';
import 'desktop_tray.dart';
import 'home_page.dart';
import 'pholog_page.dart';
import 'providers.dart';
import 'sessions_page.dart';

/// Bottom-nav shell: Record (acquisition) | Log (notes and events) | Sessions.
class RootShell extends ConsumerStatefulWidget {
  const RootShell({super.key});

  @override
  ConsumerState<RootShell> createState() => _RootShellState();
}

class _RootShellState extends ConsumerState<RootShell> {
  int _index = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (AcquisitionFeatureFlags.backgroundDisconnectAlert) {
        ref.read(backgroundDisconnectAlertProvider);
      }
      if (isDesktopTrayPlatform) {
        DesktopTrayController.instance
            .attachSession(ref.read(acquisitionSessionProvider));
      }
    });
  }

  void _select(int i) {
    setState(() => _index = i);
    if (i == 2) {
      ref.read(sessionListProvider.notifier).refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (AcquisitionFeatureFlags.backgroundDisconnectAlert) {
      ref.watch(backgroundDisconnectAlertProvider);
    }
    if (isDesktopTrayPlatform) {
      ref.listen(acquisitionStateProvider, (prev, next) {
        next.whenData(
          DesktopTrayController.instance.syncFromAcquisitionState,
        );
      });
    }

    final transferState = ref.watch(backgroundTransferProvider);
    ref.listen<BackgroundTransferState>(backgroundTransferProvider,
        (prev, next) {
      final report = next.lastReport;
      if (report != null && !identical(prev?.lastReport, report) && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(report.summaryLine())),
        );
      }
    });

    return Scaffold(
      body: Column(
        children: [
          if (transferState.hasVisibleBanner)
            SafeArea(
              bottom: false,
              child: BackgroundTransferBanner(state: transferState),
            ),
          Expanded(
            child: IndexedStack(
              index: _index,
              children: const [
                HomePage(),
                PhoLogPage(),
                SessionsPage(),
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: _select,
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.bluetooth_searching_outlined),
            selectedIcon: Icon(Icons.bluetooth_searching),
            label: 'Record',
          ),
          NavigationDestination(
            icon: Icon(Icons.edit_note_outlined),
            selectedIcon: Icon(Icons.edit_note),
            label: 'Log',
          ),
          NavigationDestination(
            icon: Icon(Icons.folder_outlined),
            selectedIcon: Icon(Icons.folder),
            label: 'Sessions',
          ),
        ],
      ),
    );
  }
}
