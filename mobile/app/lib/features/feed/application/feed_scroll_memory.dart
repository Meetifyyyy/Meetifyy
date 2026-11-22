import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Remembers the Home feed's vertical scroll offset across tab switches and
/// route pushes (`features/feed/utils/feedScrollMemory.js`).
class FeedScrollMemory {
  double _lastOffset = 0;

  double get lastOffset => _lastOffset;

  void record(double offset) {
    _lastOffset = offset < 0 ? 0 : offset;
  }

  void reset() {
    _lastOffset = 0;
  }
}

final feedScrollMemoryProvider =
    Provider<FeedScrollMemory>((ref) => FeedScrollMemory());

/// Wraps a feed item and fires [onViewed] once the widget has remained mounted
/// on screen for at least [dwellDuration] (600 ms, matching `useViewedPosts.js`).
class ViewedPostDetector extends StatefulWidget {
  const ViewedPostDetector({
    super.key,
    required this.postId,
    required this.onViewed,
    required this.child,
    this.dwellDuration = const Duration(milliseconds: 600),
  });

  final String postId;
  final ValueChanged<String> onViewed;
  final Widget child;
  final Duration dwellDuration;

  @override
  State<ViewedPostDetector> createState() => _ViewedPostDetectorState();
}

class _ViewedPostDetectorState extends State<ViewedPostDetector> {
  Timer? _timer;
  bool _reported = false;

  @override
  void initState() {
    super.initState();
    _arm();
  }

  @override
  void didUpdateWidget(covariant ViewedPostDetector oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.postId != widget.postId) {
      _reported = false;
      _arm();
    }
  }

  void _arm() {
    _timer?.cancel();
    _timer = Timer(widget.dwellDuration, () {
      if (!mounted || _reported) return;
      _reported = true;
      widget.onViewed(widget.postId);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
