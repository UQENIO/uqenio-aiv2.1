import 'package:flutter/material.dart';
import '../core/app_theme.dart';
import '../services/secure_settings.dart';
import '../services/uqenio_api.dart';
import '../widgets/brand_header.dart';
import 'main_shell.dart';

class ConnectScreen extends StatefulWidget {
  const ConnectScreen({super.key});
  @override
  State<ConnectScreen> createState() => _ConnectScreenState();
}

class _ConnectScreenState extends State<ConnectScreen> {
  final _url = TextEditingController();
  final _settings = SecureSettings();
  bool _busy = false;
  String? _error;
  bool _restored = false;

  @override
  void initState() {
    super.initState();
    _restore();
  }

  Future<void> _restore() async {
    try {
      final saved = await _settings.readUrl();
      if (!mounted) return;
      if (saved != null && saved.isNotEmpty) {
        _url.text = saved;
        await _connect(auto: true);
      }
    } catch (e) {
      if (mounted) setState(() => _error = 'Nie udało się odczytać zapisanych ustawień: $e');
    } finally {
      if (mounted) setState(() => _restored = true);
    }
  }

  Future<void> _connect({bool auto = false}) async {
    final raw = _url.text.trim();
    final uri = Uri.tryParse(raw);
    if (uri == null || uri.host.isEmpty || uri.scheme != 'https') {
      setState(() => _error = 'Podaj pełny adres serwera HTTPS, np. https://twoj-serwer.pl');
      return;
    }
    setState(() { _busy = true; _error = null; });
    try {
      final base = uri.replace(path: uri.path.replaceFirst(RegExp(r'/+$'), ''), query: null, fragment: null).toString().replaceFirst(RegExp(r'/+$'), '');
      final healthApi = UqenioApi(baseUrl: base, token: '');
      late final Map<String, dynamic> health;
      try {
        health = await healthApi.health();
      } finally {
        healthApi.close();
      }
      if (health['ai_configured'] == false) {
        throw const ApiException('Serwer działa, ale nie ma skonfigurowanego dostępu do modelu AI.');
      }

      var token = await _settings.readToken();
      final tokenUrl = await _settings.readTokenUrl();
      var tokenValid = false;
      if (token != null && token.isNotEmpty && tokenUrl == base) {
        final existingApi = UqenioApi(baseUrl: base, token: token);
        try {
          await existingApi.conversations();
          tokenValid = true;
        } on ApiException catch (e) {
          if (e.statusCode != 401 && e.statusCode != 403) rethrow;
        } finally {
          existingApi.close();
        }
      }
      if (!tokenValid) {
        var installId = await _settings.readInstallId();
        installId ??= UqenioApi.newInstallId();
        await _settings.saveInstallId(installId);
        token = await UqenioApi.register(baseUrl: base, installId: installId);
      }
      await _settings.saveConnection(url: base, token: token!);
      if (!mounted) return;
      Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => MainShell(baseUrl: base, token: token!)));
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
      if (auto) await _settings.disconnect();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() { _url.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(child: Center(child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 460), child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const BrandHeader(subtitle: 'Połącz aplikację z własnym serwerem AI'),
              const SizedBox(height: 34),
              TextField(controller: _url, keyboardType: TextInputType.url, autocorrect: false, decoration: const InputDecoration(labelText: 'Adres serwera HTTPS', hintText: 'https://twoj-serwer.pl', prefixIcon: Icon(Icons.dns_outlined))),
              if (_error != null) ...[const SizedBox(height: 14), ErrorPanel(message: _error!)],
              const SizedBox(height: 18),
              SizedBox(width: double.infinity, child: FilledButton.icon(
                onPressed: _busy ? null : () => _connect(),
                style: FilledButton.styleFrom(backgroundColor: AppColors.violet, padding: const EdgeInsets.symmetric(vertical: 16)),
                icon: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.link),
                label: Text(_busy ? 'Łączenie...' : 'Połącz z UQENIO AI'),
              )),
              const SizedBox(height: 18),
              const Text('Token dostępu jest przechowywany w bezpiecznym magazynie urządzenia. Klucz dostawcy AI powinien pozostać wyłącznie na serwerze.', textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: AppColors.textMuted, height: 1.5)),
              if (!_restored) const Padding(padding: EdgeInsets.only(top: 18), child: LinearProgressIndicator()),
            ],
          )),
        ))),
      );
}
