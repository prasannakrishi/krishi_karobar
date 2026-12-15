import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import 'admin_access_resolver.dart';
import 'admin_portal_shell.dart';
import 'admin_sign_in_screen.dart';
import 'platform_access.dart';

/// Route guard for the whole Admin Portal.
///
///   signed out            -> phone + OTP sign-in
///   signed in, no claim   -> access denied (business `admin` is irrelevant)
///   signed in, claim ok   -> AdminPortalShell
///
/// Every sign-in re-resolves access with a forced token refresh.
class AdminGate extends StatelessWidget {
  const AdminGate({super.key, this.resolver, this.authStates});

  final AdminAccessResolver? resolver;
  final Stream<User?>? authStates;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<User?>(
      stream: authStates ?? FirebaseAuth.instance.authStateChanges(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const _Loading();
        }

        final user = snapshot.data;
        if (user == null) return const AdminSignInScreen();

        return _AccessCheck(
          key: ValueKey(user.uid),
          user: user,
          resolver: resolver ?? AdminAccessResolver(),
        );
      },
    );
  }
}

class _AccessCheck extends StatefulWidget {
  const _AccessCheck({super.key, required this.user, required this.resolver});

  final User user;
  final AdminAccessResolver resolver;

  @override
  State<_AccessCheck> createState() => _AccessCheckState();
}

class _AccessCheckState extends State<_AccessCheck> {
  late final Future<PlatformAccess> _access = widget.resolver.resolve(widget.user);

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<PlatformAccess>(
      future: _access,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const _Loading();
        }

        final access = snapshot.data ?? PlatformAccess.none;
        if (!access.hasAccess) return const AdminAccessDeniedScreen();

        return AdminPortalShell(access: access);
      },
    );
  }
}

class AdminAccessDeniedScreen extends StatelessWidget {
  const AdminAccessDeniedScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);

    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.lock_outline, size: 40),
                const SizedBox(height: 12),
                Text(l10n.adminAccessDeniedTitle,
                    style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 8),
                Text(l10n.adminAccessDeniedBody, textAlign: TextAlign.center),
                const SizedBox(height: 20),
                OutlinedButton(
                  onPressed: FirebaseAuth.instance.signOut,
                  child: Text(l10n.actionLogout),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Loading extends StatelessWidget {
  const _Loading();

  @override
  Widget build(BuildContext context) =>
      const Scaffold(body: Center(child: CircularProgressIndicator()));
}
