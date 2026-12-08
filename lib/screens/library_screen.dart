import 'package:flutter/material.dart';
import '../core/app_theme.dart';
import '../services/uqenio_api.dart';
import '../models/app_asset.dart';
import 'dart:convert';
import 'package:url_launcher/url_launcher.dart';
import '../widgets/brand_header.dart' show ErrorPanel;
import 'chat_screen.dart';

class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key, required this.api});
  final UqenioApi api;
  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  List<Map<String, dynamic>> _conversations = [];
  List<AppAsset> _assets = [];
  bool _busy = true;
  String? _error;

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    setState(() { _busy = true; _error = null; });
    try {
      final conversations = await widget.api.conversations();
      final assets = await widget.api.assets();
      if (mounted) setState(() { _conversations = conversations; _assets = assets; });
    } catch (e) { if (mounted) setState(() => _error = e.toString()); }
    finally { if (mounted) setState(() => _busy = false); }
  }

  Future<void> _deleteConversation(Map<String, dynamic> item) async {
    final id = item['id']?.toString();
    if (id == null || id.isEmpty) return;
    final ok = await _confirm('Usunąć rozmowę?', 'Ta operacja jest nieodwracalna.');
    if (!ok) return;
    try { await widget.api.deleteConversation(id); await _load(); }
    catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString()))); }
  }

  Future<void> _deleteAsset(AppAsset asset) async {
    final id = asset.id.toString();
    final ok = await _confirm('Usunąć plik?', 'Plik zostanie usunięty z biblioteki.');
    if (!ok) return;
    try { await widget.api.deleteAsset(id); await _load(); }
    catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString()))); }
  }


  Future<void> _openAsset(AppAsset asset) async {
    if (asset.contentBase64 != null && asset.contentBase64!.isNotEmpty && asset.kind == 'image') {
      try {
        final encoded = asset.contentBase64!.replaceFirst(RegExp(r'^data:image/[^;]+;base64,'), '');
        final bytes = base64Decode(encoded);
        if (!mounted) return;
        await showDialog<void>(context: context, builder: (context) => Dialog(
          child: Padding(padding: const EdgeInsets.all(12), child: Column(mainAxisSize: MainAxisSize.min, children: [
            Align(alignment: Alignment.centerRight, child: IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close))),
            ConstrainedBox(constraints: const BoxConstraints(maxWidth: 700, maxHeight: 600), child: InteractiveViewer(child: Image.memory(bytes, fit: BoxFit.contain))),
            const SizedBox(height: 8), SelectableText(asset.title),
          ])),
        ));
        return;
      } catch (_) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Nie udało się otworzyć zapisanej grafiki.')));
        return;
      }
    }
    if (asset.url != null && asset.url!.isNotEmpty) {
      final uri = Uri.tryParse(asset.url!);
      if (uri != null && (uri.scheme == 'https' || uri.scheme == 'http')) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
        return;
      }
    }
    if (asset.textContent != null && asset.textContent!.isNotEmpty && mounted) {
      await showDialog<void>(context: context, builder: (context) => AlertDialog(
        title: Text(asset.title),
        content: SingleChildScrollView(child: SelectableText(asset.textContent!)),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Zamknij'))],
      ));
      return;
    }
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Serwer nie udostępnił podglądu tego zasobu.')));
  }

  Future<bool> _confirm(String title, String body) async => await showDialog<bool>(context: context, builder: (context) => AlertDialog(title: Text(title), content: Text(body), actions: [TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Anuluj')), FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Usuń'))])) ?? false;

  Future<void> _openConversation(Map<String, dynamic> item) async {
    final id = item['id']?.toString();
    if (id == null || id.isEmpty) return;
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => Scaffold(appBar: AppBar(title: Text((item['title'] ?? 'Rozmowa').toString())), body: ChatScreen(api: widget.api, conversationId: id))));
    if (mounted) _load();
  }

  @override
  Widget build(BuildContext context) => RefreshIndicator(
    onRefresh: _load,
    child: _busy ? const Center(child: CircularProgressIndicator()) : _error != null ? ListView(padding: const EdgeInsets.all(18), children: [ErrorPanel(message: _error!, onRetry: _load)]) : ListView(padding: const EdgeInsets.all(16), children: [
      Row(children: [const Expanded(child: Text('Twoja biblioteka', style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold))), IconButton(tooltip: 'Odśwież', onPressed: _load, icon: const Icon(Icons.refresh))]),
      const SizedBox(height: 18),
      const Text('Rozmowy', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
      const SizedBox(height: 8),
      if (_conversations.isEmpty) const _EmptyTile(text: 'Nie masz jeszcze zapisanych rozmów.'),
      ..._conversations.map((item) => Card(child: ListTile(
        onTap: () => _openConversation(item),
        leading: const CircleAvatar(backgroundColor: AppColors.surface2, child: Icon(Icons.chat_bubble_outline, color: AppColors.cyan)),
        title: Text((item['title'] ?? 'Rozmowa').toString(), maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text((item['updated_at'] ?? item['created_at'] ?? '').toString(), maxLines: 1, overflow: TextOverflow.ellipsis),
        trailing: IconButton(tooltip: 'Usuń rozmowę', onPressed: () => _deleteConversation(item), icon: const Icon(Icons.delete_outline, color: AppColors.textMuted)),
      ))),
      const SizedBox(height: 22),
      const Text('Grafiki i dokumenty', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
      const SizedBox(height: 8),
      if (_assets.isEmpty) const _EmptyTile(text: 'Nie masz jeszcze zapisanych plików.'),
      ..._assets.map((asset) => Card(child: ListTile(
        onTap: () => _openAsset(asset),
        leading: CircleAvatar(backgroundColor: AppColors.surface2, child: Icon(asset.kind == 'image' ? Icons.image_outlined : Icons.description_outlined, color: AppColors.cyan)),
        title: Text(asset.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(asset.kind == 'image' ? 'Grafika' : 'Dokument'),
        trailing: IconButton(tooltip: 'Usuń plik', onPressed: () => _deleteAsset(asset), icon: const Icon(Icons.delete_outline, color: AppColors.textMuted)),
      ))),
    ]),
  );
}

class _EmptyTile extends StatelessWidget {
  const _EmptyTile({required this.text});
  final String text;
  @override
  Widget build(BuildContext context) => Container(padding: const EdgeInsets.all(18), decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(14)), child: Text(text, style: const TextStyle(color: AppColors.textMuted)));
}
