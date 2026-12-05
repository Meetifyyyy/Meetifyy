import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../shared/media/viewer/media_viewer_sheet.dart';
import '../application/conversation_media_controller.dart';
import '../widgets/chat_media_widgets.dart';
import '../../../shared/errors/load_failed_state.dart';

/// Chronological 3-column photo & video gallery for a conversation (`ChatGalleryPage.jsx`).
class ChatGalleryScreen extends ConsumerStatefulWidget {
  const ChatGalleryScreen({
    super.key,
    required this.conversationId,
    required this.chatTitle,
    required this.onBack,
  });

  final String conversationId;
  final String chatTitle;
  final VoidCallback onBack;

  @override
  ConsumerState<ChatGalleryScreen> createState() => _ChatGalleryScreenState();
}

class _ChatGalleryScreenState extends ConsumerState<ChatGalleryScreen> {
  final ScrollController _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final pos = _scroll.position;
    if (pos.maxScrollExtent - pos.pixels <= 360) {
      unawaited(
        ref.read(conversationMediaProvider(widget.conversationId).notifier).loadMore(),
      );
    }
  }

  @override
  void dispose() {
    _scroll
      ..removeListener(_onScroll)
      ..dispose();
    super.dispose();
  }

  void _openItem(List<ConversationMediaItem> items, int index) {
    final viewerItems = <PostMediaItem>[
      for (final item in items)
        PostMediaItem(
          rawSrc: item.mediaUrl,
          type: item.isVideo ? 'video' : 'image',
          poster: sanitizeVideoPosterUrl(item.thumbnailUrl, item.mediaUrl),
          width: item.width,
          height: item.height,
        ),
    ];
    unawaited(
      showMediaViewer(
        context: context,
        items: viewerItems,
        initialIndex: index,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final padding = MediaQuery.paddingOf(context);
    final state = ref.watch(conversationMediaProvider(widget.conversationId));
    final notifier =
        ref.read(conversationMediaProvider(widget.conversationId).notifier);
    final itemKeys = <String>[];
    final indexByKey = <String, int>{};
    final seenCounts = <String, int>{};
    for (var i = 0; i < state.items.length; i++) {
      final url = state.items[i].mediaUrl;
      final n = seenCounts[url] ?? 0;
      seenCounts[url] = n + 1;
      final k = '$url#$n';
      itemKeys.add(k);
      indexByKey[k] = i;
    }

    return ColoredBox(
      color: colors.surfaceScreenCompact,
      child: Column(
        children: [
          Container(
            color: colors.surfaceScreenCompact,
            padding: EdgeInsets.fromLTRB(
              10 + padding.left,
              padding.top + 8,
              10 + padding.right,
              10,
            ),
            child: Row(
              children: [
                Pressable(
                  onTap: widget.onBack,
                  semanticLabel: 'Back to details',
                  pressedScale: 0.94,
                  child: SizedBox.square(
                    dimension: 36,
                    child: GlassSurface(
                      shape: GlassShape.circle,
                      child: Center(
                        child: MeetifyyIcon(
                          MeetifyyIcons.chevronLeft,
                          size: 20,
                          color: colors.textMain,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Text(
                        'Media',
                        style: MeetifyyFonts.interStyle(
                          size: 17,
                          weight: FontWeight.w700,
                          color: colors.textMain,
                        ),
                      ),
                      Text(
                        widget.chatTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MeetifyyFonts.interStyle(
                          size: 12,
                          color: colors.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox.square(dimension: 42),
              ],
            ),
          ),
          Expanded(
            child: state.loading && state.items.isEmpty
                ? const Center(child: MeetifyySpinner(size: 28))
                : state.error != null && state.items.isEmpty
                    ? LoadFailed(
                        error: state.errorIsConnection ? const NetworkFailure('offline') : state.error,
                        offlineMessage: 'Shared media will load when you are back online.',
                        title: 'Could not load shared media',
                        message: state.error!,
                        onRetry: notifier.refresh,
                      )
                    : state.items.isEmpty
                        ? const EmptyState(
                            icon: MeetifyyIcons.imageIcon,
                            title: 'No media shared yet',
                            message:
                                'Photos and videos sent in this conversation will appear here.',
                          )
                        : GridView.custom(
                            controller: _scroll,
                            padding: EdgeInsets.fromLTRB(
                              12 + padding.left,
                              12,
                              12 + padding.right,
                              24 + padding.bottom,
                            ),
                            gridDelegate:
                                const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 3,
                              crossAxisSpacing: 8,
                              mainAxisSpacing: 8,
                            ),
                            childrenDelegate: SliverChildBuilderDelegate(
                              (context, index) {
                                if (index >= state.items.length) {
                                  return const Center(
                                    key: ValueKey('gallery_loading_more'),
                                    child: MeetifyySpinner(size: 20),
                                  );
                                }
                                final item = state.items[index];
                                return _GalleryTile(
                                  key: ValueKey(itemKeys[index]),
                                  item: item,
                                  onTap: () => _openItem(state.items, index),
                                );
                              },
                              childCount: state.items.length +
                                  (state.loadingMore ? 1 : 0),
                              addAutomaticKeepAlives: false,
                              findChildIndexCallback: (key) {
                                if (key is ValueKey<String>) {
                                  if (key.value == 'gallery_loading_more' &&
                                      state.loadingMore) {
                                    return state.items.length;
                                  }
                                  return indexByKey[key.value];
                                }
                                return null;
                              },
                            ),
                          ),
          ),
        ],
      ),
    );
  }
}

class _GalleryTile extends ConsumerWidget {
  const _GalleryTile({
    super.key,
    required this.item,
    required this.onTap,
  });

  final ConversationMediaItem item;
  final VoidCallback onTap;

  static String _formatSec(double? sec) {
    final s = (sec ?? 0).round();
    if (s <= 0) return '0:00';
    final mins = s ~/ 60;
    final rem = (s % 60).toString().padLeft(2, '0');
    return '$mins:$rem';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;

    return Pressable(
      onTap: onTap,
      semanticLabel: item.isVideo ? 'Shared video' : 'Shared photo',
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Container(
          color: colors.bgSoft,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (item.isVideo)
                ChatVideoPosterImage(
                  mediaUrl: item.mediaUrl,
                  thumbnailUrl: item.thumbnailUrl,
                  compactUnavailable: true,
                  maxDecodeDimension: 360,
                )
              else
                SignedChatImage(
                  primaryRef: item.thumbnailUrl,
                  fallbackRef: item.mediaUrl,
                  variant: 'chat-gallery',
                  compactUnavailable: true,
                  maxDecodeDimension: 360,
                ),
              if (item.isVideo) ...[
                Center(
                  child: Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: const Color.fromRGBO(0, 0, 0, 0.58),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: const Color.fromRGBO(255, 255, 255, 0.35),
                      ),
                    ),
                    child: const Center(
                      child: MeetifyyIcon(
                        MeetifyyIcons.play,
                        size: 16,
                        color: Color(0xFFFFFFFF),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  right: 6,
                  bottom: 6,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: const Color.fromRGBO(0, 0, 0, 0.65),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      _formatSec(item.duration),
                      style: MeetifyyFonts.interStyle(
                        size: 10.5,
                        weight: FontWeight.w600,
                        color: const Color(0xFFFFFFFF),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
