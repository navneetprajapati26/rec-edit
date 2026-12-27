import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../../core/platform/media_widgets.dart';
import '../../generated/recorder.g.dart';
import '../library/workspace.dart';
import 'edit_model.dart';

/// User-entered parameters for creating a new AI visual placeholder slot.
class AiPlaceholderDraft {
  const AiPlaceholderDraft({
    required this.label,
    required this.durationMs,
    required this.width,
    required this.height,
    this.prompt,
    this.scriptBeatRef,
    this.transcriptRef,
  });

  final String label;
  final int durationMs;
  final int width;
  final int height;
  final String? prompt;
  final String? scriptBeatRef;
  final String? transcriptRef;
}

/// Reusable dialog to gather metadata for a new AI placeholder asset slot.
Future<AiPlaceholderDraft?> showCreateAiPlaceholderDialog(
  BuildContext context, {
  int defaultWidth = 1920,
  int defaultHeight = 1080,
  String initialLabel = 'AI Visual Slot',
  int initialDurationSeconds = 5,
}) {
  return showDialog<AiPlaceholderDraft>(
    context: context,
    builder: (_) => _CreateAiPlaceholderDialog(
      defaultWidth: defaultWidth,
      defaultHeight: defaultHeight,
      initialLabel: initialLabel,
      initialDurationSeconds: initialDurationSeconds,
    ),
  );
}

class _CreateAiPlaceholderDialog extends StatefulWidget {
  const _CreateAiPlaceholderDialog({
    required this.defaultWidth,
    required this.defaultHeight,
    required this.initialLabel,
    required this.initialDurationSeconds,
  });

  final int defaultWidth;
  final int defaultHeight;
  final String initialLabel;
  final int initialDurationSeconds;

  @override
  State<_CreateAiPlaceholderDialog> createState() =>
      _CreateAiPlaceholderDialogState();
}

