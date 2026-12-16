import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Device-local lock for the built-in source controls. The default PIN is only
/// a first-run convenience; a changed PIN is stored in the platform keychain.
class BuiltInSourcesPin {
  BuiltInSourcesPin._();

  static const defaultPin = '121717';
  static const _storage = FlutterSecureStorage();
  static const _key = 'mannyplay.built_in_sources_admin_pin';

  static Future<String> _current() async {
    try {
      return await _storage.read(key: _key) ?? defaultPin;
    } catch (_) {
      return defaultPin;
    }
  }

  static Future<String?> _ask(BuildContext context, String title, String message) {
    final controller = TextEditingController();
    return showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(message),
            const SizedBox(height: 14),
            TextField(
              controller: controller,
              autofocus: true,
              obscureText: true,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
              maxLength: 6,
              onSubmitted: (value) {
                if (value.length == 6) Navigator.pop(dialogContext, value);
              },
              decoration: const InputDecoration(labelText: '6-digit PIN', counterText: ''),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              if (controller.text.length == 6) Navigator.pop(dialogContext, controller.text);
            },
            child: const Text('Continue'),
          ),
        ],
      ),
    ).whenComplete(controller.dispose);
  }

  static Future<bool> unlock(BuildContext context) async {
    final entered = await _ask(context, 'Built-in Sources', 'Enter the administrator PIN to manage built-in sources.');
    if (entered == null) return false;
    if (entered == await _current()) return true;
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Incorrect administrator PIN.')));
    }
    return false;
  }

  static Future<bool> change(BuildContext context) async {
    final current = await _ask(context, 'Change Admin PIN', 'Enter your current 6-digit PIN.');
    if (current == null) return false;
    if (current != await _current()) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Current PIN is incorrect.')));
      return false;
    }
    final next = await _ask(context, 'New Admin PIN', 'Choose a new 6-digit PIN.');
    if (next == null) return false;
    final confirm = await _ask(context, 'Confirm Admin PIN', 'Enter the new PIN again.');
    if (confirm == null) return false;
    if (next != confirm) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('The new PINs do not match.')));
      return false;
    }
    try {
      await _storage.write(key: _key, value: next);
    } catch (_) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not save the PIN securely on this device.')));
      return false;
    }
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Administrator PIN changed.')));
    return true;
  }
}
