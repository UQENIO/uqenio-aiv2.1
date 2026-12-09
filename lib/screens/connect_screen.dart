import 'package:flutter/material.dart';
import 'package:google_sign_in/google_sign_in.dart';
import '../services/secure_settings.dart';
import '../services/uqenio_api.dart';
import '../core/app_theme.dart';
import '../widgets/brand_header.dart';
import 'main_shell.dart';

const String uqenioApiBaseUrl = 'https://uqenio-ai-api.onrender.com';
const String googleServerClientId = String.fromEnvironment('GOOGLE_SERVER_CLIENT_ID');

class ConnectScreen extends StatefulWidget {
  const ConnectScreen({super.key});
  @override
  State<ConnectScreen> createState() => _ConnectScreenState();
}

class _ConnectScreenState extends State<ConnectScreen> {
  final _settings = SecureSettings();
  bool _busy = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _restore());
  }

  Future<void> _restore() async {
    try {
      final token = await _settings.readToken();
      final savedUrl = await _settings.readTokenUrl();
      if (token != null && token.isNotEmpty && savedUrl == uqenioApiBaseUrl) {
        final api = UqenioApi(baseUrl: uqenioApiBaseUrl, token: token);
        try {
          await api.account();
          if (!mounted) return;
          _openApp(token);
          return;
        } on ApiException catch (e) {
          if (e.statusCode != 401 && e.statusCode != 403) rethrow;
        } finally {
          api.close();
        }
      }
      await _settings.disconnect();
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _signIn() async {
    if (_busy) return;
    setState(() { _busy = true; _error = null; });
    try {
      if (googleServerClientId.isEmpty) {
        throw const ApiException('Brak konfiguracji Google OAuth. Wymagany GOOGLE_SERVER_CLIENT_ID w kompilacji.');
      }
      final healthApi = UqenioApi(baseUrl: uqenioApiBaseUrl, token: '');
      try { await healthApi.health(); } finally { healthApi.close(); }
      final google = GoogleSignIn.instance;
      await google.initialize(serverClientId: googleServerClientId);
      final account = await google.authenticate();
      final idToken = account.authentication.idToken;
      if (idToken == null || idToken.isEmpty) {
        throw const ApiException('Google nie zwróciło tokenu ID. Sprawdź konfigurację OAuth.');
      }
      final api = UqenioApi(baseUrl: uqenioApiBaseUrl, token: '');
      try {
        final result = await api.googleAuth(idToken);
        final token = result['token'] as String?;
        if (token == null || token.isEmpty) throw const ApiException('Serwer nie zwrócił tokenu sesji.');
        await _settings.saveConnection(url: uqenioApiBaseUrl, token: token);
        if (!mounted) return;
        _openApp(token);
      } finally { api.close(); }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _openApp(String token) {
    Navigator.of(context).pushReplacement(MaterialPageRoute(
      builder: (_) => MainShell(baseUrl: uqenioApiBaseUrl, token: token),
    ));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(child: Center(child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 460), child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const BrandHeader(subtitle: 'Twój asystent AI — jedno konto, wszystkie możliwości'),
          const SizedBox(height: 36),
          if (_busy) ...[
            const CircularProgressIndicator(),
            const SizedBox(height: 16),
            const Text('Łączenie z UQENIO AI...'),
          ] else ...[
            if (_error != null) ...[
              Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.redAccent)),
              const SizedBox(height: 18),
            ],
            SizedBox(width: double.infinity, child: FilledButton.icon(
              onPressed: _signIn,
              icon: const Icon(Icons.login),
              label: const Text('Zaloguj się przez Google'),
              style: FilledButton.styleFrom(backgroundColor: AppColors.violet, padding: const EdgeInsets.symmetric(vertical: 17)),
            )),
          ],
          const SizedBox(height: 20),
          const Text('Aplikacja automatycznie łączy się z serwerem UQENIO AI. Nie musisz wpisywać adresu serwera.',
            textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: AppColors.textMuted, height: 1.5)),
        ],
      )),
    ))),
  );
}
