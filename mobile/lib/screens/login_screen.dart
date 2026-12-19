import 'package:fieldbook_core/fieldbook_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/providers.dart';
import '../util/format.dart';

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _form = GlobalKey<FormState>();
  final _business = TextEditingController();
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  late final _server = TextEditingController(
    text: ref.read(sessionStoreProvider).baseUrl,
  );
  bool _register = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    for (final c in [_business, _name, _email, _password, _server]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final store = ref.read(sessionStoreProvider);
      await store.setBaseUrl(_server.text);
      // Rebuild the API against the address just entered.
      ref.invalidate(authApiProvider);
      ref.invalidate(syncApiProvider);
      final auth = ref.read(authApiProvider);
      final token = _register
          ? await auth.register(
              businessName: _business.text.trim(),
              fullName: _name.text.trim(),
              email: _email.text.trim(),
              password: _password.text,
              timezone: DateTime.now().timeZoneName,
            )
          : await auth.login(_email.text.trim(), _password.text);
      await ref.read(sessionProvider.notifier).signIn(token);
      ref.read(syncControllerProvider.notifier).sync();
    } on ApiException catch (e) {
      setState(
        () => _error = e.isRateLimited
            ? throttledMessage(e.retryAfter)
            : e.message,
      );
    } on NetworkError {
      setState(
        () => _error =
            'Cannot reach the server. Check the address and your connection.',
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Form(
                key: _form,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'FieldBook',
                      style: Theme.of(context).textTheme.headlineMedium,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _register
                          ? 'Create your business account'
                          : 'Sign in to your business',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 24),
                    if (_register) ...[
                      TextFormField(
                        key: const ValueKey('business'),
                        controller: _business,
                        decoration: const InputDecoration(
                          labelText: 'Business name',
                        ),
                        validator: (v) => validateRequired(v, 'Business name'),
                      ),
                      TextFormField(
                        key: const ValueKey('fullName'),
                        controller: _name,
                        decoration: const InputDecoration(
                          labelText: 'Your name',
                        ),
                        validator: (v) => validateRequired(v, 'Your name'),
                      ),
                    ],
                    TextFormField(
                      key: const ValueKey('email'),
                      controller: _email,
                      keyboardType: TextInputType.emailAddress,
                      decoration: const InputDecoration(labelText: 'Email'),
                      validator: (v) =>
                          validateRequired(v, 'Email') ?? validateEmail(v),
                    ),
                    TextFormField(
                      key: const ValueKey('password'),
                      controller: _password,
                      obscureText: true,
                      decoration: const InputDecoration(labelText: 'Password'),
                      validator: (v) {
                        if ((v ?? '').isEmpty) return 'Password is required';
                        if (_register && v!.length < 8) {
                          return 'Use at least 8 characters';
                        }
                        return null;
                      },
                    ),
                    ExpansionTile(
                      title: const Text('Server'),
                      children: [
                        TextFormField(
                          key: const ValueKey('server'),
                          controller: _server,
                          keyboardType: TextInputType.url,
                          decoration: const InputDecoration(
                            labelText: 'API address',
                          ),
                          validator: (v) => (v ?? '').trim().startsWith('http')
                              ? null
                              : 'Start with http:// or https://',
                        ),
                      ],
                    ),
                    if (_error != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        // Announced as soon as it appears (WCAG 4.1.3 status messages).
                        child: Semantics(
                          liveRegion: true,
                          child: Text(
                            _error!,
                            key: const ValueKey('login-error'),
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                        ),
                      ),
                    const SizedBox(height: 16),
                    FilledButton(
                      key: const ValueKey('submit'),
                      onPressed: _busy ? null : _submit,
                      child: _busy
                          ? const SizedBox(
                              height: 18,
                              width: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Text(_register ? 'Create account' : 'Sign in'),
                    ),
                    TextButton(
                      key: const ValueKey('toggle-mode'),
                      onPressed: _busy
                          ? null
                          : () => setState(() => _register = !_register),
                      child: Text(
                        _register
                            ? 'I already have an account'
                            : 'Create an account',
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
