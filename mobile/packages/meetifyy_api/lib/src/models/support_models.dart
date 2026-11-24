import 'package:meta/meta.dart';

import '../transport/json_reader.dart';

/// A support ticket category (`GET /api/support/meta`).
@immutable
class SupportCategory {
  const SupportCategory({required this.value, required this.label});

  factory SupportCategory.fromJson(Object? data) {
    final map = JsonReader.map(data, 'supportCategory');
    return SupportCategory(
      value: JsonReader.requireString(map, 'value'),
      label: JsonReader.requireString(map, 'label'),
    );
  }

  final String value;
  final String label;
}

/// Attachment limits returned by `GET /api/support/meta`.
@immutable
class SupportAttachmentLimits {
  const SupportAttachmentLimits({
    this.maxFiles = 5,
    this.maxBytesPerFile = 10 * 1024 * 1024,
    this.allowedMimeTypes = const <String>[
      'image/png',
      'image/jpeg',
      'image/webp',
      'image/gif',
    ],
  });

  factory SupportAttachmentLimits.fromJson(Object? data) {
    final map = JsonReader.mapOrNull(data) ?? const <String, Object?>{};
    final rawTypes = map['allowedMimeTypes'] as List<Object?>?;
    return SupportAttachmentLimits(
      maxFiles: JsonReader.intOrNull(map, 'maxFiles') ?? 5,
      maxBytesPerFile: JsonReader.intOrNull(map, 'maxBytesPerFile') ?? 10 * 1024 * 1024,
      allowedMimeTypes: rawTypes != null
          ? List.unmodifiable([for (final t in rawTypes) if (t is String) t])
          : const <String>['image/png', 'image/jpeg', 'image/webp', 'image/gif'],
    );
  }

  final int maxFiles;
  final int maxBytesPerFile;
  final List<String> allowedMimeTypes;

  List<String> get imageMimeTypes {
    final filtered = [
      for (final type in allowedMimeTypes)
        if (type.startsWith('image/')) type,
    ];
    return filtered.isNotEmpty
        ? filtered
        : const <String>['image/png', 'image/jpeg', 'image/webp', 'image/gif'];
  }
}

/// Metadata for the support request form (`GET /api/support/meta`).
@immutable
class SupportFormMeta {
  const SupportFormMeta({
    required this.categories,
    this.attachments = const SupportAttachmentLimits(),
  });

  factory SupportFormMeta.fromJson(Object? data) {
    final map = JsonReader.mapOrNull(data) ?? const <String, Object?>{};
    final rawCats = map['categories'] as List<Object?>? ?? const <Object?>[];
    return SupportFormMeta(
      categories: List.unmodifiable([
        for (final item in rawCats)
          if (JsonReader.mapOrNull(item) != null) SupportCategory.fromJson(item),
      ]),
      attachments: SupportAttachmentLimits.fromJson(map['attachments']),
    );
  }

  final List<SupportCategory> categories;
  final SupportAttachmentLimits attachments;
}

/// A published help centre FAQ article (`GET /api/support/help`).
@immutable
class HelpArticle {
  const HelpArticle({
    required this.id,
    required this.slug,
    required this.question,
    this.summary = '',
    this.body = '',
    this.isFeatured = false,
    this.categorySlug,
    this.categoryTitle,
  });

  factory HelpArticle.fromJson(Object? data) {
    final map = JsonReader.map(data, 'helpArticle');
    return HelpArticle(
      id: JsonReader.stringOrNull(map, 'id') ?? '',
      slug: JsonReader.requireString(map, 'slug'),
      question: JsonReader.stringOrNull(map, 'question') ?? '',
      summary: JsonReader.stringOrNull(map, 'summary') ?? '',
      body: JsonReader.stringOrNull(map, 'body') ?? '',
      isFeatured: JsonReader.boolOr(map, 'isFeatured', false),
      categorySlug: JsonReader.stringOrNull(map, 'categorySlug'),
      categoryTitle: JsonReader.stringOrNull(map, 'categoryTitle'),
    );
  }

  final String id;
  final String slug;
  final String question;
  final String summary;
  final String body;
  final bool isFeatured;
  final String? categorySlug;
  final String? categoryTitle;
}

/// A help centre category containing published articles.
@immutable
class HelpCategory {
  const HelpCategory({
    required this.id,
    required this.slug,
    required this.title,
    this.description = '',
    this.icon,
    this.articles = const <HelpArticle>[],
  });

