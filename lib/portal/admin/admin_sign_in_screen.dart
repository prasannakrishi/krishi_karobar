import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../utils/constants/colors.dart';

/// Phone + OTP sign-in for the Admin Portal (web only). It authenticates with
/// Firebase only; authorization is decided afterwards from platform claims by
/// [AdminGate]. It loads no business profile.
class AdminSignInScreen extends StatefulWidget {
  const AdminSignInScreen({super.key});

  @override
  State<AdminSignInScreen> createState() => _AdminSignInScreenState();
}

class _AdminSignInScreenState extends State<AdminSignInScreen> {
  final _phone = TextEditingController();
  final _code = TextEditingController();
  ConfirmationResult? _pending;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _phone.dispose();
    _code.dispose();
    super.dispose();
  }

  String? get _e164 {
    final digits = _phone.text.replaceAll(RegExp(r'[\s-]'), '');
    return RegExp(r'^\d{10}$').hasMatch(digits) ? '+977$digits' : null;
  }

  Future<void> _send() async {
    final number = _e164;
    if (number == null) {
      setState(() => _error = 'Enter a valid 10-digit Nepali mobile number.');
      return;
    }
    if (!kIsWeb) {
      setState(() => _error = 'The Admin Portal runs on web only.');
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });

    try {
      final result = await FirebaseAuth.instance.signInWithPhoneNumber(number);
      if (mounted) setState(() => _pending = result);
    } on FirebaseAuthException catch (e) {
      if (mounted) setState(() => _error = e.message ?? e.code);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _verify() async {
    final pending = _pending;
    if (pending == null || _code.text.trim().isEmpty) return;

    setState(() {
      _busy = true;
      _error = null;
    });

    try {
      await pending.confirm(_code.text.trim());
      // AdminGate reacts to the auth state change and checks platform claims.
    } on FirebaseAuthException catch (e) {
      if (mounted) setState(() => _error = e.message ?? e.code);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final codeStep = _pending != null;

    return Scaffold(
      backgroundColor: UColors.light,
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(l10n.adminPortalTitle,
                    style: Theme.of(context).textTheme.headlineSmall),
                const SizedBox(height: 8),
                Text(l10n.adminSignInTitle,
                    style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 4),
                Text(l10n.adminSignInHint),
                const SizedBox(height: 24),
                TextField(
                  controller: _phone,
                  enabled: !codeStep && !_busy,
                  keyboardType: TextInputType.phone,
                  decoration: InputDecoration(
                    labelText: l10n.labelPhoneNumber,
                    prefixText: '+977 ',
                  ),
                ),
                if (codeStep) ...[
                  const SizedBox(height: 16),
                  TextField(
                    controller: _code,
                    enabled: !_busy,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(labelText: l10n.labelOtp),
                    onSubmitted: (_) => _verify(),
                  ),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(_error!, style: const TextStyle(color: UColors.error)),
                ],
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: _busy ? null : (codeStep ? _verify : _send),
                  child: Text(codeStep ? l10n.actionVerifyOtp : l10n.actionSendOtp),
                ),
                if (codeStep)
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => setState(() {
                            _pending = null;
                            _code.clear();
                            _error = null;
                          }),
                    child: Text(l10n.actionChangeNumber),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
