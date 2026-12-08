import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'home_page.dart';
import 'macos_menu_bar.dart';
import 'providers.dart';
import 'sessions_page.dart';

/// Bottom-nav shell: Record (acquisition) | Sessions (library + transfer).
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
    // Ensure the disconnect-alert coordinator is alive for the app lifetime.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(backgroundDisconnectAlertProvider);
      if (Platform.isMacOS) {
        MacosMenuBarController.instance
            .attachSession(ref.read(acquisitionSessionProvider));
      }
    });
  }

  void _select(int i) {
    setState(() => _index = i);
    if (i == 1) {
      ref.read(sessionListProvider.notifier).refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    // Keep the provider watched so it is not disposed while the shell lives.
    ref.watch(backgroundDisconnectAlertProvider);
    if (Platform.isMacOS) {
      ref.listen(acquisitionStateProvider, (prev, next) {
        next.whenData(
          MacosMenuBarController.instance.syncFromAcquisitionState,
        );
      });
    }
    return Scaffold(
      body: IndexedStack(
        index: _index,
        children: const [
          HomePage(),
          SessionsPage(),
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
            icon: Icon(Icons.folder_outlined),
            selectedIcon: Icon(Icons.folder),
            label: 'Sessions',
          ),
        ],
      ),
    );
  }
}
