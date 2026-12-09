import 'package:flutter/material.dart';
import 'package:google_sign_in/google_sign_in.dart';
import '../services/secure_settings.dart';
import '../services/uqenio_api.dart';
import '../core/app_theme.dart';
import 'connect_screen.dart';
import 'subscription_screen.dart';

class AccountScreen extends StatefulWidget {
  const AccountScreen({super.key, required this.api});
  final UqenioApi api;
  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen> {
  Map<String, dynamic>? _data;
  String? _error;
  bool _busy = false;

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    try {
      final result = await widget.api.account();
      if (mounted) setState(() => _data = result);
    } catch (e) { if (mounted) setState(() => _error = e.toString()); }
  }

  Future<void> _signOut() async {
    setState(() => _busy = true);
    try {
      await GoogleSignIn.instance.initialize(serverClientId: const String.fromEnvironment('GOOGLE_SERVER_CLIENT_ID'));
      await GoogleSignIn.instance.signOut();
      await SecureSettings().disconnect();
      if (!mounted) return;
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const ConnectScreen()), (_) => false,
      );
    } catch (e) {
      if (mounted) setState(() { _error = e.toString(); _busy = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = _data?['user'] as Map<String, dynamic>?;
    final usage = _data?['usage'] as Map<String, dynamic>?;
    return Scaffold(
      appBar: AppBar(title: const Text('Konto UQENIO')),
      body: ListView(padding: const EdgeInsets.all(18), children: [
        if (user != null) Card(child: ListTile(
          leading: CircleAvatar(child: Text((user['display_name'] ?? 'U').toString().substring(0, 1))),
          title: Text(user['display_name']?.toString() ?? 'Użytkownik'),
          subtitle: Text(user['email']?.toString() ?? ''),
          trailing: Text((user['plan'] ?? 'free').toString().toUpperCase(), style: const TextStyle(fontWeight: FontWeight.bold, color: AppColors.cyan)),
        )),
        if (usage != null) Card(child: Padding(padding: const EdgeInsets.all(16), child: Text(
          'Dzisiejsze wykorzystanie: ${usage['queries'] ?? 0} zapytań i ${usage['images'] ?? 0} obrazów',
        ))),
        if (_error != null) Text(_error!, style: const TextStyle(color: Colors.redAccent)),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => SubscriptionScreen(api: widget.api))),
          icon: const Icon(Icons.workspace_premium),
          label: const Text('Plany i płatności'),
          style: FilledButton.styleFrom(backgroundColor: AppColors.violet, padding: const EdgeInsets.all(16)),
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: _busy ? null : _signOut,
          icon: const Icon(Icons.logout),
          label: Text(_busy ? 'Wylogowywanie...' : 'Wyloguj się'),
        ),
      ]),
    );
  }
}
