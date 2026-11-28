// Email + password form for the family account used by cloud sync. Shared
// by the app's Parent dashboard sync screen and the hosted web dashboard.

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

class FamilySignInForm extends StatefulWidget {
  /// Called with the trimmed email, password and whether to create the
  /// account. Throw to show an error.
  final Future<void> Function(String email, String password, bool create)
      onSubmit;
  const FamilySignInForm({super.key, required this.onSubmit});

  @override
  State<FamilySignInForm> createState() => _FamilySignInFormState();
}

class _FamilySignInFormState extends State<FamilySignInForm> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _go(bool create) async {
    final email = _email.text.trim();
    final pw = _password.text;
    if (email.isEmpty || pw.isEmpty) {
      setState(() => _error = 'Enter an email and password.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onSubmit(email, pw, create);
    } on FirebaseAuthException catch (e) {
      setState(() => _error = _message(e));
    } catch (e) {
      setState(() => _error = 'Something went wrong: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static String _message(FirebaseAuthException e) => switch (e.code) {
        'invalid-email' => 'That email address doesn\'t look right.',
        'user-not-found' ||
        'wrong-password' ||
        'invalid-credential' =>
          'Email or password is wrong. New here? Tap "Create account".',
        'email-already-in-use' =>
          'An account with this email already exists. Tap "Sign in".',
        'weak-password' => 'Use a password of at least 6 characters.',
        'network-request-failed' => 'No internet connection.',
        'operation-not-allowed' =>
          'Email sign-in is not enabled in the Firebase project yet.',
        _ => e.message ?? e.code,
      };

  @override
  Widget build(BuildContext context) {
    return AutofillGroup(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _email,
            keyboardType: TextInputType.emailAddress,
            autofillHints: const [AutofillHints.email],
            decoration: const InputDecoration(hintText: 'Family email'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _password,
            obscureText: true,
            autofillHints: const [AutofillHints.password],
            decoration: const InputDecoration(hintText: 'Password'),
            onSubmitted: (_) => _go(false),
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(_error!,
                style:
                    const TextStyle(color: AppColors.dangerText, fontSize: 13)),
          ],
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: ElevatedButton(
                  onPressed: _busy ? null : () => _go(false),
                  child: Text(_busy ? 'Please wait…' : 'Sign in'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton(
                  onPressed: _busy ? null : () => _go(true),
                  child: const Text('Create account'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
