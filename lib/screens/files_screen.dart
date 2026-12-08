import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:mime/mime.dart';
import '../core/app_theme.dart';
import '../services/uqenio_api.dart';
import '../widgets/brand_header.dart' show ErrorPanel;

class FilesScreen extends StatefulWidget {
  const FilesScreen({super.key, required this.api});
  final UqenioApi api;
  @override
  State<FilesScreen> createState() => _FilesScreenState();
}

class _FilesScreenState extends State<FilesScreen> {
  bool _busy = false;
  String? _result;
  String? _error;
  String? _filename;
  static const int _maxBytes = 15 * 1024 * 1024;

  Future<void> _chooseFile() async {
    if (_busy) return;
    try {
      final file = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: const ['pdf', 'png', 'jpg', 'jpeg']);
      if (file == null) return;
      final fileSize = await file.length();
      if (fileSize != null && fileSize > _maxBytes) throw const ApiException('Plik jest większy niż 15 MB. Wybierz mniejszy dokument.');
      final Uint8List bytes = await file.readAsBytes();
      if (bytes == null || bytes.isEmpty) throw const ApiException('Nie udało się odczytać wybranego pliku.');
      if (bytes.length > _maxBytes) throw const ApiException('Plik jest większy niż 15 MB. Wybierz mniejszy dokument.');
      final ext = (file.extension ?? '').toLowerCase();
      final mime = lookupMimeType(file.name) ?? switch (ext) { 'pdf' => 'application/pdf', 'png' => 'image/png', 'jpg' || 'jpeg' => 'image/jpeg', _ => 'application/octet-stream' };
      if (!const ['application/pdf', 'image/png', 'image/jpeg'].contains(mime)) throw const ApiException('Obsługiwane formaty: PDF, PNG, JPG i JPEG.');
      await _analyze(file.name, bytes, mime);
    } catch (e) { if (mounted) setState(() => _error = e.toString()); }
  }

  Future<void> _analyze(String name, Uint8List bytes, String mime) async {
    setState(() { _busy = true; _error = null; _result = null; _filename = name; });
    try {
      final data = await widget.api.analyzeFile(filename: name, bytes: bytes, mimeType: mime);
      final text = (data['text'] ?? data['analysis'] ?? data['result'] ?? data['content'] ?? '').toString();
      if (text.trim().isEmpty) throw const ApiException('Serwer nie zwrócił treści analizy.');
      await widget.api.saveAsset(kind: 'document', title: name, mimeType: mime, textContent: text);
      if (mounted) setState(() => _result = text);
    } catch (e) { if (mounted) setState(() => _error = e.toString()); }
    finally { if (mounted) setState(() => _busy = false); }
  }

  @override
  Widget build(BuildContext context) => ListView(padding: const EdgeInsets.all(18), children: [
    const Text('Analiza dokumentów', style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold)),
    const SizedBox(height: 7), const Text('Prześlij dokument PDF lub zdjęcie, aby otrzymać analizę AI.', style: TextStyle(color: AppColors.textMuted)),
    const SizedBox(height: 24),
    Container(padding: const EdgeInsets.all(24), decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(20), border: Border.all(color: AppColors.border)), child: Column(children: [const Icon(Icons.cloud_upload_outlined, size: 56, color: AppColors.cyan), const SizedBox(height: 12), const Text('PDF, PNG, JPG lub JPEG', style: TextStyle(fontWeight: FontWeight.bold)), const SizedBox(height: 5), const Text('Maksymalny rozmiar pliku: 15 MB', style: TextStyle(color: AppColors.textMuted, fontSize: 12)), const SizedBox(height: 18), SizedBox(width: double.infinity, child: FilledButton.icon(onPressed: _busy ? null : _chooseFile, style: FilledButton.styleFrom(backgroundColor: AppColors.violet, padding: const EdgeInsets.all(15)), icon: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.file_open), label: Text(_busy ? 'Analizowanie...' : 'Wybierz dokument')))])),
    if (_error != null) ...[const SizedBox(height: 14), ErrorPanel(message: _error!)],
    if (_result != null) ...[const SizedBox(height: 20), Text(_filename ?? 'Wynik analizy', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)), const SizedBox(height: 10), Container(padding: const EdgeInsets.all(16), decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(16)), child: SelectableText(_result!, style: const TextStyle(height: 1.5))), const SizedBox(height: 8), const Text('Wynik zapisano w bibliotece.', style: TextStyle(color: AppColors.textMuted, fontSize: 12))],
  ]);
}
