/// Review / edit / annotate a single captured transcript, and control its upload
/// gate (hold, delete, upload now). Editing is blocked once the transcript has
/// uploaded (view-only). Also exposes [UploadStatusBadge], reused by the home list.
library;

import 'package:flutter/material.dart';

import 'package:omi/tomi/capture/capture_service.dart';
import 'package:omi/tomi/capture/conversation_summary.dart';
import 'package:omi/tomi/capture/transcript.dart';
import 'package:omi/ui/atoms/omi_badge.dart';
import 'package:omi/ui/atoms/omi_button.dart';
import 'package:omi/utils/responsive/responsive_helper.dart';
import 'package:omi/utils/ui_guidelines.dart';

const _suggestedTags = ['meeting', 'idea', 'private', 'todo'];

class TranscriptDetailScreen extends StatefulWidget {
  const TranscriptDetailScreen({super.key, required this.service, required this.transcript});

  final CaptureService service;
  final Transcript transcript;

  @override
  State<TranscriptDetailScreen> createState() => _TranscriptDetailScreenState();
}

class _TranscriptDetailScreenState extends State<TranscriptDetailScreen> {
  late final TextEditingController _text = TextEditingController(text: _t.text);
  late final TextEditingController _note = TextEditingController(text: _t.note ?? '');
  final TextEditingController _tagInput = TextEditingController();
  late final List<String> _tags = List<String>.of(_t.tags);

  Transcript get _t => widget.transcript;
  bool get _locked => _t.status == UploadStatus.uploaded;

  @override
  void dispose() {
    _text.dispose();
    _note.dispose();
    _tagInput.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final newText = _text.text.trim();
    if (newText.isEmpty) return; // store discards empty; keep the original
    // An edit re-queues the transcript: pending + attempts reset (so an edited
    // errored one will retry on the next sweep).
    final next = _t.copyWith(
      text: newText,
      note: _note.text.trim(),
      tags: _tags,
      status: UploadStatus.pending,
      attempts: 0,
    );
    await widget.service.updateTranscript(next);
    if (mounted) Navigator.pop(context);
  }

  Future<void> _toggleHold() async {
    final held = _t.status == UploadStatus.held;
    await widget.service.updateTranscript(
      _t.copyWith(status: held ? UploadStatus.pending : UploadStatus.held),
    );
    if (mounted) Navigator.pop(context);
  }

  Future<void> _delete() async {
    if (_t.status == UploadStatus.uploaded) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Already synced'),
          content: const Text(
              'This transcript already reached Cadence. Deleting removes the local copy only.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Delete')),
          ],
        ),
      );
      if (ok != true) return;
    }
    await widget.service.deleteTranscript(_t.id);
    if (mounted) Navigator.pop(context);
  }

  Future<void> _uploadNow() async {
    await widget.service.uploadNow(_t);
    if (mounted) Navigator.pop(context);
  }

  void _addTag(String raw) {
    final tag = raw.trim().toLowerCase();
    if (tag.isEmpty || _tags.contains(tag)) return;
    setState(() => _tags.add(tag));
    _tagInput.clear();
  }

  @override
  Widget build(BuildContext context) {
    final held = _t.status == UploadStatus.held;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Transcript'),
        actions: [
          Center(child: UploadStatusBadge(status: _t.status)),
          const SizedBox(width: 12),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(AppStyles.spacingL),
        children: [
          Text('${_t.startedAt.toLocal()} · ${_t.language}',
              style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: AppStyles.spacingM),
          if (_locked)
            const Padding(
              padding: EdgeInsets.only(bottom: AppStyles.spacingS),
              child: Text(
                'Synced — view only',
                style: TextStyle(fontStyle: FontStyle.italic, color: ResponsiveHelper.textTertiary),
              ),
            ),
          TextField(
            controller: _text,
            readOnly: _locked,
            maxLines: null,
            decoration: const InputDecoration(labelText: 'Transcript'),
          ),
          const SizedBox(height: AppStyles.spacingL),
          if (extractActionItems(_t.text).isNotEmpty) ...[
            Text('Action items', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: AppStyles.spacingXS),
            for (final item in extractActionItems(_t.text))
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(top: 2, right: 8),
                      child: Icon(Icons.check_box_outline_blank,
                          size: 16, color: ResponsiveHelper.purplePrimary),
                    ),
                    Expanded(
                      child: Text(item,
                          style: const TextStyle(color: ResponsiveHelper.textSecondary, fontSize: 13)),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: AppStyles.spacingL),
          ],
          Text('Tags', style: Theme.of(context).textTheme.titleMedium),
          Wrap(
            spacing: 8,
            children: [
              for (final tag in _tags)
                InputChip(
                  label: Text(tag),
                  onDeleted: _locked ? null : () => setState(() => _tags.remove(tag)),
                ),
            ],
          ),
          if (!_locked) ...[
            Wrap(
              spacing: 8,
              children: [
                for (final s in _suggestedTags)
                  if (!_tags.contains(s)) ActionChip(label: Text('+ $s'), onPressed: () => _addTag(s)),
              ],
            ),
            TextField(
              controller: _tagInput,
              decoration: const InputDecoration(labelText: 'Add tag'),
              onSubmitted: _addTag,
            ),
          ],
          const SizedBox(height: AppStyles.spacingL),
          TextField(
            controller: _note,
            readOnly: _locked,
            maxLines: 3,
            decoration: const InputDecoration(labelText: 'Note'),
          ),
          const SizedBox(height: AppStyles.spacingXL),
          if (!_locked)
            OmiButton(label: 'Save', icon: Icons.save, onPressed: _save),
          const SizedBox(height: AppStyles.spacingS),
          if (!_locked)
            Row(
              children: [
                Expanded(
                  child: OmiButton(
                    label: held ? 'Release hold' : 'Hold',
                    icon: held ? Icons.play_arrow : Icons.pause,
                    type: OmiButtonType.neutral,
                    onPressed: _toggleHold,
                  ),
                ),
                const SizedBox(width: AppStyles.spacingS),
                Expanded(
                  child: OmiButton(
                    label: 'Upload now',
                    icon: Icons.cloud_upload,
                    onPressed: _uploadNow,
                  ),
                ),
              ],
            ),
          const SizedBox(height: AppStyles.spacingS),
          // Destructive action signals red. The shared OmiButton `text` type
          // hardcodes grey (and `ui/` atoms are read-only), so this is a local
          // red text-button. Handler is unchanged.
          TextButton.icon(
            onPressed: _delete,
            icon: const Icon(Icons.delete_outline, size: 18, color: ResponsiveHelper.errorColor),
            label: const Text('Delete', style: TextStyle(color: ResponsiveHelper.errorColor)),
          ),
        ],
      ),
    );
  }
}

/// Small colored status chip for a transcript's upload state (reused by the home list).
class UploadStatusBadge extends StatelessWidget {
  const UploadStatusBadge({super.key, required this.status});

  final UploadStatus status;

  @override
  Widget build(BuildContext context) {
    final (String label, Color color) = switch (status) {
      UploadStatus.pending => ('queued', ResponsiveHelper.textTertiary),
      UploadStatus.held => ('held', ResponsiveHelper.warningColor),
      UploadStatus.uploaded => ('synced', ResponsiveHelper.successColor),
      UploadStatus.errored => ('failed', ResponsiveHelper.errorColor),
    };
    return OmiBadge(label: label, color: color, fontSize: 12);
  }
}