class _CreateAiPlaceholderDialogState
    extends State<_CreateAiPlaceholderDialog> {
  late final TextEditingController _label = TextEditingController(
    text: widget.initialLabel,
  );
  late final TextEditingController _durationSec = TextEditingController(
    text: widget.initialDurationSeconds.toString(),
  );
  final TextEditingController _prompt = TextEditingController();
  final TextEditingController _scriptBeatRef = TextEditingController();
  final TextEditingController _transcriptRef = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _label.dispose();
    _durationSec.dispose();
    _prompt.dispose();
    _scriptBeatRef.dispose();
    _transcriptRef.dispose();
    super.dispose();
  }

  String? _optionalText(TextEditingController c) {
    final trimmed = c.text.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  void _submit() {
    final label = _label.text.trim();
    if (label.isEmpty) {
      setState(() => _error = 'Enter a label for the AI clip slot.');
      return;
    }
    final seconds = double.tryParse(_durationSec.text.trim());
    if (seconds == null || !seconds.isFinite || seconds < 0.5 || seconds > 600) {
      setState(() => _error = 'Duration must be between 0.5 and 600 seconds.');
      return;
    }
    final durationMs = (seconds * 1000).round().clamp(500, 600000);
    Navigator.pop(
      context,
      AiPlaceholderDraft(
        label: label,
        durationMs: durationMs,
        width: widget.defaultWidth,
        height: widget.defaultHeight,
        prompt: _optionalText(_prompt),
        scriptBeatRef: _optionalText(_scriptBeatRef),
        transcriptRef: _optionalText(_transcriptRef),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Row(
        children: [
          Icon(Icons.auto_awesome_outlined, size: 20, color: warn),
          SizedBox(width: 8),
          Text('New AI Clip Slot'),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Reserve a placeholder in the project pool until you generate or import media.',
                style: TextStyle(fontSize: 12, color: muted, height: 1.35),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _label,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'Slot label',
                  hintText: 'Intro B-roll diagram',
                ),
                onChanged: (_) {
                  if (_error != null) setState(() => _error = null);
                },
                onSubmitted: (_) => _submit(),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _durationSec,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Duration (seconds)',
                        hintText: '5',
                      ),
                      onChanged: (_) {
                        if (_error != null) setState(() => _error = null);
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 11,
                    ),
                    decoration: BoxDecoration(
                      color: elevated,
                      borderRadius: radius,
                      border: Border.all(color: line),
                    ),
                    child: Text(
                      '${widget.defaultWidth}×${widget.defaultHeight}',
                      style: const TextStyle(
                        fontSize: 12,
                        color: muted,
                        fontWeight: FontWeight.w500,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _prompt,
                minLines: 2,
                maxLines: 4,
                decoration: const InputDecoration(
                  labelText: 'AI prompt (optional)',
                  hintText:
                      'Clean dark diagram animating client-server request flow…',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _scriptBeatRef,
                decoration: const InputDecoration(
                  labelText: 'Script beat ref (optional)',
                  hintText: 'beat-02-architecture',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _transcriptRef,
                decoration: const InputDecoration(
                  labelText: 'Transcript ref (optional)',
                  hintText: '00:12-00:18',
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 10),
                Text(
                  _error!,
                  style: const TextStyle(fontSize: 12, color: recordRed),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          onPressed: _submit,
          icon: const Icon(Icons.add_rounded, size: 17),
          label: const Text('Create Slot'),
        ),
      ],
    );
  }
}

/// Reusable Assets & Recordings Bin widget for Phase 10 multi-clip projects.
///
/// Designed to be mounted inside the Editor drawer/tab by Wave 3 (`10D`) with
/// explicit callbacks and zero direct coupling to `EditorController`.
class AssetsPanel extends StatefulWidget {
  const AssetsPanel({
    super.key,
    required this.projectId,
    required this.api,
    required this.assets,
    required this.clips,
    required this.supportsMultiClip,
    required this.supportsRevealInFileManager,
    required this.onAddAtPlayhead,
    required this.onAppendToEnd,
    required this.onRenameAsset,
    required this.onDeleteAsset,
    required this.onCopyAiPrompt,
    required this.onCreateAiSlot,
    required this.onRecordScreen,
    required this.onRecordCamera,
    required this.onImportMedia,
    this.fileManagerLabel = 'Reveal in Finder',
    this.searchQuery,
    this.onRevealAsset,
  });

  final String projectId;
  final ProjectApi api;
  final List<Json> assets;
  final List<Json> clips;
  final bool supportsMultiClip;
  final bool supportsRevealInFileManager;
  final ValueChanged<Json> onAddAtPlayhead;
  final ValueChanged<Json> onAppendToEnd;
  final void Function(String assetId, String label) onRenameAsset;
  final Future<void> Function(String assetId) onDeleteAsset;
  final ValueChanged<Json> onCopyAiPrompt;
  final VoidCallback onCreateAiSlot;
  final Future<void> Function(CaptureMode mode) onRecordScreen;
  final Future<void> Function() onRecordCamera;
  final Future<void> Function() onImportMedia;
  final String fileManagerLabel;
  final String? searchQuery;
  final Future<void> Function(String assetId)? onRevealAsset;

  @override
  State<AssetsPanel> createState() => _AssetsPanelState();
}

enum _AssetMenuAction {
  preview,
  addAtPlayhead,
  appendToEnd,
  rename,
  reveal,
  copyPrompt,
  delete,
}

class _KindStyle {
  const _KindStyle(this.label, this.color, this.icon);
  final String label;
  final Color color;
  final IconData icon;
}

_KindStyle _kindStyleFor(String? kind) => switch (kind) {
  'ai_video' => const _KindStyle(
    'AI',
    accentSecondary,
    Icons.auto_awesome_rounded,
  ),
  'ai_placeholder' => const _KindStyle(
    'AI Slot',
    warn,
    Icons.auto_awesome_outlined,
  ),
  'screen_only' => const _KindStyle(
    'Screen',
    accent,
    Icons.desktop_windows_rounded,
  ),
  'camera_only' => const _KindStyle(
    'Cam',
    success,
    Icons.videocam_rounded,
  ),
  'screen_camera' => const _KindStyle(
    'Screen+Cam',
    accent,
    Icons.screen_share_rounded,
  ),
  'imported_video' => const _KindStyle(
    'Imported',
    Color(0xff60a5fa),
    Icons.file_upload_outlined,
  ),
  'image' => const _KindStyle(
    'Image',
    Color(0xff22d3ee),
    Icons.image_outlined,
  ),
  'flattened_legacy' => const _KindStyle(
    'Legacy',
    muted,
    Icons.movie_outlined,
  ),
  _ => const _KindStyle('Media', muted, Icons.video_file_outlined),
};

class _AssetsPanelState extends State<AssetsPanel> {
  late final TextEditingController _searchController;
  final Map<String, Future<String?>> _thumbnailCache = {};

  @override
  void initState() {
    super.initState();
    _searchController = TextEditingController(text: widget.searchQuery ?? '');
  }

  @override
  void didUpdateWidget(covariant AssetsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.projectId != widget.projectId) {
      _thumbnailCache.clear();
    }
    if (widget.searchQuery != null &&
        widget.searchQuery != oldWidget.searchQuery &&
        widget.searchQuery != _searchController.text) {
      _searchController.text = widget.searchQuery!;
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  String get _effectiveQuery => _searchController.text.trim().toLowerCase();

  Future<String?> _thumbnailFor(String assetId, String? relativePath) {
    final key = '$assetId|${relativePath ?? ''}';
    return _thumbnailCache.putIfAbsent(
      key,
      () => widget.api
          .getAssetThumbnail(widget.projectId, assetId, 0)
          .catchError((_) => null),
    );
  }

  List<Json> get _filteredAssets {
    final q = _effectiveQuery;
    if (q.isEmpty) return widget.assets;
    return [
      for (final asset in widget.assets)
        if (_matchesQuery(asset, q)) asset,
    ];
  }

  bool _matchesQuery(Json asset, String q) {
    final label = (asset['label'] as String? ?? '').toLowerCase();
    final kind = (asset['kind'] as String? ?? '').toLowerCase();
    final styleLabel = _kindStyleFor(asset['kind'] as String?).label
        .toLowerCase();
    final meta = asset['metadata'] is Map ? asset['metadata'] as Map : null;
    final prompt = (meta?['prompt'] as String? ?? '').toLowerCase();
    return label.contains(q) ||
        kind.contains(q) ||
        styleLabel.contains(q) ||
        prompt.contains(q);
  }

  Future<void> _rename(Json asset) async {
    final id = asset['id'] as String?;
    if (id == null || id.isEmpty) return;
    final current = asset['label'] as String? ?? 'Asset';
    final next = await askName(context, 'Rename asset', current);
    if (next == null || !mounted) return;
    widget.onRenameAsset(id, next);
  }

  Future<void> _reveal(Json asset) async {
    final id = asset['id'] as String?;
    if (id == null || id.isEmpty) return;
    try {
      if (widget.onRevealAsset != null) {
        await widget.onRevealAsset!(id);
      } else {
        await widget.api.revealAsset(widget.projectId, id);
      }
    } catch (error) {
      if (mounted) message(context, error);
    }
  }

  Future<void> _confirmAndDelete(Json asset, int usedCount) async {
    final id = asset['id'] as String?;
    if (id == null || id.isEmpty) return;
    final label = asset['label'] as String? ?? 'Asset';
    if (usedCount > 0) {
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Asset in use'),
          content: Text(
            '“$label” is currently used by $usedCount timeline ${usedCount == 1 ? "clip" : "clips"}. Remove those clips from the timeline before removing this asset from the project.',
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      return;
    }

    final relativePath = asset['relativeMediaPath'] as String?;
    final isManagedCopy =
        relativePath != null && relativePath.startsWith('Media/Assets/');
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Remove from project?'),
        content: Text(
          isManagedCopy
              ? '“$label” will be removed from this project’s media pool. Any original files stored outside FrameCast are left untouched.'
              : '“$label” will be removed from this project. Original recordings are preserved non-destructively.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: recordRed),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await widget.onDeleteAsset(id);
    } catch (error) {
      if (mounted) message(context, error);
    }
  }

  Widget _actionButton({
    required IconData icon,
    required String label,
    required VoidCallback? onPressed,
    String? tooltip,
    Color? iconColor,
  }) {
    final btn = OutlinedButton.icon(
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        minimumSize: const Size(0, 32),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        side: const BorderSide(color: line),
        backgroundColor: secondary,
      ),
      onPressed: onPressed,
      icon: Icon(
        icon,
        size: 14,
        color: onPressed == null ? muted.withValues(alpha: 0.45) : iconColor,
      ),
      label: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: onPressed == null
              ? muted.withValues(alpha: 0.45)
              : textPrimary,
        ),
      ),
    );
    return tooltip == null ? btn : Tooltip(message: tooltip, child: btn);
  }

  Widget _recordScreenButton() {
    const disabledTip =
        'Multi-clip asset creation is currently available on macOS.';
    if (!widget.supportsMultiClip) {
      return _actionButton(
        icon: Icons.screen_share_rounded,
        label: '+ Record Screen',
        tooltip: disabledTip,
        onPressed: null,
      );
    }
    return Tooltip(
      message: 'Record screen directly into this project',
      child: PopupMenuButton<CaptureMode>(
        onSelected: (mode) {
          unawaited(widget.onRecordScreen(mode));
        },
        itemBuilder: (_) => const [
          PopupMenuItem(
            value: CaptureMode.screenCamera,
            child: Row(
              children: [
                Icon(Icons.screen_share_rounded, size: 17, color: accent),
                SizedBox(width: 8),
                Text('Screen + Cam'),
              ],
            ),
          ),
          PopupMenuItem(
            value: CaptureMode.screenOnly,
            child: Row(
              children: [
                Icon(Icons.desktop_windows_rounded, size: 17, color: accent),
                SizedBox(width: 8),
                Text('Screen Only'),
              ],
            ),
          ),
        ],
        child: IgnorePointer(
          child: _actionButton(
            icon: Icons.screen_share_rounded,
            label: '+ Record Screen',
            iconColor: accent,
            onPressed: () {},
          ),
        ),
      ),
    );
  }

  Widget _creationBar() {
    const disabledTip =
        'Multi-clip asset creation is currently available on macOS.';
    final enabled = widget.supportsMultiClip;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            _actionButton(
              icon: Icons.auto_awesome_outlined,
              label: '+ AI Clip Slot',
              iconColor: warn,
              tooltip: enabled
                  ? 'Create an AI visual placeholder slot'
                  : disabledTip,
              onPressed: enabled ? widget.onCreateAiSlot : null,
            ),
            _recordScreenButton(),
            _actionButton(
              icon: Icons.videocam_rounded,
              label: '+ Record Camera',
              iconColor: success,
              tooltip: enabled
                  ? 'Record camera-only clip into this project'
                  : disabledTip,
              onPressed: enabled
                  ? () {
                      unawaited(widget.onRecordCamera());
                    }
                  : null,
            ),
            _actionButton(
              icon: Icons.file_upload_outlined,
              label: '+ Import Media',
              iconColor: const Color(0xff60a5fa),
              tooltip: enabled
                  ? 'Import MP4/MOV/M4V into this project'
                  : disabledTip,
              onPressed: enabled
                  ? () {
                      unawaited(widget.onImportMedia());
                    }
                  : null,
            ),
          ],
        ),
        if (!enabled) ...[
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              color: warn.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: warn.withValues(alpha: 0.3)),
            ),
            child: const Row(
              children: [
                Icon(Icons.info_outline, size: 14, color: warn),
                SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Multi-clip creation is available on macOS. You can still inspect existing assets.',
                    style: TextStyle(fontSize: 11, color: warn),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  bool _isImageAsset(Json asset) =>
      (asset['kind'] as String?) == 'image' &&
      (asset['relativeMediaPath'] as String?)?.isNotEmpty == true;

  bool _isVideoAsset(Json asset) {
    final kind = asset['kind'] as String?;
    final relativePath = asset['relativeMediaPath'] as String?;
    return kind != 'ai_placeholder' &&
        kind != 'image' &&
        relativePath != null &&
        relativePath.isNotEmpty;
  }

  Future<void> _previewAsset(Json asset) {
    if (_isImageAsset(asset)) {
      return showAssetImagePreviewDialog(
        context,
        api: widget.api,
        projectId: widget.projectId,
        asset: asset,
        onAddAtPlayhead: () => widget.onAddAtPlayhead(asset),
        onCopyAiPrompt: () => widget.onCopyAiPrompt(asset),
      );
    }
    return showAssetVideoPreviewDialog(
      context,
      api: widget.api,
      projectId: widget.projectId,
      asset: asset,
      onAddAtPlayhead: () => widget.onAddAtPlayhead(asset),
      onCopyAiPrompt: () => widget.onCopyAiPrompt(asset),
    );
  }

  Widget _thumbnail(Json asset) {
    final id = asset['id'] as String? ?? '';
    final kind = asset['kind'] as String?;
    final durationMs = (asset['mediaDurationMs'] as num?)?.toInt() ?? 0;
    final relativePath = asset['relativeMediaPath'] as String?;
    final style = _kindStyleFor(kind);

    if (kind == 'ai_placeholder' || relativePath == null) {
      return SizedBox(
        width: 84,
        height: 54,
        child: CustomPaint(
          painter: _DashedRectPainter(
            color: style.color.withValues(alpha: 0.65),
            borderRadius: 8,
          ),
          child: Container(
            decoration: BoxDecoration(
              color: style.color.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(style.icon, size: 16, color: style.color),
                const SizedBox(height: 2),
                Text(
                  formatShortMs(durationMs),
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    color: style.color,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final isImg = _isImageAsset(asset);
    return Tooltip(
      message: isImg ? 'Preview image' : 'Preview video',
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => unawaited(_previewAsset(asset)),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: SizedBox(
            width: 84,
            height: 54,
            child: Stack(
              fit: StackFit.expand,
              children: [
                FutureBuilder<String?>(
                  future: _thumbnailFor(id, relativePath),
                  builder: (_, snapshot) {
                    final path = snapshot.data;
                    if (path != null && path.isNotEmpty) {
                      return platformImage(
                        path,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => _thumbFallback(style),
                      );
                    }
                    return _thumbFallback(style);
                  },
                ),
                if (!isImg)
                  Center(
                    child: Container(
                      width: 24,
                      height: 24,
                      decoration: BoxDecoration(
                        color: appBackground.withValues(alpha: 0.68),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.7),
                        ),
                      ),
                      child: const Icon(
                        Icons.play_arrow_rounded,
                        size: 16,
                        color: Colors.white,
                      ),
                    ),
                  ),
                Positioned(
                  right: 4,
                  bottom: 4,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: appBackground.withValues(alpha: 0.85),
                      borderRadius: pillRadius,
                    ),
                    child: Text(
                      isImg ? 'IMG' : formatShortMs(durationMs),
                      style: const TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.w600,
                        color: textPrimary,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _thumbFallback(_KindStyle style) => ColoredBox(
    color: elevated,
    child: Center(
      child: Icon(style.icon, size: 18, color: style.color.withValues(alpha: 0.85)),
    ),
  );

  Widget _assetCard(Json asset) {
    final id = asset['id'] as String? ?? '';
    final label = asset['label'] as String? ?? 'Untitled Asset';
    final kind = asset['kind'] as String?;
    final style = _kindStyleFor(kind);
    final durationMs = (asset['mediaDurationMs'] as num?)?.toInt() ?? 0;
    final width = (asset['width'] as num?)?.toInt() ?? 0;
    final height = (asset['height'] as num?)?.toInt() ?? 0;
    final relativePath = asset['relativeMediaPath'] as String?;
    final usedCount = clipUsedCount(widget.clips, id);
    final canReveal =
        widget.supportsRevealInFileManager && relativePath != null;

    final cardContent = Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: secondary,
        borderRadius: radius,
        border: Border.all(color: line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _thumbnail(asset),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: textPrimary,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Wrap(
                      spacing: 5,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: style.color.withValues(alpha: 0.14),
                            borderRadius: pillRadius,
                            border: Border.all(
                              color: style.color.withValues(alpha: 0.4),
                            ),
                          ),
                          child: Text(
                            style.label,
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: style.color,
                            ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: usedCount > 0
                                ? success.withValues(alpha: 0.12)
                                : elevated,
                            borderRadius: pillRadius,
                            border: Border.all(
                              color: usedCount > 0
                                  ? success.withValues(alpha: 0.35)
                                  : line,
                            ),
                          ),
                          child: Text(
                            usedCount > 0 ? 'Used ×$usedCount' : 'Unused',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                              color: usedCount > 0 ? success : muted,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    Text(
                      kind == 'image'
                          ? 'Static (5s default)  ·  $width×$height'
                          : '${formatShortMs(durationMs)}  ·  $width×$height',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11,
                        color: muted,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
              PopupMenuButton<_AssetMenuAction>(
                tooltip: 'Asset actions',
                icon: const Icon(
                  Icons.more_horiz_rounded,
                  size: 18,
                  color: muted,
                ),
                constraints: const BoxConstraints(minWidth: 180),
                onSelected: (action) {
                  switch (action) {
                    case _AssetMenuAction.preview:
                      unawaited(_previewAsset(asset));
                    case _AssetMenuAction.addAtPlayhead:
                      widget.onAddAtPlayhead(asset);
                    case _AssetMenuAction.appendToEnd:
                      widget.onAppendToEnd(asset);
                    case _AssetMenuAction.rename:
                      unawaited(_rename(asset));
                    case _AssetMenuAction.reveal:
                      unawaited(_reveal(asset));
                    case _AssetMenuAction.copyPrompt:
                      widget.onCopyAiPrompt(asset);
                    case _AssetMenuAction.delete:
                      unawaited(_confirmAndDelete(asset, usedCount));
                  }
                },
                itemBuilder: (_) => [
                  if (_isVideoAsset(asset) || _isImageAsset(asset))
                    PopupMenuItem(
                      value: _AssetMenuAction.preview,
                      child: Text(
                        _isImageAsset(asset) ? 'Preview image' : 'Preview video',
                      ),
                    ),
                  const PopupMenuItem(
                    value: _AssetMenuAction.addAtPlayhead,
                    child: Text('Add at playhead'),
                  ),
                  const PopupMenuItem(
                    value: _AssetMenuAction.appendToEnd,
                    child: Text('Append to end'),
                  ),
                  const PopupMenuItem(
                    value: _AssetMenuAction.rename,
                    child: Text('Rename'),
                  ),
                  if (canReveal)
                    PopupMenuItem(
                      value: _AssetMenuAction.reveal,
                      child: Text(widget.fileManagerLabel),
                    ),
                  const PopupMenuItem(
                    value: _AssetMenuAction.copyPrompt,
                    child: Text('Copy AI Prompt'),
                  ),
                  const PopupMenuDivider(),
                  PopupMenuItem(
                    value: _AssetMenuAction.delete,
                    enabled: usedCount == 0,
                    child: Text(
                      usedCount > 0
                          ? 'Remove from project (in use)'
                          : 'Remove from project',
                      style: TextStyle(
                        color: usedCount > 0 ? muted : recordRed,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 4,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              TextButton.icon(
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  backgroundColor: elevated,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 5,
                  ),
                  minimumSize: const Size(0, 28),
                ),
                onPressed: () => widget.onAddAtPlayhead(asset),
                icon: const Icon(Icons.add_to_queue_rounded, size: 13),
                label: const Text(
                  'Add at playhead',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11),
                ),
              ),
              TextButton.icon(
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 5,
                  ),
                  minimumSize: const Size(0, 28),
                ),
                onPressed: () => widget.onAppendToEnd(asset),
                icon: const Icon(Icons.playlist_add_rounded, size: 14),
                label: const Text(
                  'Append',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11),
                ),
              ),
              Tooltip(
                message: 'Copy AI Prompt',
                child: IconButton(
                  style: IconButton.styleFrom(
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  constraints: const BoxConstraints.tightFor(
                    width: 28,
                    height: 28,
                  ),
                  padding: EdgeInsets.zero,
                  iconSize: 15,
                  onPressed: () => widget.onCopyAiPrompt(asset),
                  icon: const Icon(Icons.auto_awesome_outlined, color: muted),
                ),
              ),
            ],
          ),
        ],
      ),
    );

    return Draggable<Json>(
      data: asset,
      affinity: Axis.horizontal,
      dragAnchorStrategy: pointerDragAnchorStrategy,
      feedback: Material(
        color: Colors.transparent,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: elevated,
            borderRadius: radius,
            border: Border.all(color: accent, width: 1.4),
            boxShadow: const [
              BoxShadow(
                color: Color(0x66000000),
                blurRadius: 12,
                offset: Offset(0, 4),
              ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(style.icon, size: 15, color: style.color),
              const SizedBox(width: 8),
              Text(
                label,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: textPrimary,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                formatShortMs(durationMs),
                style: const TextStyle(fontSize: 11, color: muted),
              ),
            ],
          ),
        ),
      ),
      childWhenDragging: Opacity(opacity: 0.45, child: cardContent),
      child: cardContent,
    );
  }

  Widget _emptyState() {
    final enabled = widget.supportsMultiClip;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: accentSoft,
                borderRadius: BorderRadius.circular(16),
              ),
              child: const Icon(
                Icons.video_library_outlined,
                color: accent,
                size: 26,
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              'No assets in this project yet',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: textPrimary,
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              'Record a screen or camera take, reserve an AI clip slot, or import existing footage.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: muted, height: 1.35),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                FilledButton.icon(
                  onPressed: enabled
                      ? () {
                          unawaited(
                            widget.onRecordScreen(CaptureMode.screenCamera),
                          );
                        }
                      : null,
                  icon: const Icon(Icons.screen_share_rounded, size: 16),
                  label: const Text('+ Record Screen'),
                ),
                OutlinedButton.icon(
                  onPressed: enabled ? widget.onCreateAiSlot : null,
                  icon: const Icon(Icons.auto_awesome_outlined, size: 16),
                  label: const Text('+ AI Clip Slot'),
                ),
                OutlinedButton.icon(
                  onPressed: enabled
                      ? () {
                          unawaited(widget.onImportMedia());
                        }
                      : null,
                  icon: const Icon(Icons.file_upload_outlined, size: 16),
                  label: const Text('+ Import Media'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _noMatchesState() => Center(
    child: Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.search_off_rounded, color: muted, size: 28),
          const SizedBox(height: 8),
          const Text(
            'No matching assets',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          TextButton(
            onPressed: () {
              setState(() => _searchController.clear());
            },
            child: const Text('Clear filter'),
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final total = widget.assets.length;
    final filtered = _filteredAssets;
    final countText = total == 1 ? '1 asset' : '$total assets';

    return ColoredBox(
      color: panel,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Assets',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: textPrimary,
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: elevated,
                        borderRadius: pillRadius,
                        border: Border.all(color: line),
                      ),
                      child: Text(
                        countText,
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: muted,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _searchController,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: 'Filter assets…',
                    prefixIcon: const Icon(Icons.search_rounded, size: 17),
                    suffixIcon: _effectiveQuery.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Clear filter',
                            iconSize: 16,
                            onPressed: () => setState(
                              () => _searchController.clear(),
                            ),
                            icon: const Icon(Icons.close_rounded),
                          ),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                _creationBar(),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: total == 0
                ? _emptyState()
                : filtered.isEmpty
                ? _noMatchesState()
                : ListView.separated(
                    padding: const EdgeInsets.all(12),
                    itemCount: filtered.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (_, index) => _assetCard(filtered[index]),
                  ),
          ),
        ],
      ),
    );
  }
}

class _DashedRectPainter extends CustomPainter {
  const _DashedRectPainter({required this.color, this.borderRadius = 8});

  final Color color;
  final double borderRadius;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.25;
    final rrect = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(borderRadius),
    );
    final path = Path()..addRRect(rrect);
    const dashLength = 4.0;
    const gapLength = 3.0;
    for (final metric in path.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        final next = (distance + dashLength).clamp(0.0, metric.length);
        canvas.drawPath(metric.extractPath(distance, next), paint);
        distance += dashLength + gapLength;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedRectPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.borderRadius != borderRadius;
}

/// Opens a local frame-scrubbing video preview dialog for a project video asset.
Future<void> showAssetVideoPreviewDialog(
  BuildContext context, {
  required ProjectApi api,
  required String projectId,
  required Json asset,
  VoidCallback? onAddAtPlayhead,
  VoidCallback? onCopyAiPrompt,
}) {
  return showDialog<void>(
    context: context,
    builder: (_) => _AssetVideoPreviewDialog(
      api: api,
      projectId: projectId,
      asset: asset,
      onAddAtPlayhead: onAddAtPlayhead,
      onCopyAiPrompt: onCopyAiPrompt,
    ),
  );
}

class _AssetVideoPreviewDialog extends StatefulWidget {
  const _AssetVideoPreviewDialog({
    required this.api,
    required this.projectId,
    required this.asset,
    this.onAddAtPlayhead,
    this.onCopyAiPrompt,
  });

  final ProjectApi api;
  final String projectId;
  final Json asset;
  final VoidCallback? onAddAtPlayhead;
  final VoidCallback? onCopyAiPrompt;

  @override
  State<_AssetVideoPreviewDialog> createState() =>
      _AssetVideoPreviewDialogState();
}

class _AssetVideoPreviewDialogState extends State<_AssetVideoPreviewDialog> {
  Timer? _pollTimer;
  int? _textureId;
  int _positionMs = 0;
  int _durationMs = 0;
  int _videoWidth = 16;
  int _videoHeight = 9;
  bool _hasAudio = false;
  bool _playing = false;
  bool _muted = false;
  double _volume = 1.0;
  bool _loading = true;
  bool _dragging = false;
  String? _error;

  String get _assetId => widget.asset['id'] as String? ?? '';

  @override
  void initState() {
    super.initState();
    _durationMs = ((widget.asset['mediaDurationMs'] as num?)?.toInt() ?? 0)
        .clamp(0, 86400000);
    final w = (widget.asset['width'] as num?)?.toInt() ?? 0;
    final h = (widget.asset['height'] as num?)?.toInt() ?? 0;
    if (w > 0 && h > 0) {
      _videoWidth = w;
      _videoHeight = h;
    }
    _hasAudio = ((widget.asset['channels'] as num?)?.toInt() ?? 0) > 0;
    unawaited(_openPlayer());
  }

  Future<void> _openPlayer() async {
    try {
      final raw = await widget.api.openAssetPreview(widget.projectId, _assetId);
      final meta = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      if (!mounted) {
        unawaited(widget.api.closeAssetPreview().catchError((_) {}));
        return;
      }
      final w = (meta['width'] as num?)?.toInt() ?? _videoWidth;
      final h = (meta['height'] as num?)?.toInt() ?? _videoHeight;
      setState(() {
        _textureId = (meta['textureId'] as num?)?.toInt();
        _durationMs = (meta['durationMs'] as num?)?.toInt() ?? _durationMs;
        if (w > 0 && h > 0) {
          _videoWidth = w;
          _videoHeight = h;
        }
        _hasAudio = meta['hasAudio'] == true;
        _playing = meta['playing'] == true;
        _muted = meta['muted'] == true;
        _volume = ((meta['volume'] as num?)?.toDouble() ?? 1.0).clamp(0.0, 1.0);
        _loading = false;
        _error = null;
      });
      _startPolling();
    } catch (err) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$err';
      });
    }
  }

  void _startPolling() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(milliseconds: 80), (_) {
      if (!mounted || _textureId == null || _dragging) return;
      unawaited(_refreshStatus());
    });
  }

  Future<void> _refreshStatus() async {
    try {
      final raw = await widget.api.assetPreviewStatus();
      if (!mounted || _dragging) return;
      final status = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      final err = (status['error'] as String?) ?? '';
      setState(() {
        _positionMs = (status['positionMs'] as num?)?.toInt() ?? _positionMs;
        final d = (status['durationMs'] as num?)?.toInt() ?? 0;
        if (d > 0) _durationMs = d;
        _playing = status['playing'] == true;
        _muted = status['muted'] == true;
        _volume =
            ((status['volume'] as num?)?.toDouble() ?? _volume).clamp(0.0, 1.0);
        if (err.isNotEmpty) _error = err;
      });
    } catch (_) {}
  }

  Future<void> _send(String action, double value) async {
    try {
      await widget.api.assetPreviewCommand(action, value);
      await _refreshStatus();
    } catch (_) {}
  }

  void _togglePlayback() {
    if (_textureId == null) return;
    unawaited(_send('playPause', 0));
  }

  void _toggleMute() {
    if (_textureId == null) return;
    final nextMuted = !_muted;
    setState(() => _muted = nextMuted);
    unawaited(_send('mute', nextMuted ? 1 : 0));
  }

  void _setVolume(double value) {
    final clamped = value.clamp(0.0, 1.0);
    setState(() {
      _volume = clamped;
      if (clamped > 0 && _muted) _muted = false;
    });
    unawaited(_send('volume', clamped));
  }

  String _formatPreciseMs(int ms) {
    final totalTenths = (ms / 100).round();
    final tenths = totalTenths % 10;
    final totalSec = totalTenths ~/ 10;
    final m = totalSec ~/ 60;
    final s = (totalSec % 60).toString().padLeft(2, '0');
    return '$m:$s.$tenths';
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _pollTimer = null;
    if (_textureId != null) {
      unawaited(widget.api.closeAssetPreview().catchError((_) {}));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final label = (widget.asset['label'] as String?) ?? 'Video Asset';
    final kind = widget.asset['kind'] as String?;
    final style = _kindStyleFor(kind);
    final fps = (widget.asset['fps'] as num?)?.toDouble() ?? 0;
    final relativePath = widget.asset['relativeMediaPath'] as String? ?? '';
    final maxSlider = _durationMs > 0 ? _durationMs.toDouble() : 1.0;
    final aspect = (_videoWidth > 0 && _videoHeight > 0)
        ? (_videoWidth / _videoHeight).clamp(0.4, 3.0)
        : 16 / 9;

    return AlertDialog(
      backgroundColor: panel,
      title: Row(
        children: [
          Icon(style.icon, size: 18, color: style.color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 16),
            ),
          ),
          IconButton(
            tooltip: 'Close preview',
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.close_rounded, size: 18, color: muted),
          ),
        ],
      ),
      content: SizedBox(
        width: 640,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Container(
                  height: (MediaQuery.sizeOf(context).height * 0.44)
                      .clamp(180.0, 360.0),
                  color: Colors.black,
                  alignment: Alignment.center,
                  child: _loading
                      ? const CircularProgressIndicator(strokeWidth: 2)
                      : (_textureId != null && _textureId! >= 0)
                      ? AspectRatio(
                          aspectRatio: aspect,
                          child: platformPreviewSurface(
                            textureId: _textureId,
                            surfaceKind: 'asset_preview',
                          ),
                        )
                      : Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(style.icon, size: 36, color: muted),
                              const SizedBox(height: 8),
                              Text(
                                _error ?? 'Video preview unavailable.',
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: muted,
                                ),
                              ),
                            ],
                          ),
                        ),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  IconButton(
                    tooltip: _playing ? 'Pause preview' : 'Play preview',
                    onPressed: _textureId != null ? _togglePlayback : null,
                    icon: Icon(
                      _playing
                          ? Icons.pause_circle_filled_rounded
                          : Icons.play_circle_filled_rounded,
                      size: 34,
                      color: _textureId != null ? accent : muted,
                    ),
                  ),
                  Text(
                    _formatPreciseMs(_positionMs),
                    style: const TextStyle(
                      fontSize: 11,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                  Expanded(
                    child: Slider(
                      value: _positionMs.toDouble().clamp(0.0, maxSlider),
                      min: 0,
                      max: maxSlider,
                      onChangeStart: _textureId != null
                          ? (_) {
                              setState(() => _dragging = true);
                              unawaited(_send('pause', 0));
                            }
                          : null,
                      onChanged: _textureId != null
                          ? (value) =>
                                setState(() => _positionMs = value.round())
                          : null,
                      onChangeEnd: _textureId != null
                          ? (value) {
                              setState(() {
                                _dragging = false;
                                _positionMs = value.round();
                              });
                              unawaited(_send('seek', value));
                            }
                          : null,
                    ),
                  ),
                  Text(
                    _formatPreciseMs(_durationMs),
                    style: const TextStyle(
                      fontSize: 11,
                      color: muted,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                  if (_hasAudio) ...[
                    const SizedBox(width: 6),
                    IconButton(
                      tooltip: _muted ? 'Unmute audio' : 'Mute audio',
                      onPressed: _textureId != null ? _toggleMute : null,
                      icon: Icon(
                        _muted || _volume == 0
                            ? Icons.volume_off_rounded
                            : Icons.volume_up_rounded,
                        size: 18,
                        color: _muted ? warn : textPrimary,
                      ),
                    ),
                    SizedBox(
                      width: 80,
                      child: Slider(
                        value: _muted ? 0.0 : _volume,
                        min: 0,
                        max: 1,
                        onChanged: _textureId != null ? _setVolume : null,
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  _metaChip(style.label, style.color),
                  if (_videoWidth > 0 && _videoHeight > 0)
                    _metaChip('$_videoWidth×$_videoHeight', textPrimary),
                  if (fps > 0)
                    _metaChip('${fps.round()} fps', textPrimary),
                  _metaChip(
                    _hasAudio ? 'Audio enabled' : 'No audio',
                    _hasAudio ? success : muted,
                  ),
                ],
              ),
              if (relativePath.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  relativePath,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11, color: muted),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        if (widget.onCopyAiPrompt != null)
          TextButton.icon(
            onPressed: () {
              Navigator.of(context).pop();
              widget.onCopyAiPrompt?.call();
            },
            icon: const Icon(Icons.auto_awesome_outlined, size: 15),
            label: const Text('Copy AI Prompt'),
          ),
        if (widget.onAddAtPlayhead != null)
          FilledButton.icon(
            onPressed: () {
              Navigator.of(context).pop();
              widget.onAddAtPlayhead?.call();
            },
            icon: const Icon(Icons.add_to_queue_rounded, size: 15),
            label: const Text('Add to timeline'),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }

  Widget _metaChip(String text, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: elevated,
      borderRadius: pillRadius,
      border: Border.all(color: line),
    ),
    child: Text(
      text,
      style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: color),
    ),
  );
}

/// Full-resolution static image preview dialog for an `image` project asset.
Future<void> showAssetImagePreviewDialog(
  BuildContext context, {
  required ProjectApi api,
  required String projectId,
  required Json asset,
  VoidCallback? onAddAtPlayhead,
  VoidCallback? onCopyAiPrompt,
}) {
  final id = asset['id'] as String? ?? '';
  final label = (asset['label'] as String?) ?? 'Image Asset';
  final width = (asset['width'] as num?)?.toInt() ?? 0;
  final height = (asset['height'] as num?)?.toInt() ?? 0;
  final relativePath = asset['relativeMediaPath'] as String? ?? '';
  final future = api.getAssetThumbnail(projectId, id, -1).catchError((_) => null);

  return showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      backgroundColor: panel,
      title: Row(
        children: [
          const Icon(Icons.image_outlined, size: 18, color: Color(0xff22d3ee)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 16),
            ),
          ),
          IconButton(
            tooltip: 'Close preview',
            onPressed: () => Navigator.of(dialogContext).pop(),
            icon: const Icon(Icons.close_rounded, size: 18, color: muted),
          ),
        ],
      ),
      content: SizedBox(
        width: 600,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Container(
                  height: (MediaQuery.sizeOf(dialogContext).height * 0.46)
                      .clamp(180.0, 380.0),
                  color: Colors.black,
                  alignment: Alignment.center,
                  child: FutureBuilder<String?>(
                    future: future,
                    builder: (_, snapshot) {
                      final path = snapshot.data;
                      if (path != null && path.isNotEmpty) {
                        return platformImage(
                          path,
                          fit: BoxFit.contain,
                          errorBuilder: (_, _, _) => const Text(
                            'Unable to render image preview.',
                            style: TextStyle(fontSize: 12, color: muted),
                          ),
                        );
                      }
                      if (snapshot.connectionState == ConnectionState.waiting) {
                        return const CircularProgressIndicator(strokeWidth: 2);
                      }
                      return const Text(
                        'Image preview unavailable.',
                        style: TextStyle(fontSize: 12, color: muted),
                      );
                    },
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: elevated,
                      borderRadius: pillRadius,
                      border: Border.all(color: line),
                    ),
                    child: const Text(
                      'Image · Static',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        color: Color(0xff22d3ee),
                      ),
                    ),
                  ),
                  if (width > 0 && height > 0)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: elevated,
                        borderRadius: pillRadius,
                        border: Border.all(color: line),
                      ),
                      child: Text(
                        '$width×$height',
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          color: textPrimary,
                        ),
                      ),
                    ),
                ],
              ),
              if (relativePath.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  relativePath,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11, color: muted),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        if (onCopyAiPrompt != null)
          TextButton.icon(
            onPressed: () {
              Navigator.of(dialogContext).pop();
              onCopyAiPrompt();
            },
            icon: const Icon(Icons.auto_awesome_outlined, size: 15),
            label: const Text('Copy AI Prompt'),
          ),
        if (onAddAtPlayhead != null)
          FilledButton.icon(
            onPressed: () {
              Navigator.of(dialogContext).pop();
              onAddAtPlayhead();
            },
            icon: const Icon(Icons.add_to_queue_rounded, size: 15),
            label: const Text('Add to timeline'),
          ),
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: const Text('Close'),
        ),
      ],
    ),
  );
}
