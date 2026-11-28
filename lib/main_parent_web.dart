// ============================================================================
// HOSTED PARENT DASHBOARD (web)
// A separate, small Flutter web app for parents, deployed to Firebase
// Hosting. It signs in with the family account and shows the same Parent
// Dashboard screen as the student app, fed from the synced Firestore copy.
//
//   flutter build web -t lib/main_parent_web.dart --release
//   firebase deploy
//
// See docs/PARENT_DASHBOARD_SETUP.md.
// ============================================================================

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';

import 'cloud/cloud_sync_service.dart';
import 'firebase_options.dart';
import 'screens/parent_dashboard_screen.dart';
import 'theme/app_theme.dart';
import 'widgets/family_sign_in_form.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  Object? setupError;
  try {
    await Firebase.initializeApp(
        options: DefaultFirebaseOptions.currentPlatform);
    await CloudSyncService.connectEmulatorsIfRequested();
  } catch (e) {
    setupError = e;
  }
  runApp(ParentWebApp(setupError: setupError));
}

class ParentWebApp extends StatelessWidget {
  final Object? setupError;
  const ParentWebApp({super.key, this.setupError});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'CLAT Pacer · Parent Dashboard',
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(),
      home: setupError != null
          ? _Centered(
              child: Text(
                'Firebase is not configured for this site yet.\n$setupError',
                textAlign: TextAlign.center,
                style: const TextStyle(color: AppColors.textMuted),
              ),
            )
          : StreamBuilder<User?>(
              stream: FirebaseAuth.instance.authStateChanges(),
              builder: (context, snap) {
                if (snap.connectionState == ConnectionState.waiting) {
                  return const _Centered(
                      child: CircularProgressIndicator(
                          color: AppColors.primary));
                }
                final user = snap.data;
                if (user == null) return const _SignInPage();
                return ParentDashboardScreen(
                  key: ValueKey(user.uid),
                  loader: CloudSyncService.loadFamilyData,
                  actions: [
                    IconButton(
                      tooltip: 'Sign out',
                      icon: const Icon(Icons.logout_rounded),
                      onPressed: () => FirebaseAuth.instance.signOut(),
                    ),
                  ],
                );
              },
            ),
    );
  }
}

class _SignInPage extends StatelessWidget {
  const _SignInPage();

  @override
  Widget build(BuildContext context) {
    return _Centered(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Icon(Icons.family_restroom_rounded,
              size: 48, color: AppColors.primaryText),
          const SizedBox(height: 12),
          const Text('Parent Dashboard',
              textAlign: TextAlign.center,
              style: TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textPrimary)),
          const SizedBox(height: 6),
          const Text(
            'Sign in with the family account you set up in the student\'s '
            'CLAT Pacer app (Settings → Parent dashboard sync).',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppColors.textMuted, height: 1.4),
          ),
          const SizedBox(height: 24),
          FamilySignInForm(onSubmit: (email, pw, create) async {
            final auth = FirebaseAuth.instance;
            if (create) {
              await auth.createUserWithEmailAndPassword(
                  email: email, password: pw);
            } else {
              await auth.signInWithEmailAndPassword(
                  email: email, password: pw);
            }
          }),
        ],
      ),
    );
  }
}

class _Centered extends StatelessWidget {
  final Widget child;
  const _Centered({required this.child});

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: child,
            ),
          ),
        ),
      );
}
