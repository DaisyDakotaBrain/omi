/// A tight Omi-look card for one captured transcript in the recent-captures
/// list: a `relative-time · language` meta row with the upload-status badge,
/// a 2-line preview, and (if any) muted-purple tag chips. Tap opens the detail
/// screen. Pure presentation — all state lives in [CaptureService].
library;

import 'package:flutter/material.dart';

import 'package:omi/tomi/capture/conversation_summary.dart';
import 'package:omi/tomi/capture/relative_time.dart';
import 'package:omi/tomi/capture/transcript.dart';
import 'package:omi/tomi/capture/transcript_detail_screen.dart';
import 'package:omi/utils/responsive/responsive_helper.dart';
import 'package:omi/utils/ui_guidelines.dart';

class TranscriptCard extends StatelessWidget {
  const TranscriptCard({super.key, required this.transcript, required this.onTap});

  final Transcript transcript;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = transcript;
    final meta = '${relativeTime(t.startedAt.toLocal(), DateTime.now())} · ${t.language}';
    return Material(
      color: ResponsiveHelper.backgroundSecondary,
      borderRadius: BorderRadius.circular(AppStyles.radiusLarge),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppStyles.radiusLarge),
        child: Padding(
          padding: const EdgeInsets.all(AppStyles.spacingM),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      meta,
                      style: const TextStyle(color: ResponsiveHelper.textTertiary, fontSize: 11),
                    ),
                  ),
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 200),
                    child: UploadStatusBadge(key: ValueKey(t.status), status: t.status),
                  ),
                ],
              ),
              const SizedBox(height: AppStyles.spacingXS),
              Text(
                transcriptTitle(t.text),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    color: ResponsiveHelper.textPrimary, fontSize: 14, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 2),
              Text(
                t.text,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: ResponsiveHelper.textTertiary, fontSize: 12, height: 1.35),
              ),
              if (t.tags.isNotEmpty) ...[
                const SizedBox(height: AppStyles.spacingS),
                Wrap(
                  spacing: AppStyles.spacingXS,
                  runSpacing: AppStyles.spacingXS,
                  children: [for (final tag in t.tags) _TagChip(tag)],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _TagChip extends StatelessWidget {
  const _TagChip(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppStyles.spacingS, vertical: 1),
      decoration: BoxDecoration(
        color: ResponsiveHelper.purplePrimary.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(AppStyles.radiusSmall),
      ),
      child: Text(
        label,
        style: const TextStyle(color: ResponsiveHelper.purplePrimary, fontSize: 10),
      ),
    );
  }
}
