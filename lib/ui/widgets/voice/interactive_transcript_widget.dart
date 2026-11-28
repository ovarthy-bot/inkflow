import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../../data/models/inknote_model.dart';

/// Zaman damgalı transkripti gösterir. Bir cümleye dokunmak [onSegmentTap]
/// üzerinden oynatıcıyı o saniyeye atlatır; [positionStream] üzerinden gelen
/// anlık konuma göre aktif cümle vurgulanır. Bir cümleye uzun basmak sadece
/// o satırın metnini panoya kopyalar (madde 10) — not içeriğini değiştirmediği
/// için undo/redo geçmişine eklenmez.
class InteractiveTranscriptWidget extends StatelessWidget {
  final List<TranscriptSegment> segments;
  final Stream<Duration> positionStream;
  final ValueChanged<TranscriptSegment> onSegmentTap;

  const InteractiveTranscriptWidget({
    super.key,
    required this.segments,
    required this.positionStream,
    required this.onSegmentTap,
  });

  void _copySegment(BuildContext context, TranscriptSegment segment) {
    Clipboard.setData(ClipboardData(text: segment.text));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Kopyalandı'),
        duration: Duration(seconds: 1),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<Duration>(
      stream: positionStream,
      builder: (context, snapshot) {
        final positionSec =
            (snapshot.data ?? Duration.zero).inMilliseconds / 1000.0;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final segment in segments)
              _SegmentText(
                segment: segment,
                isActive:
                    positionSec >= segment.start && positionSec < segment.end,
                onTap: () => onSegmentTap(segment),
                onLongPress: () => _copySegment(context, segment),
              ),
          ],
        );
      },
    );
  }
}

class _SegmentText extends StatelessWidget {
  final TranscriptSegment segment;
  final bool isActive;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  const _SegmentText({
    required this.segment,
    required this.isActive,
    required this.onTap,
    required this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        width: double.infinity,
        margin: const EdgeInsets.symmetric(vertical: 1),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: isActive ? colorScheme.primaryContainer : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          segment.text,
          style: TextStyle(
            color: isActive ? colorScheme.onPrimaryContainer : null,
            fontWeight: isActive ? FontWeight.w600 : FontWeight.normal,
          ),
        ),
      ),
    );
  }
}
