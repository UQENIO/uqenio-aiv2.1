class AppAsset {
  const AppAsset({
    required this.id,
    required this.kind,
    required this.title,
    this.mimeType,
    this.createdAt,
    this.url,
    this.contentBase64,
    this.textContent,
  });

  final String id;
  final String kind;
  final String title;
  final String? mimeType;
  final DateTime? createdAt;
  final String? url;
  final String? contentBase64;
  final String? textContent;

  factory AppAsset.fromJson(Map<String, dynamic> json) => AppAsset(
        id: (json['id'] ?? '').toString(),
        kind: (json['kind'] ?? 'document').toString(),
        title: (json['title'] ?? 'Bez nazwy').toString(),
        mimeType: json['mime_type']?.toString(),
        createdAt: DateTime.tryParse((json['created_at'] ?? '').toString()),
        url: (json['url'] ?? json['download_url'])?.toString(),
        contentBase64: (json['content_base64'] ?? json['b64_json'])?.toString(),
        textContent: (json['text_content'] ?? json['text'] ?? json['analysis'])?.toString(),
      );
}
