import 'package:flutter/material.dart';
import '../core/app_theme.dart';
import '../services/secure_settings.dart';
import '../services/uqenio_api.dart';
import 'connect_screen.dart';
import 'chat_screen.dart';
import 'image_screen.dart';
import 'files_screen.dart';
import 'library_screen.dart';
import 'account_screen.dart';

class MainShell extends StatefulWidget {
  const MainShell({super.key, required this.baseUrl, required this.token});

  final String baseUrl;
  final String token;

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  late final UqenioApi _api =
      UqenioApi(baseUrl: widget.baseUrl, token: widget.token);

  int _tab = 0;
  int _libraryRevision = 0;

  @override
  void dispose() {
    _api.close();
    super.dispose();
  }

  Future<void> _disconnect() async {
    await SecureSettings().disconnect();
    if (!mounted) return;

    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const ConnectScreen()),
      (_) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Row(
          children: [
            Icon(Icons.all_inclusive_rounded, color: AppColors.cyan),
            SizedBox(width: 9),
            Text(
              'UQENIO AI',
              style: TextStyle(
                fontWeight: FontWeight.w900,
                letterSpacing: 1,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Ustawienia połączenia',
            icon: const Icon(Icons.settings_outlined),
            onPressed: () {
              showModalBottomSheet<void>(
                context: context,
                backgroundColor: AppColors.surface,
                builder: (sheetContext) => SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.all(22),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Połączenie',
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          widget.baseUrl,
                          style: const TextStyle(
                            color: AppColors.textMuted,
                          ),
                        ),
                        const SizedBox(height: 18),
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton.icon(
                            onPressed: () {
                              Navigator.pop(sheetContext);
                              _disconnect();
                            },
                            icon: const Icon(Icons.link_off),
                            label: const Text('Rozłącz serwer'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
      body: SafeArea(
        child: IndexedStack(
          index: _tab,
          children: [
            ChatScreen(api: _api),
            ImageScreen(api: _api),
            FilesScreen(api: _api),
            LibraryScreen(
              key: ValueKey(_libraryRevision),
              api: _api,
            ),
          ],
        ),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (value) {
          setState(() {
            _tab = value;
            if (value == 3) _libraryRevision++;
          });
        },
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.chat_bubble_outline),
            selectedIcon: Icon(Icons.chat),
            label: 'Czat',
          ),
          NavigationDestination(
            icon: Icon(Icons.auto_awesome_outlined),
            selectedIcon: Icon(Icons.auto_awesome),
            label: 'Obrazy',
          ),
          NavigationDestination(
            icon: Icon(Icons.description_outlined),
            selectedIcon: Icon(Icons.description),
            label: 'Dokumenty',
          ),
          NavigationDestination(
            icon: Icon(Icons.folder_open_outlined),
            selectedIcon: Icon(Icons.folder),
            label: 'Biblioteka',
          ),
        ],
      ),
    );
  }
}
