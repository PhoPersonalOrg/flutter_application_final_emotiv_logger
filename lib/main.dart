import 'dart:async';
import 'dart:io';

import 'package:background_downloader/background_downloader.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'acquisition/background_disconnect_notifications.dart';
import 'app/desktop_tray.dart';
import 'app/root_shell.dart';
import 'app/save_directory_access.dart';
import 'app/settings.dart';
import 'sessions/dropbox_background_upload.dart';
import 'sessions/dropbox_sync.dart';
import 'sessions/session_recovery.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Required before runApp for TaskHandler ↔ UI communication on Android.
  if (Platform.isAndroid) {
    FlutterForegroundTask.initCommunicationPort();
  }
  if (isDesktopTrayPlatform) {
    await DesktopTrayController.instance.ensureInitialized();
  }
  await BackgroundDisconnectNotifications.instance.ensureInitialized();
  // Reconcile Dropbox (and other) background transfers completed while suspended.
  if (Platform.isIOS || Platform.isAndroid) {
    await FileDownloader().start(autoCleanDatabase: true);
    FileDownloader().configureNotificationForGroup(
      DropboxBackgroundUploader.group,
      running: const TaskNotification(
        'Uploading to Dropbox',
        '{displayName}',
      ),
      complete: const TaskNotification(
        'Dropbox upload complete',
        '{displayName}',
      ),
      error: const TaskNotification(
        'Dropbox upload failed',
        '{displayName}',
      ),
      progressBar: true,
    );
  }
  await DropboxSync.initIfConfigured();
  // Re-enter sandbox access for the picked save folder before recovery/UI.
  if (Platform.isMacOS) {
    try {
      final settings = await AppSettingsRepository().load();
      await SaveDirectoryAccess.ensureAccess(settings.saveDirectory);
    } catch (_) {}
  }
  // Salvage crash-interrupted CSV/XDF without blocking first frame.
  unawaited(() async {
    try {
      await SessionRecovery.recoverOnLaunch();
    } catch (_) {}
  }());
  runApp(const ProviderScope(child: EmotivAcquisitionApp()));
}

class EmotivAcquisitionApp extends StatelessWidget {
  const EmotivAcquisitionApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: appNavigatorKey,
      title: 'Emotiv Acquisition',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF6B3A2E)),
        useMaterial3: true,
      ),
      builder: kReleaseMode
          ? null
          : (context, child) => Banner(
                message: 'DEV',
                location: BannerLocation.topEnd,
                color: Colors.deepOrange,
                child: child!,
              ),
      home: const RootShell(),
    );
  }
}
