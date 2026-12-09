import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:flutter_tts/flutter_tts.dart';
import 'package:url_launcher/url_launcher.dart';
import '../core/app_theme.dart';
import '../models/chat_message.dart';
import '../services/uqenio_api.dart';
import '../widgets/brand_header.dart';

class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key, required this.api, this.conversationId, this.initialTitle});
  final UqenioApi api;
  final String? conversationId;
  final String? initialTitle;
  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final List<ChatMessage> _messages = [];
  final stt.SpeechToText _speech = stt.SpeechToText();
  final FlutterTts _tts = FlutterTts();
  String _model = 'auto';
  bool _webSearch = false;
  bool _listening = false;
  List<Map<String, dynamic>> _availableModels = const [];
  String? _conversationId;
  bool _busy = false;
  bool _loading = false;
  String? _error;
  String? _pendingPrompt;
  String? _pendingAnswer;
  bool _pendingUserSaved = false;
  String? _pendingUserMessageId;
  String? _pendingAssistantMessageId;

  @override
  void initState() {
    super.initState();
    _conversationId = widget.conversationId;
    _loadModels();
    if (_conversationId != null) _loadConversation();
  }

  Future<void> _loadModels() async {
    try {
      final models = await widget.api.models();
      if (mounted) setState(() => _availableModels = models);
    } catch (_) {
      // Keep AUTO available; server will return a useful error if not configured.
    }
  }

  Future<void> _toggleVoice() async {
    if (_listening) {
      await _speech.stop();
      if (mounted) setState(() => _listening = false);
      return;
    }
    final available = await _speech.initialize(
      onStatus: (status) { if (mounted && status == 'notListening') setState(() => _listening = false); },
      onError: (error) { if (mounted) { setState(() => _listening = false); ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Rozpoznawanie mowy: ${error.errorMsg}'))); } },
    );
    if (!available) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Rozpoznawanie mowy nie jest dostępne. Sprawdź uprawnienie mikrofonu.')));
      return;
    }
    if (mounted) setState(() => _listening = true);
    await _speech.listen(
      localeId: 'pl_PL',
      onResult: (result) {
        if (!mounted) return;
        setState(() => _input.text = result.recognizedWords);
      },
    );
  }

  Future<void> _loadConversation() async {
    setState(() { _loading = true; _error = null; });
    try { final messages = await widget.api.conversationMessages(_conversationId!); if (mounted) setState(() { _messages..clear()..addAll(messages); }); }
    catch (e) { if (mounted) setState(() => _error = e.toString()); }
    finally { if (mounted) setState(() => _loading = false); }
  }

  Future<void> _send([String? preset]) async {
    final prompt = (preset ?? _input.text).trim();
    if (prompt.isEmpty || _busy) return;
    _input.clear();
    setState(() {
      _messages.add(ChatMessage(role: 'user', content: prompt, createdAt: DateTime.now()));
      _pendingPrompt = prompt;
      _pendingAnswer = null;
      _pendingUserSaved = false;
      _pendingUserMessageId = UqenioApi.newMessageId();
      _pendingAssistantMessageId = UqenioApi.newMessageId();
      _busy = true;
      _error = null;
    });
    _scrollToBottom();
    await _completePending();
  }

  Future<void> _retry() async {
    if (_busy || _pendingPrompt == null) return;
    setState(() { _busy = true; _error = null; });
    await _completePending();
  }

  Future<void> _completePending() async {
    final prompt = _pendingPrompt;
    if (prompt == null) return;
    try {
      _conversationId ??= (await widget.api.createConversation(
        prompt.length > 45 ? 'Nowa rozmowa' : prompt,
      ))['id']?.toString();
      if (_conversationId == null || _conversationId!.isEmpty) {
        throw const ApiException('Serwer nie zwrócił identyfikatora rozmowy.');
      }
      if (!_pendingUserSaved) {
        await widget.api.saveMessage(_conversationId!, 'user', prompt, messageId: _pendingUserMessageId);
        _pendingUserSaved = true;
      }
      if (_pendingAnswer == null) {
        final priorMessages = _messages.length > 1
            ? _messages.sublist(0, _messages.length - 1)
            : const <ChatMessage>[];
        _pendingAnswer = await widget.api.chat(
          prompt,
          history: List<ChatMessage>.unmodifiable(priorMessages),
          conversationId: _conversationId,
          model: _model,
          webSearch: _webSearch,
        );
      }
      await widget.api.saveMessage(_conversationId!, 'assistant', _pendingAnswer!, messageId: _pendingAssistantMessageId);
      if (!mounted) return;
      setState(() {
        _messages.add(ChatMessage(role: 'assistant', content: _pendingAnswer!, createdAt: DateTime.now()));
        _pendingPrompt = null;
        _pendingAnswer = null;
        _pendingUserSaved = false;
        _pendingUserMessageId = null;
        _pendingAssistantMessageId = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        _scrollToBottom();
      }
    }
  }

  void _scrollToBottom() { WidgetsBinding.instance.addPostFrameCallback((_) { if (_scroll.hasClients) _scroll.animateTo(_scroll.position.maxScrollExtent, duration: const Duration(milliseconds: 250), curve: Curves.easeOut); }); }

  @override
  void dispose() { _speech.cancel(); _tts.stop(); _input.dispose(); _scroll.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) => Column(children: [
    Expanded(child: _loading ? const Center(child: CircularProgressIndicator()) : _messages.isEmpty ? _welcome() : ListView.builder(controller: _scroll, padding: const EdgeInsets.fromLTRB(14, 12, 14, 18), itemCount: _messages.length + (_busy ? 1 : 0), itemBuilder: (context, index) {
      if (index == _messages.length) return const Align(alignment: Alignment.centerLeft, child: Padding(padding: EdgeInsets.all(12), child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))));
      return _messageBubble(_messages[index]);
    })),
    if (_error != null) Padding(padding: const EdgeInsets.fromLTRB(12, 0, 12, 8), child: ErrorPanel(message: _error!, onRetry: _pendingPrompt != null ? _retry : (_conversationId != null ? _loadConversation : null))),
    Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
      child: Row(children: [
        Expanded(child: DropdownButtonFormField<String>(
          value: _model,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Model AI', isDense: true, contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 9)),
          items: [
            const DropdownMenuItem(value: 'auto', child: Text('AUTO — dobór automatyczny')),
            ..._availableModels.map((m) => DropdownMenuItem(
              value: m['id'].toString(),
              child: Text(m['label']?.toString() ?? m['id'].toString(), overflow: TextOverflow.ellipsis),
            )),
          ],
          onChanged: _busy ? null : (v) { if (v != null) setState(() => _model = v); },
        )),
        const SizedBox(width: 10),
        FilterChip(label: const Text('Internet'), selected: _webSearch, onSelected: _busy ? null : (v) => setState(() => _webSearch = v)),
      ]),
    ),
    SafeArea(top: false, child: Padding(padding: const EdgeInsets.fromLTRB(12, 7, 12, 10), child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
      IconButton(
        tooltip: _listening ? 'Zatrzymaj nasłuchiwanie' : 'Wpisz głosem',
        onPressed: (_busy || _loading) ? null : _toggleVoice,
        icon: Icon(_listening ? Icons.mic : Icons.mic_none, color: _listening ? Colors.redAccent : null),
      ),
      Expanded(child: TextField(controller: _input, enabled: !_busy && !_loading && _pendingPrompt == null, minLines: 1, maxLines: 5, textInputAction: TextInputAction.newline, decoration: const InputDecoration(hintText: 'Napisz wiadomość...', contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 13)))),
      const SizedBox(width: 8),
      IconButton.filled(onPressed: (_busy || _loading || _pendingPrompt != null) ? null : () => _send(), style: IconButton.styleFrom(backgroundColor: AppColors.violet, fixedSize: const Size(50, 50)), icon: const Icon(Icons.arrow_upward_rounded)),
    ]))),
  ]);


  Widget _welcome() => Center(child: SingleChildScrollView(padding: const EdgeInsets.all(24), child: Column(mainAxisSize: MainAxisSize.min, children: [
    const BrandHeader(subtitle: 'Twój asystent do pracy, pomysłów i codziennych zadań'),
    const SizedBox(height: 28),
    Wrap(spacing: 9, runSpacing: 9, alignment: WrapAlignment.center, children: [
      _suggestion('Napisz reklamę', 'Napisz profesjonalną reklamę mojej firmy.'),
      _suggestion('Przeanalizuj dokument', 'Pomóż mi przeanalizować dokument.'),
      _suggestion('Pomysł na biznes', 'Przeanalizuj pomysł na nowy biznes.'),
      _suggestion('Wyjaśnij technologię', 'Wyjaśnij mi dokładnie, jak działa wybrana technologia.'),
    ]),
  ])));

  Widget _suggestion(String label, String prompt) => ActionChip(label: Text(label), onPressed: _busy ? null : () => _send(prompt), backgroundColor: AppColors.surface2, side: BorderSide.none);

  Widget _messageBubble(ChatMessage message) => Align(
    alignment: message.isUser ? Alignment.centerRight : Alignment.centerLeft,
    child: Container(
      constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * .88),
      margin: const EdgeInsets.only(bottom: 12), padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: message.isUser ? const Color(0xFF49318A) : AppColors.surface, borderRadius: BorderRadius.circular(17), border: Border.all(color: AppColors.border.withValues(alpha: .5))),
      child: message.isUser
          ? SelectableText(message.content, style: const TextStyle(height: 1.45))
          : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              MarkdownBody(data: message.content, selectable: true, onTapLink: (text, href, title) { if (href != null) launchUrl(Uri.parse(href), mode: LaunchMode.externalApplication); }, styleSheet: MarkdownStyleSheet.fromTheme(Theme.of(context)).copyWith(p: const TextStyle(height: 1.5, color: Colors.white))),
              Align(alignment: Alignment.centerRight, child: IconButton(
                tooltip: 'Odczytaj odpowiedź',
                visualDensity: VisualDensity.compact,
                onPressed: () async {
                  await _tts.setLanguage('pl-PL');
                  await _tts.speak(message.content);
                },
                icon: const Icon(Icons.volume_up_outlined, size: 19),
              )),
            ]),
    ),
  );
}