  factory HelpCategory.fromJson(Object? data) {
    final map = JsonReader.map(data, 'helpCategory');
    final rawArticles = map['articles'] as List<Object?>? ?? const <Object?>[];
    return HelpCategory(
      id: JsonReader.stringOrNull(map, 'id') ?? '',
      slug: JsonReader.stringOrNull(map, 'slug') ?? '',
      title: JsonReader.stringOrNull(map, 'title') ?? '',
      description: JsonReader.stringOrNull(map, 'description') ?? '',
      icon: JsonReader.stringOrNull(map, 'icon'),
      articles: List.unmodifiable([
        for (final item in rawArticles)
          if (JsonReader.mapOrNull(item) != null) HelpArticle.fromJson(item),
      ]),
    );
  }

  final String id;
  final String slug;
  final String title;
  final String description;
  final String? icon;
  final List<HelpArticle> articles;
}

/// Full help centre payload (`GET /api/support/help`).
@immutable
class HelpCentreData {
  const HelpCentreData({
    this.categories = const <HelpCategory>[],
    this.featured = const <HelpArticle>[],
  });

  factory HelpCentreData.fromJson(Object? data) {
    final map = JsonReader.mapOrNull(data) ?? const <String, Object?>{};
    final rawCats = map['categories'] as List<Object?>? ?? const <Object?>[];
    final rawFeatured = map['featured'] as List<Object?>? ?? const <Object?>[];
    return HelpCentreData(
      categories: List.unmodifiable([
        for (final item in rawCats)
          if (JsonReader.mapOrNull(item) != null) HelpCategory.fromJson(item),
      ]),
      featured: List.unmodifiable([
        for (final item in rawFeatured)
          if (JsonReader.mapOrNull(item) != null) HelpArticle.fromJson(item),
      ]),
    );
  }

  final List<HelpCategory> categories;
  final List<HelpArticle> featured;

  Map<String, HelpArticle> get articlesBySlug {
    final map = <String, HelpArticle>{};
    for (final category in categories) {
      for (final article in category.articles) {
        map[article.slug] = article;
      }
    }
    for (final article in featured) {
      map.putIfAbsent(article.slug, () => article);
    }
    return map;
  }
}

/// An uploaded support attachment (`POST /api/support/attachments`).
@immutable
class UploadedSupportAttachment {
  const UploadedSupportAttachment({
    required this.key,
    required this.filename,
    this.mediaId,
    this.mimeType,
    this.size = 0,
  });

  factory UploadedSupportAttachment.fromJson(Object? data) {
    final map = JsonReader.map(data, 'supportAttachment');
    return UploadedSupportAttachment(
      key: JsonReader.requireString(map, 'key'),
      mediaId: JsonReader.stringOrNull(map, 'mediaId'),
      filename: JsonReader.stringOrNull(map, 'filename') ?? 'attachment.jpg',
      mimeType: JsonReader.stringOrNull(map, 'mimeType'),
      size: JsonReader.intOrNull(map, 'size') ?? 0,
    );
  }

  final String key;
  final String? mediaId;
  final String filename;
  final String? mimeType;
  final int size;
}

/// Confirmation after creating a support request (`POST /api/support/requests*`).
@immutable
class SupportSubmitResult {
  const SupportSubmitResult({
    required this.ticketNumber,
    this.type = 'PROBLEM',
    this.status = 'OPEN',
    this.createdAt,
    this.redactedSensitiveContent = false,
  });

  factory SupportSubmitResult.fromJson(Object? data) {
    final map = JsonReader.mapOrNull(data) ?? const <String, Object?>{};
    return SupportSubmitResult(
      ticketNumber: JsonReader.stringOrNull(map, 'ticketNumber') ?? '',
      type: JsonReader.stringOrNull(map, 'type') ?? 'PROBLEM',
      status: JsonReader.stringOrNull(map, 'status') ?? 'OPEN',
      createdAt: DateTime.tryParse(JsonReader.stringOrNull(map, 'createdAt') ?? ''),
      redactedSensitiveContent: JsonReader.boolOr(map, 'redactedSensitiveContent', false),
    );
  }

  final String ticketNumber;
  final String type;
  final String status;
  final DateTime? createdAt;
  final bool redactedSensitiveContent;
}

/// A summary row in `GET /api/support/requests/mine`.
@immutable
class SupportRequestSummary {
  const SupportRequestSummary({
    required this.ticketNumber,
    required this.type,
    required this.subject,
    required this.category,
    required this.categoryLabel,
    required this.status,
    this.createdAt,
    this.updatedAt,
  });

