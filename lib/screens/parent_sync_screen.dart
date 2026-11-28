// ============================================================================
// PARENT DASHBOARD SYNC (Settings)
// Where a parent signs the student's app into the family account so its
// progress is copied to the hosted Parent Dashboard. See CloudSyncService.
// ============================================================================

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';

import '../cloud/cloud_sync_service.dart';
import '../theme/app_theme.dart';
import '../widgets/family_sign_in_form.dart';

class ParentSyncScreen extends StatefulWidget {
  const ParentSyncScreen({super.key});

  @override
  State<ParentSyncScreen> createState() => _ParentSyncScreenState();
}

class _ParentSyncScreenState extends State<ParentSyncScreen> {
  final _sync = CloudSyncService.instance;
  DateTime? _lastSync;
  String? _message;

  @override
  void initState() {
    super.initState();
    _refreshLastSync();
  }

  Future<void> _refreshLastSync() async {
    final t = await _sync.lastSync();
    if (mounted) setState(() => _lastSync = t);
  }

  String get _dashboardUrl {
    final id = Firebase.app().options.projectId;
    return 'https://$id.web.app';
  }

  Future<void> _syncNow() async {
    final ok = await _sync.syncNow(force: true);
    await _refreshLastSync();
    if (mounted) {
      setState(() => _message = ok ? 'Synced.' : 'Could not sync right now.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = _sync.user;
    return Scaffold(
      appBar: AppBar(title: const Text('Parent dashboard sync')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(AppStyle.pagePadding),
          children: [
            if (!_sync.available)
              const _Info(
                'Online sync is not set up in this build of the app yet. '
                'The in-app Parent Dashboard still works. To turn on the '
                'online dashboard, follow docs/PARENT_DASHBOARD_SETUP.md in '
                'the project.',
              )
            else if (user == null) ...[
              const _Info(
                'Sign in with your family account to copy progress to the '
                'online Parent Dashboard, which you can open from your own '
                'phone or computer. Use the same email and password there. '
                'First time? Choose a password and tap "Create account".',
              ),
              const SizedBox(height: 18),
              FamilySignInForm(onSubmit: (email, pw, create) async {
                if (create) {
                  await _sync.createAccount(email, pw);
                } else {
                  await _sync.signIn(email, pw);
                }
                await _refreshLastSync();
                if (mounted) setState(() {});
              }),
            ] else ...[
              _Info('Syncing as ${user.email}.\n'
                  'Open the dashboard at $_dashboardUrl and sign in with the '
                  'same email and password.'),
              const SizedBox(height: 14),
              Text(
                _lastSync == null
                    ? 'Not synced yet.'
                    : 'Last synced ${_lastSync!.hour.toString().padLeft(2, '0')}:'
                        '${_lastSync!.minute.toString().padLeft(2, '0')} on '
                        '${_lastSync!.day}/${_lastSync!.month}/${_lastSync!.year}. '
                        'Progress syncs whenever the app is closed or put in '
                        'the background.',
                style: const TextStyle(color: AppColors.textMuted, fontSize: 13),
              ),
              const SizedBox(height: 16),
              SizedBox(
                height: 52,
                child: ElevatedButton(
                  onPressed: _syncNow,
                  child: const Text('Sync now'),
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                height: 52,
                child: OutlinedButton(
                  onPressed: () async {
                    await _sync.signOut();
                    if (mounted) setState(() => _message = null);
                  },
                  child: const Text('Sign out (stop syncing)'),
                ),
              ),
              if (_message != null) ...[
                const SizedBox(height: 12),
                Text(_message!,
                    style: const TextStyle(
                        color: AppColors.successText, fontSize: 13)),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

class _Info extends StatelessWidget {
  final String text;
  const _Info(this.text);

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppColors.tint,
          borderRadius: BorderRadius.circular(AppStyle.radiusMd),
        ),
        child: Text(text,
            style: const TextStyle(
                color: AppColors.textBody, fontSize: 13.5, height: 1.45)),
      );
}
