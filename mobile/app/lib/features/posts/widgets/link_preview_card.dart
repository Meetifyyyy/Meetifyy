import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../app/router/routes.dart';
import '../../../app/router/transitions/meetifyy_page.dart';
import '../../../core/media/media_image.dart';
import '../../../core/media/media_providers.dart';
import '../../../core/utils/post_links.dart';

/// Rich external link preview card (`Post.jsx` `.linkPreviewCard`).
class LinkPreviewCard extends ConsumerWidget {
  const LinkPreviewCard({
    super.key,
    required this.preview,
  });

  final PostLinkPreview preview;

  String get _domain {
    final site = preview.siteName?.trim() ?? '';
    if (site.isNotEmpty) return site;
    final uri = Uri.tryParse(preview.url);
    if (uri == null || uri.host.isEmpty) return preview.url;
    return uri.host.startsWith('www.') ? uri.host.substring(4) : uri.host;
  }

  Future<void> _open(BuildContext context) async {
    final postId = parseMeetifyyPostLink(preview.url);
    if (postId != null) {
      await context.openPage<void>(Routes.post(postId), effect: PageEffect.centre);
      return;
    }
    final uri = Uri.tryParse(preview.url);
    if (uri == null) return;
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } on Object {
      // Ignore in headless test environment.
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final loader = ref.watch(mediaLoaderProvider);
    final imageUrl = preview.image?.trim();
    final sources = (imageUrl != null && imageUrl.isNotEmpty)
        ? loader.signedSources(imageUrl)
        : const <MediaSource>[];

    final cacheW = (MediaQuery.sizeOf(context).width * MediaQuery.devicePixelRatioOf(context))
        .round()
        .clamp(1, 1600);

    return Pressable(
      onTap: () => unawaited(_open(context)),
      pressedScale: 0.99,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.bgSoft,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: colors.borderLight),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (sources.isNotEmpty)
                SizedBox(
                  height: 156,
                  child: Image(
                    image: ResizeImage.resizeIfNeeded(
                      cacheW,
                      null,
                      MediaImage(
                        ref: imageUrl!,
                        variant: 'signed',
                        sources: sources,
                        loader: loader,
                      ),
                    ),
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    errorBuilder: (_, _, _) => const SizedBox.shrink(),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        MeetifyyIcon(
                          MeetifyyIcons.externalLink,
                          size: 13,
                          color: colors.textLight,
                        ),
                        const SizedBox(width: 5),
                        Expanded(
                          child: Text(
                            _domain,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: MeetifyyFonts.interStyle(
                              size: 11.6,
                              weight: FontWeight.w600,
                              color: colors.textLight,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (preview.title.trim().isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        preview.title.trim(),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: MeetifyyFonts.interStyle(
                          size: 14,
                          weight: FontWeight.w600,
                          height: 1.35,
                          color: colors.textMain,
                        ),
                      ),
                    ],
                    if (preview.description?.trim().isNotEmpty ?? false) ...[
                      const SizedBox(height: 3),
                      Text(
                        preview.description!.trim(),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: MeetifyyFonts.interStyle(
                          size: 12.6,
                          height: 1.4,
                          color: colors.textMuted,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