  factory SupportRequestSummary.fromJson(Object? data) {
    final map = JsonReader.map(data, 'supportRequestSummary');
    return SupportRequestSummary(
      ticketNumber: JsonReader.requireString(map, 'ticketNumber'),
      type: JsonReader.stringOrNull(map, 'type') ?? 'PROBLEM',
      subject: JsonReader.stringOrNull(map, 'subject') ?? '',
      category: JsonReader.stringOrNull(map, 'category') ?? 'OTHER',
      categoryLabel: JsonReader.stringOrNull(map, 'categoryLabel') ?? 'Other',
      status: JsonReader.stringOrNull(map, 'status') ?? 'OPEN',
      createdAt: DateTime.tryParse(JsonReader.stringOrNull(map, 'createdAt') ?? ''),
      updatedAt: DateTime.tryParse(JsonReader.stringOrNull(map, 'updatedAt') ?? ''),
    );
  }

  final String ticketNumber;
  final String type;
  final String subject;
  final String category;
  final String categoryLabel;
  final String status;
  final DateTime? createdAt;
  final DateTime? updatedAt;
}

/// A message inside `GET /api/support/requests/mine/:ticketNumber`.
@immutable
class SupportMessage {
  const SupportMessage({
    required this.id,
    required this.from,
    required this.body,
    this.createdAt,
  });

  factory SupportMessage.fromJson(Object? data) {
    final map = JsonReader.map(data, 'supportMessage');
    return SupportMessage(
      id: JsonReader.stringOrNull(map, 'id') ?? '',
      from: JsonReader.stringOrNull(map, 'from') ?? 'SYSTEM',
      body: JsonReader.stringOrNull(map, 'body') ?? '',
      createdAt: DateTime.tryParse(JsonReader.stringOrNull(map, 'createdAt') ?? ''),
    );
  }

  final String id;

  /// `'USER'`, `'ADMIN'`, or `'SYSTEM'`.
  final String from;
  final String body;
  final DateTime? createdAt;
}

/// Full ticket detail (`GET /api/support/requests/mine/:ticketNumber`).
@immutable
class SupportRequestDetail {
  const SupportRequestDetail({
    required this.ticketNumber,
    required this.type,
    required this.subject,
    required this.category,
    required this.categoryLabel,
    required this.status,
    required this.description,
    this.createdAt,
    this.updatedAt,
    this.resolvedAt,
    this.messages = const <SupportMessage>[],
  });

  factory SupportRequestDetail.fromJson(Object? data) {
    final map = JsonReader.map(data, 'supportRequestDetail');
    final rawMsgs = map['messages'] as List<Object?>? ?? const <Object?>[];
    return SupportRequestDetail(
      ticketNumber: JsonReader.requireString(map, 'ticketNumber'),
      type: JsonReader.stringOrNull(map, 'type') ?? 'PROBLEM',
      subject: JsonReader.stringOrNull(map, 'subject') ?? '',
      category: JsonReader.stringOrNull(map, 'category') ?? 'OTHER',
      categoryLabel: JsonReader.stringOrNull(map, 'categoryLabel') ?? 'Other',
      status: JsonReader.stringOrNull(map, 'status') ?? 'OPEN',
      description: JsonReader.stringOrNull(map, 'description') ?? '',
      createdAt: DateTime.tryParse(JsonReader.stringOrNull(map, 'createdAt') ?? ''),
      updatedAt: DateTime.tryParse(JsonReader.stringOrNull(map, 'updatedAt') ?? ''),
      resolvedAt: DateTime.tryParse(JsonReader.stringOrNull(map, 'resolvedAt') ?? ''),
      messages: List.unmodifiable([
        for (final item in rawMsgs)
          if (JsonReader.mapOrNull(item) != null) SupportMessage.fromJson(item),
      ]),
    );
  }

  final String ticketNumber;
  final String type;
  final String subject;
  final String category;
  final String categoryLabel;
  final String status;
  final String description;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final DateTime? resolvedAt;
  final List<SupportMessage> messages;
}

/// Response from `GET /health`.
@immutable
class ServiceHealth {
  const ServiceHealth({
    required this.status,
    this.commit,
    this.timestamp,
  });

  factory ServiceHealth.fromJson(Object? data) {
    final map = JsonReader.mapOrNull(data) ?? const <String, Object?>{};
    return ServiceHealth(
      status: JsonReader.stringOrNull(map, 'status') ?? 'ok',
      commit: JsonReader.stringOrNull(map, 'commit'),
      timestamp: DateTime.tryParse(JsonReader.stringOrNull(map, 'timestamp') ?? ''),
    );
  }

  final String status;
  final String? commit;
  final DateTime? timestamp;

  bool get isHealthy => status.toLowerCase() == 'ok';
}
