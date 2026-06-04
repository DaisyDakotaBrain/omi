/// Review / edit / annotate a single captured transcript, and control its upload
/// gate (hold, delete, upload now). Editing is blocked once the transcript has
/// uploaded (view-only). Also exposes [UploadStatusBadge], reused by the home list.
library;

import 'package:flutter/material.dart';

import 'package:omi/tomi/capture/capture_service.dart';
import 'package:omi/tomi/capture/transcript.dart';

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
        padding: const EdgeInsets.all(16),
        children: [
          Text('${_t.startedAt.toLocal()} · ${_t.language}',
              style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 12),
          if (_locked)
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: Text('Synced — view only', style: TextStyle(fontStyle: FontStyle.italic)),
            ),
          TextField(
            controller: _text,
            readOnly: _locked,
            maxLines: null,
            decoration: const InputDecoration(labelText: 'Transcript', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 16),
          const Text('Tags', style: TextStyle(fontWeight: FontWeight.bold)),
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
              decoration: const InputDecoration(labelText: 'Add tag', border: OutlineInputBorder()),
              onSubmitted: _addTag,
            ),
          ],
          const SizedBox(height: 16),
          TextField(
            controller: _note,
            readOnly: _locked,
            maxLines: 3,
            decoration: const InputDecoration(labelText: 'Note', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 24),
          if (!_locked)
            FilledButton.icon(onPressed: _save, icon: const Icon(Icons.save), label: const Text('Save')),
          const SizedBox(height: 8),
          if (!_locked)
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _toggleHold,
                    icon: Icon(held ? Icons.play_arrow : Icons.pause),
                    label: Text(held ? 'Release hold' : 'Hold'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _uploadNow,
                    icon: const Icon(Icons.cloud_upload),
                    label: const Text('Upload now'),
                  ),
                ),
              ],
            ),
          const SizedBox(height: 8),
          TextButton.icon(
            onPressed: _delete,
            icon: const Icon(Icons.delete_outline, color: Colors.red),
            label: const Text('Delete', style: TextStyle(color: Colors.red)),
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
      UploadStatus.pending => ('queued', Colors.grey),
      UploadStatus.held => ('held', Colors.amber),
      UploadStatus.uploaded => ('synced', Colors.green),
      UploadStatus.errored => ('failed', Colors.red),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.2),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(label,
          style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w600)),
    );
  }
}
