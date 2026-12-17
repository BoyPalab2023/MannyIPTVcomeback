// Cross-platform diagnostic log for errors that escape normal feature handling.
// Keeps one small, redacted log on Android, Android TV, Windows and other supported platforms.
// The log is stored in the app's private support folder; it never uploads automatically.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

import '../../media_servers/utils/log_redaction_manager.dart';

abstract final class Diagnostics {
 static File? _file;
 static Future<void> _writes = Future<void>.value();
 static String _version = 'unknown';
 static String _device = 'unknown';
 static bool _installed = false;
 static Future<void>? _initializing;
 static final List<Map<String, Object?>> _pending = [];

 static String? get logPath => _file?.path;

 /// Installs process-wide Flutter and platform error handlers.
 /// Call after the Flutter binding has been initialized.
 static void install() {
   if (_installed) return;
   _installed = true;

   final previousFlutterHandler = FlutterError.onError;
   FlutterError.onError = (details) {
     previousFlutterHandler?.call(details);
     record(
       'flutter',
       details.exception,
       details.stack ?? StackTrace.current,
       context: details.library,
     );
   };

   final previousPlatformHandler = PlatformDispatcher.instance.onError;
   PlatformDispatcher.instance.onError = (error, stack) {
     record('platform', error, stack);
     return previousPlatformHandler?.call(error, stack) ?? false;
   };

   final initializing = _initialize();
   _initializing = initializing;
   unawaited(initializing);
 }

 static Future<void> _initialize() async {
   try {
     final values = await Future.wait<Object?>([
       getApplicationSupportDirectory(),
       PackageInfo.fromPlatform(),
     ]);
     final directory = values[0] as Directory;
     final package = values[1] as PackageInfo;
     _version = '${package.version}+${package.buildNumber}';
     _file = File('${directory.path}${Platform.pathSeparator}mannyplay_diagnostics.log');
     final pending = List<Map<String, Object?>>.of(_pending);
     _pending.clear();
     for (final event in pending) {
       await _append(event);
     }

     try {
       final plugin = DeviceInfoPlugin();
       if (!kIsWeb && Platform.isAndroid) {
         final info = await plugin.androidInfo;
         _device = '${info.manufacturer} ${info.model} / Android ${info.version.release}';
       } else if (!kIsWeb && Platform.isWindows) {
         final info = await plugin.windowsInfo;
         _device = 'Windows ${info.majorVersion}.${info.minorVersion}';
       } else {
         _device = '${Platform.operatingSystem} / ${Platform.operatingSystemVersion}';
       }
     } catch (_) {
       _device = !kIsWeb ? '${Platform.operatingSystem} / ${Platform.operatingSystemVersion}' : 'web';
     }

     await _append({
       'type': 'session',
       'message': 'MannyPlay diagnostic session started',
     });
   } catch (error, stack) {
     debugPrint('MannyPlay diagnostics could not initialize: $error');
     // Don't recurse through record() if the diagnostic file itself cannot be opened.
     debugPrintStack(stackTrace: stack);
   }
 }

 /// Reads the current and immediately previous rotated log for a user-initiated export.
 /// Nothing is uploaded; callers decide where to save or share these bytes.
 static Future<Uint8List> exportBytes() async {
   await (_initializing ??= _initialize());
   await _writes;
   final file = _file;
   if (file == null) return Uint8List(0);

   final output = StringBuffer();
   final previous = File('${file.path}.1');
   if (await previous.exists()) {
     output.write(await previous.readAsString());
     if (output.isNotEmpty && !output.toString().endsWith('\\n')) output.write('\\n');
     output.write('--- Current diagnostic log ---\\n');
   }
   if (await file.exists()) output.write(await file.readAsString());
   return Uint8List.fromList(utf8.encode(output.toString()));
 }

 /// Adds a redacted error record. No logs are sent to a server.
 static void record(
   String type,
   Object error,
   StackTrace stack, {
   String? context,
 }) {
   final safeError = LogRedactionManager.redact(error.toString());
   final safeStack = LogRedactionManager.redact(stack.toString());
   unawaited(_append({
     'type': type,
     'context': context == null ? null : LogRedactionManager.redact(context),
     'error': safeError,
     'stack': safeStack,
   }));
 }

 static Future<void> _append(Map<String, Object?> event) {
   final file = _file;
   if (file == null) {
     _pending.add(Map<String, Object?>.of(event));
     return _writes;
   }
   final record = <String, Object?>{
     'time': DateTime.now().toUtc().toIso8601String(),
     'app': 'MannyPlay',
     'version': _version,
     'platform': kIsWeb ? 'web' : Platform.operatingSystem,
     'device': _device,
     ...event,
   };
   final line = '${jsonEncode(record)}\n';
   _writes = _writes.then((_) async {
     try {
       if (await file.exists() && await file.length() > 2 * 1024 * 1024) {
         final previous = File('${file.path}.1');
         if (await previous.exists()) await previous.delete();
         await file.rename(previous.path);
       }
       await file.writeAsString(line, mode: FileMode.append, flush: true);
     } catch (error) {
       debugPrint('MannyPlay diagnostics write failed: $error');
     }
   });
   return _writes;
 }
}
