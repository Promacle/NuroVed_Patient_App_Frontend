import 'dart:async';
import 'package:flutter/material.dart';

import 'app/app.dart';
import 'core/localization/locale_controller.dart';
import 'core/services/intelligence/ocr_temporary_file_scavenger.dart';
import 'core/services/notifications/notification_service.dart';
import 'core/services/storage/secure_temporary_file_coordinator.dart';

void main() async {
  // Ensure Flutter is initialized for native plugins like url_launcher
  WidgetsFlutterBinding.ensureInitialized();

  // Initialize application language preference
  await LocaleController.instance.init();

  // Initialize native local notification subsystem asynchronously
  unawaited(NativeNotificationService.instance.initialize());

  // Scavenge stale OCR & PDF temporary files asynchronously without blocking UI startup
  unawaited(OcrTemporaryFileScavenger.instance.scavengeStaleFiles());
  unawaited(SecureTemporaryFileCoordinator.instance.scavengeStalePdfFiles());

  runApp(const MyApp());
}
