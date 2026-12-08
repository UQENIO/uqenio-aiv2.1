import 'dart:convert';
import 'package:flutter/material.dart';
import '../core/app_theme.dart';
import '../services/uqenio_api.dart';
import '../widgets/brand_header.dart' show ErrorPanel;

class ImageScreen extends StatefulWidget {
  const ImageScreen({super.key, required this.api});
  final UqenioApi api;
  @override
  State<ImageScreen> createState() => _ImageScreenState();
}

class _ImageScreenState extends State<ImageScreen> {
  final _prompt = TextEditingController();
  String _size = '1024x1024';
  String? _imageBase64;
  String? _imageUrl;
  String? _error;
  bool _busy = false;

  Future<void> _generate() async {
    final prompt = _prompt.text.trim();
    if (prompt.length < 3 || _busy) { if (prompt.length < 3) setState(() => _error = 'Opis powinien zawierać co najmniej 3 znaki.'); return; }
    setState(() { _busy = true; _error = null; _imageBase64 = null; _imageUrl = null; });
    try {
      final result = await widget.api.generateImage(prompt, size: _size);
      final encodedValue = (result['b64_json'] ?? result['image_base64'] ?? result['image'])?.toString();
      final urlValue = (result['url'] ?? result['image_url'])?.toString();
      if (encodedValue != null && encodedValue.isNotEmpty) {
        final encoded = encodedValue.replaceFirst(RegExp(r'^data:image/[^;]+;base64,'), '');
        final bytes = base64Decode(encoded);
        if (bytes.isEmpty) throw const ApiException('Wygenerowany obraz jest pusty.');
        await widget.api.saveAsset(kind: 'image', title: prompt, mimeType: 'image/png', contentBase64: encoded);
        if (mounted) setState(() => _imageBase64 = encoded);
      } else if (urlValue != null && (Uri.tryParse(urlValue)?.scheme == 'https' || Uri.tryParse(urlValue)?.scheme == 'http')) {
        await widget.api.saveAsset(kind: 'image', title: prompt, mimeType: 'image/png', remoteUrl: urlValue);
        if (mounted) setState(() => _imageUrl = urlValue);
      } else {
        throw const ApiException('Serwer nie zwrócił obrazu ani poprawnego adresu URL.');
      }
    } catch (e) { if (mounted) setState(() => _error = e.toString()); }
    finally { if (mounted) setState(() => _busy = false); }
  }

  @override
  void dispose() { _prompt.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) => ListView(padding: const EdgeInsets.all(18), children: [
    const Text('Generator obrazów', style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold)),
    const SizedBox(height: 7), const Text('Opisz grafikę, którą chcesz stworzyć.', style: TextStyle(color: AppColors.textMuted)),
    const SizedBox(height: 20),
    TextField(controller: _prompt, minLines: 3, maxLines: 6, decoration: const InputDecoration(labelText: 'Opis grafiki', hintText: 'Np. nowoczesna reklama instalacji fotowoltaicznej, profesjonalna fotografia...')),
    const SizedBox(height: 14),
    DropdownButtonFormField<String>(value: _size, decoration: const InputDecoration(labelText: 'Proporcje obrazu'), items: const [DropdownMenuItem(value: '1024x1024', child: Text('Kwadrat 1:1')), DropdownMenuItem(value: '1536x1024', child: Text('Poziomy 3:2')), DropdownMenuItem(value: '1024x1536', child: Text('Pionowy 2:3'))], onChanged: _busy ? null : (value) { if (value != null) setState(() => _size = value); }),
    const SizedBox(height: 16),
    SizedBox(height: 52, child: FilledButton.icon(onPressed: _busy ? null : _generate, style: FilledButton.styleFrom(backgroundColor: AppColors.violet), icon: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.auto_awesome), label: Text(_busy ? 'Generowanie obrazu...' : 'Wygeneruj obraz'))),
    if (_error != null) ...[const SizedBox(height: 14), ErrorPanel(message: _error!)],
    if (_imageBase64 != null || _imageUrl != null) ...[
      const SizedBox(height: 22),
      ClipRRect(borderRadius: BorderRadius.circular(18), child: _imageBase64 != null
          ? Image.memory(base64Decode(_imageBase64!), fit: BoxFit.contain, errorBuilder: (_, __, ___) => const Padding(padding: EdgeInsets.all(20), child: Text('Nie udało się wyświetlić obrazu.')))
          : Image.network(_imageUrl!, fit: BoxFit.contain, loadingBuilder: (context, child, progress) => progress == null ? child : const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())), errorBuilder: (_, __, ___) => const Padding(padding: EdgeInsets.all(20), child: Text('Nie udało się pobrać obrazu z serwera.')))),
      const SizedBox(height: 8), const Text('Grafika została zapisana w bibliotece.', textAlign: TextAlign.center, style: TextStyle(color: AppColors.textMuted)),
    ],
  ]);
}
