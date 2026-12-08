import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:file_picker/file_picker.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:path_provider/path_provider.dart';

import 'app/save_directory_access.dart';

class DirectoryHelper {
  /// Request storage permissions with better Android version handling
  static Future<bool> requestStoragePermission() async {
	if (Platform.isAndroid) {
	  try {
		// Check Android version
		final androidInfo = await DeviceInfoPlugin().androidInfo;
		final sdkInt = androidInfo.version.sdkInt;
		
		if (sdkInt >= 30) {
		  // Android 11+ (API 30+) - Need MANAGE_EXTERNAL_STORAGE
		  var status = await Permission.manageExternalStorage.status;
		  if (!status.isGranted) {
			status = await Permission.manageExternalStorage.request();
			if (!status.isGranted) {
			  // For Android 11+, we might need to open settings
			  await openAppSettings();
			  return false;
			}
		  }
		  return true;
		} else {
		  // Android 10 and below - Use regular storage permission
		  final permissions = await [
			Permission.storage,
		  ].request();
		  
		  return permissions.values.every((status) => 
			status.isGranted || status.isLimited);
		}
	  } catch (e) {
		debugPrint("Error requesting storage permission: $e");
		return false;
	  }
	}
	return true; // iOS doesn't need explicit permission for file picker
  }
  
  /// Check current permission status
  static Future<bool> hasStoragePermission() async {
	if (Platform.isAndroid) {
	  try {
		final androidInfo = await DeviceInfoPlugin().androidInfo;
		final sdkInt = androidInfo.version.sdkInt;
		
		if (sdkInt >= 30) {
		  return await Permission.manageExternalStorage.isGranted;
		} else {
		  return await Permission.storage.isGranted;
		}
	  } catch (e) {
		debugPrint("Error checking storage permission: $e");
		return false;
	  }
	}
	return true;
  }
  
  /// Let user select a directory. Always null on iOS (Documents-only).
  static Future<String?> selectDirectory() async {
	if (Platform.isIOS) return null;
	try {
	  // Path-based CSV writers need a filesystem path; keep getDirectoryPath
	  // until saveDirectory can consume SAF content:// URIs from pickDirectory().
	  // ignore: deprecated_member_use
	  final String? selectedDirectory = await FilePicker.getDirectoryPath();
	  // Mint the sandbox bookmark immediately while the open-panel grant holds.
	  if (selectedDirectory != null && Platform.isMacOS) {
		await SaveDirectoryAccess.persistPickedDirectory(selectedDirectory);
	  }
	  return selectedDirectory;
	} catch (e) {
	  debugPrint("Error selecting directory: $e");
	  return null;
	}
  }
  
  /// Get common external directories
  static Future<List<String>> getCommonDirectories() async {
	final List<String> directories = [];
	
	if (Platform.isAndroid) {
	  // Add common Android directories
	  directories.addAll([
		'/storage/emulated/0/Download',
		'/storage/emulated/0/Documents',
		'/storage/emulated/0/Music',
	  ]);
	} else if (Platform.isIOS) {
	  // iOS directories are more restricted
	  final documentsDir = await getApplicationDocumentsDirectory();
	  directories.add(documentsDir.path);
	}
	
	return directories;
  }
  
  /// Debug method to check permissions
  static Future<void> debugPermissions() async {
	debugPrint("=== Permission Debug Info ===");
	
	if (Platform.isAndroid) {
	  try {
		final androidInfo = await DeviceInfoPlugin().androidInfo;
		debugPrint("Android SDK: ${androidInfo.version.sdkInt}");
		
		final permissions = [
		  Permission.storage,
		  Permission.manageExternalStorage,
		];
		
		for (final permission in permissions) {
		  final status = await permission.status;
		  debugPrint("${permission.toString()}: ${status.toString()}");
		}
	  } catch (e) {
		debugPrint("Error in debug permissions: $e");
	  }
	}
	
	debugPrint("=== End Debug Info ===");
  }
}
