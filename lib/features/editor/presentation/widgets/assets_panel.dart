import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/platform/media_widgets.dart';
import '../../../../core/theme/desktop.dart';
import '../../../../core/widgets/dialogs.dart';
import '../../../../generated/recorder.g.dart';
import '../../domain/edit_model.dart';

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
    if (seconds == null ||
        !seconds.isFinite ||
        seconds < 0.5 ||
        seconds > 600) {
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
      title: Row(
        children: [
          Icon(
            Icons.auto_awesome_outlined,
            size: 20,
            color: Theme.of(context).colorScheme.legible(warn),
          ),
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
              Text(
                'Reserve a placeholder in the project pool until you generate or import media.',
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                  height: 1.35,
                ),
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
                      color: Theme.of(context).colorScheme.surfaceContainerHigh,
                      borderRadius: radius,
                      border: Border.all(
                        color: Theme.of(context).colorScheme.outlineVariant,
                      ),
                    ),
                    child: Text(
                      '${widget.defaultWidth}×${widget.defaultHeight}',
                      style: TextStyle(
                        fontSize: 12,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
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
                  hintText: 'Clean dark diagram animating client-server request flow…',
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
    this.folders = const [],
    this.onCreateFolder,
    this.onRenameFolder,
    this.onDeleteFolder,
    this.onMoveAssetToFolder,
    this.onUpdateAsset,
    this.onUpdateScriptAsset,
    this.onCreateVoice,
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

  /// Null where text cannot be spoken.
  final Future<void> Function()? onCreateVoice;
  final String fileManagerLabel;
  final String? searchQuery;
  final Future<void> Function(String assetId)? onRevealAsset;
  final List<Json> folders;
  final void Function(String name, String? parentId)? onCreateFolder;
  final void Function(String folderId, String name)? onRenameFolder;
  final Future<void> Function(String folderId, String onNonEmpty)?
  onDeleteFolder;
  final void Function(String assetId, String? folderId)? onMoveAssetToFolder;
  final void Function(
    String assetId, {
    String? label,
    String? prompt,
    String? scriptBeatRef,
    String? transcriptRef,
  })?
  onUpdateAsset;
  final String? Function(String assetId, String scriptText)?
  onUpdateScriptAsset;

  @override
  State<AssetsPanel> createState() => _AssetsPanelState();
}

enum _AssetMenuAction {
  preview,
  viewScript,
  addAtPlayhead,
  appendToEnd,
  moveToFolder,
  editDetails,
  rename,
  reveal,
  copyPrompt,
  copyScript,
  delete,
}

enum _FolderMenuAction { rename, newSubfolder, delete }

class _KindStyle {
  const _KindStyle(this.label, this.color, this.icon);
  final String label;
  final Color color;
  final IconData icon;
}

_KindStyle _kindStyleFor(BuildContext context, String? kind) => switch (kind) {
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
  'camera_only' => const _KindStyle('Cam', success, Icons.videocam_rounded),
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
  'image' => const _KindStyle('Image', Color(0xff22d3ee), Icons.image_outlined),
  'audio' => const _KindStyle(
    'Audio',
    Color(0xffa78bfa),
    Icons.graphic_eq_rounded,
  ),
  'script' => const _KindStyle(
    'Script',
    Color(0xff2dd4bf),
    Icons.description_outlined,
  ),
  'flattened_legacy' => _KindStyle(
    'Legacy',
    Theme.of(context).colorScheme.onSurfaceVariant,
    Icons.movie_outlined,
  ),
  _ => _KindStyle(
    'Media',
    Theme.of(context).colorScheme.onSurfaceVariant,
    Icons.video_file_outlined,
  ),
};

class _AssetsPanelState extends State<AssetsPanel> {
  late final TextEditingController _searchController;
  final Map<String, Future<String?>> _thumbnailCache = {};
  String? _currentFolderId;
  bool _isGridView = true;
  String? _hoveredFolderId;
  String? _hoveredAssetId;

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
      _currentFolderId = null;
    } else if (_currentFolderId != null && !_folderExists(_currentFolderId!)) {
      _currentFolderId = null;
    }
    if (widget.searchQuery != null &&
        widget.searchQuery != oldWidget.searchQuery &&
        widget.searchQuery != _searchController.text) {
      _searchController.text = widget.searchQuery!;
    }
  }

  bool _folderExists(String folderId) {
    final key = folderId.toLowerCase();
    return widget.folders.any(
      (f) => (f['id'] as String?)?.toLowerCase() == key,
    );
  }

  Json? _folderById(String folderId) {
    final key = folderId.toLowerCase();
    for (final f in widget.folders) {
      if ((f['id'] as String?)?.toLowerCase() == key) return f;
    }
    return null;
  }

  bool _sameFolderId(String? a, String? b) {
    if (a == null || a.isEmpty) return b == null || b.isEmpty;
    if (b == null || b.isEmpty) return false;
    return a.toLowerCase() == b.toLowerCase();
  }

  List<Json> _breadcrumbFolders() {
    final chain = <Json>[];
    final visited = <String>{};
    var cursor = _currentFolderId;
    while (cursor != null && cursor.isNotEmpty) {
      final key = cursor.toLowerCase();
      if (!visited.add(key)) break;
      final folder = _folderById(cursor);
      if (folder == null) break;
      chain.add(folder);
      cursor = folder['parentId'] as String?;
    }
    return chain.reversed.toList();
  }

  List<Json> get _childFolders =>
      [
        for (final f in widget.folders)
          if (_sameFolderId(f['parentId'] as String?, _currentFolderId)) f,
      ]..sort(
        (a, b) => (a['name'] as String? ?? '').toLowerCase().compareTo(
          (b['name'] as String? ?? '').toLowerCase(),
        ),
      );

  int _directItemCount(String folderId) {
    var count = 0;
    for (final f in widget.folders) {
      if (_sameFolderId(f['parentId'] as String?, folderId)) count++;
    }
    for (final a in widget.assets) {
      if (_sameFolderId(a['folderId'] as String?, folderId)) count++;
    }
    return count;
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
    if (q.isNotEmpty) {
      return [
        for (final asset in widget.assets)
          if (_matchesQuery(asset, q)) asset,
      ];
    }
    return [
      for (final asset in widget.assets)
        if (_sameFolderId(asset['folderId'] as String?, _currentFolderId))
          asset,
    ];
  }

  bool _matchesQuery(Json asset, String q) {
    final label = (asset['label'] as String? ?? '').toLowerCase();
    final kind = (asset['kind'] as String? ?? '').toLowerCase();
    final styleLabel = _kindStyleFor(
      context,
      asset['kind'] as String?,
    ).label.toLowerCase();
    final meta = asset['metadata'] is Map ? asset['metadata'] as Map : null;
    final prompt = (meta?['prompt'] as String? ?? '').toLowerCase();
    final scriptText = _scriptTextFor(asset).toLowerCase();
    return label.contains(q) ||
        kind.contains(q) ||
        styleLabel.contains(q) ||
        prompt.contains(q) ||
        scriptText.contains(q);
  }

  Future<void> _rename(Json asset) async {
    final id = asset['id'] as String?;
    if (id == null || id.isEmpty) return;
    final current = asset['label'] as String? ?? 'Asset';
    final next = await askName(context, 'Rename asset', current);
    if (next == null || !mounted) return;
    widget.onRenameAsset(id, next);
  }

  Future<void> _createFolderDialog({String? parentId}) async {
    if (widget.onCreateFolder == null) return;
    final name = await askName(
      context,
      parentId == null ? 'New folder' : 'New subfolder',
      '',
    );
    if (name == null || name.trim().isEmpty || !mounted) return;
    widget.onCreateFolder!(name.trim(), parentId);
  }

  Future<void> _renameFolderDialog(Json folder) async {
    if (widget.onRenameFolder == null) return;
    final id = folder['id'] as String?;
    if (id == null || id.isEmpty) return;
    final current = folder['name'] as String? ?? 'Folder';
    final next = await askName(context, 'Rename folder', current);
    if (next == null || next.trim().isEmpty || !mounted) return;
    widget.onRenameFolder!(id, next.trim());
  }

  Future<void> _confirmAndDeleteFolder(Json folder) async {
    if (widget.onDeleteFolder == null) return;
    final id = folder['id'] as String?;
    if (id == null || id.isEmpty) return;
    final name = folder['name'] as String? ?? 'Folder';
    final parentId = folder['parentId'] as String?;
    final count = _directItemCount(id);

    String strategy;
    if (count == 0) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Delete folder?'),
          content: Text('Delete empty folder “$name”?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: recordRed),
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Delete'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      strategy = 'reject_if_non_empty';
    } else {
      final chosen = await showDialog<String>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text('Delete “$name”?'),
          content: Text(
            'This folder contains $count ${count == 1 ? "item" : "items"}. Choose what to do with its contents. Media assets will be kept safe.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('Cancel'),
            ),
            if (parentId != null && parentId.isNotEmpty)
              OutlinedButton(
                onPressed: () => Navigator.pop(c, 'move_to_parent'),
                child: const Text('Move to parent'),
              ),
            FilledButton(
              onPressed: () => Navigator.pop(c, 'move_to_root'),
              child: const Text('Move contents to root'),
            ),
          ],
        ),
      );
      if (chosen == null || !mounted) return;
      strategy = chosen;
    }

    try {
      await widget.onDeleteFolder!(id, strategy);
      if (mounted && _sameFolderId(_currentFolderId, id)) {
        setState(() => _currentFolderId = parentId);
      }
    } catch (error) {
      if (mounted) message(context, error);
    }
  }

  Future<void> _moveAssetDialog(Json asset) async {
    if (widget.onMoveAssetToFolder == null) return;
    final assetId = asset['id'] as String?;
    if (assetId == null || assetId.isEmpty) return;
    final currentFolderId = asset['folderId'] as String?;
    final sortedFolders = [...widget.folders]
      ..sort(
        (a, b) => (a['name'] as String? ?? '').toLowerCase().compareTo(
          (b['name'] as String? ?? '').toLowerCase(),
        ),
      );

    final selected = await showDialog<(bool, String?)>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Move to folder'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360, maxHeight: 320),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.home_outlined, size: 18),
                  title: const Text('Root'),
                  selected: currentFolderId == null || currentFolderId.isEmpty,
                  onTap: () => Navigator.pop(c, (true, null)),
                ),
                for (final f in sortedFolders)
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.folder_outlined, size: 18),
                    title: Text(
                      f['name'] as String? ?? 'Folder',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    selected: _sameFolderId(
                      currentFolderId,
                      f['id'] as String?,
                    ),
                    onTap: () => Navigator.pop(c, (true, f['id'] as String?)),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
    if (selected == null || !mounted) return;
    widget.onMoveAssetToFolder!(assetId, selected.$2);
  }

  Future<void> _editAssetDetailsDialog(Json asset) async {
    if (widget.onUpdateAsset == null) return;
    final assetId = asset['id'] as String?;
    if (assetId == null || assetId.isEmpty) return;
    final meta = asset['metadata'] is Map
        ? Map<String, dynamic>.from(asset['metadata'] as Map)
        : const <String, dynamic>{};

    final result =
        await showDialog<
          ({
            String label,
            String prompt,
            String scriptBeatRef,
            String transcriptRef,
          })
        >(
          context: context,
          builder: (_) => _EditAssetDetailsDialog(
            initialLabel: asset['label'] as String? ?? '',
            initialPrompt: meta['prompt'] as String? ?? '',
            initialScriptBeatRef: meta['scriptBeatRef'] as String? ?? '',
            initialTranscriptRef: meta['transcriptRef'] as String? ?? '',
          ),
        );
    if (result == null || !mounted) return;
    widget.onUpdateAsset!(
      assetId,
      label: result.label,
      prompt: result.prompt,
      scriptBeatRef: result.scriptBeatRef,
      transcriptRef: result.transcriptRef,
    );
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
              ? '“$label” will be removed from this project’s media pool. Any original files stored outside RECedit are left untouched.'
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
        side: BorderSide(color: Theme.of(context).colorScheme.outline),
        backgroundColor: Theme.of(context).colorScheme.surfaceContainer,
      ),
      onPressed: onPressed,
      icon: Icon(
        icon,
        size: 14,
        color: onPressed == null
            ? Theme.of(context).colorScheme.onSurfaceVariant
                  .withValues(alpha: 0.45)
            : (iconColor == null
                  ? null
                  : Theme.of(context).colorScheme.legible(iconColor)),
      ),
      label: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: onPressed == null
              ? Theme.of(context).colorScheme.onSurfaceVariant
                    .withValues(alpha: 0.45)
              : Theme.of(context).colorScheme.onSurface,
        ),
      ),
    );
    return tooltip == null ? btn : Tooltip(message: tooltip, child: btn);
  }

  /// Every way to add something, in one menu so that the assets keep the room.
  Widget _addMenu() {
    final enabled = widget.supportsMultiClip;
    PopupMenuItem<VoidCallback> item(
      IconData icon,
      String label,
      Color color,
      VoidCallback action,
    ) => PopupMenuItem(
      value: action,
      height: 40,
      child: Row(
        children: [
          Icon(
            icon,
            size: 17,
            color: Theme.of(context).colorScheme.legible(color),
          ),
          const SizedBox(width: 10),
          Flexible(child: Text(label, overflow: TextOverflow.ellipsis)),
        ],
      ),
    );
    return PopupMenuButton<VoidCallback>(
      key: const ValueKey('add-asset-menu'),
      tooltip: enabled
          ? 'Record, import or create an asset'
          : 'Adding assets is currently available on macOS.',
      enabled: enabled || widget.onCreateFolder != null,
      position: PopupMenuPosition.under,
      onSelected: (action) => action(),
      itemBuilder: (_) => [
        if (enabled) ...[
          item(
            Icons.file_upload_outlined,
            'Import media',
            const Color(0xff60a5fa),
            () => unawaited(widget.onImportMedia()),
          ),
          item(
            Icons.screen_share_rounded,
            'Record screen + camera',
            accent,
            () => unawaited(widget.onRecordScreen(CaptureMode.screenCamera)),
          ),
          item(
            Icons.desktop_windows_rounded,
            'Record screen only',
            accent,
            () => unawaited(widget.onRecordScreen(CaptureMode.screenOnly)),
          ),
          item(
            Icons.videocam_rounded,
            'Record camera',
            success,
            () => unawaited(widget.onRecordCamera()),
          ),
          item(
            Icons.auto_awesome_outlined,
            'AI clip slot',
            warn,
            widget.onCreateAiSlot,
          ),
          if (widget.onCreateVoice case final create?)
            item(
              Icons.record_voice_over_outlined,
              'Create voice',
              const Color(0xffa78bfa),
              () => unawaited(create()),
            ),
        ],
        if (widget.onCreateFolder != null) ...[
          if (enabled) const PopupMenuDivider(),
          item(
            Icons.create_new_folder_outlined,
            'New folder',
            Theme.of(context).colorScheme.onSurfaceVariant,
            () => unawaited(_createFolderDialog(parentId: _currentFolderId)),
          ),
        ],
      ],
      child: IgnorePointer(
        child: _actionButton(
          icon: Icons.add_rounded,
          label: 'Add',
          iconColor: accent,
          onPressed: enabled || widget.onCreateFolder != null ? () {} : null,
        ),
      ),
    );
  }

  Widget _unsupportedNote() => Container(
    margin: const EdgeInsets.only(top: 8),
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
    decoration: BoxDecoration(
      color: warn.withValues(alpha: 0.1),
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: warn.withValues(alpha: 0.3)),
    ),
    child: Row(
      children: [
        Icon(
          Icons.info_outline,
          size: 14,
          color: Theme.of(context).colorScheme.legible(warn),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            'Multi-clip creation is available on macOS. You can still inspect existing assets.',
            style: TextStyle(
              fontSize: 11,
              color: Theme.of(context).colorScheme.legible(warn),
            ),
          ),
        ),
      ],
    ),
  );

  bool _isScriptAsset(Json asset) => asset['kind'] == 'script';

  String _scriptTextFor(Json asset) {
    final meta = asset['metadata'] is Map ? asset['metadata'] as Map : null;
    final fromMeta = meta?['scriptText'];
    if (fromMeta is String) return fromMeta;
    final fromDirect = asset['scriptText'];
    if (fromDirect is String) return fromDirect;
    return '';
  }

  Future<void> _openScriptDialog(Json asset) => showScriptAssetDialog(
    context,
    asset: asset,
    onSave: widget.onUpdateScriptAsset,
  );

  Future<void> _copyScript(Json asset) async {
    final text = _scriptTextFor(asset);
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Script copied to clipboard'),
          duration: Duration(seconds: 2),
        ),
      );
    }
  }

  bool _isImageAsset(Json asset) =>
      (asset['kind'] as String?) == 'image' &&
      (asset['relativeMediaPath'] as String?)?.isNotEmpty == true;

  bool _isAudioAsset(Json asset) => asset['kind'] == 'audio';

  String _previewLabel(Json asset) => _isImageAsset(asset)
      ? 'Preview image'
      : _isAudioAsset(asset)
      ? 'Play audio'
      : 'Preview video';

  /// Video and audio: both play in the preview.
  bool _isPlayableAsset(Json asset) {
    final kind = asset['kind'] as String?;
    final relativePath = asset['relativeMediaPath'] as String?;
    return kind != 'ai_placeholder' &&
        kind != 'image' &&
        kind != 'script' &&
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
      onCopyAiPrompt: _isAudioAsset(asset)
          ? null
          : () => widget.onCopyAiPrompt(asset),
    );
  }

  Widget _thumbnail(Json asset, {bool fillGrid = false}) {
    final id = asset['id'] as String? ?? '';
    final kind = asset['kind'] as String?;
    final durationMs = (asset['mediaDurationMs'] as num?)?.toInt() ?? 0;
    final relativePath = asset['relativeMediaPath'] as String?;
    final style = _kindStyleFor(context, kind);
    final br = fillGrid
        ? const BorderRadius.vertical(top: Radius.circular(11))
        : BorderRadius.circular(8);

    Widget wrapSize(Widget child) => fillGrid
        ? AspectRatio(aspectRatio: 16 / 9, child: child)
        : SizedBox(width: 84, height: 54, child: child);

    Widget kindBadge() => Positioned(
      left: 6,
      top: 6,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.mediaBadge
              .withValues(alpha: 0.84),
          borderRadius: pillRadius,
          border: Border.all(color: style.color.withValues(alpha: 0.45)),
        ),
        child: Text(
          style.label,
          style: TextStyle(
            fontSize: 9.5,
            fontWeight: FontWeight.w700,
            color: Theme.of(context).colorScheme.legible(style.color),
          ),
        ),
      ),
    );

    if (_isScriptAsset(asset)) {
      final words = _scriptWordCount(_scriptTextFor(asset));
      final wordLabel = _wordCountLabel(words);
      return Tooltip(
        message: 'View / Edit script',
        child: InkWell(
          borderRadius: br,
          onTap: () => unawaited(_openScriptDialog(asset)),
          child: wrapSize(
            Stack(
              fit: StackFit.expand,
              children: [
                Container(
                  decoration: BoxDecoration(
                    color: style.color.withValues(alpha: 0.09),
                    borderRadius: br,
                    border: fillGrid
                        ? null
                        : Border.all(
                            color: style.color.withValues(alpha: 0.35),
                          ),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        style.icon,
                        size: fillGrid ? 28 : 18,
                        color: Theme.of(context).colorScheme
                            .legible(style.color),
                      ),
                      if (!fillGrid) ...[
                        const SizedBox(height: 3),
                        Text(
                          wordLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w600,
                            color: Theme.of(context).colorScheme
                                .legible(style.color),
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (fillGrid) kindBadge(),
                if (fillGrid)
                  Positioned(
                    right: 6,
                    bottom: 6,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.mediaBadge
                            .withValues(alpha: 0.85),
                        borderRadius: pillRadius,
                      ),
                      child: Text(
                        wordLabel,
                        style: TextStyle(
                          fontSize: 9,
                          fontWeight: FontWeight.w600,
                          color: Theme.of(context).colorScheme.onSurface,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    }

    if (kind == 'ai_placeholder' || relativePath == null) {
      return wrapSize(
        Stack(
          fit: StackFit.expand,
          children: [
            CustomPaint(
              painter: _DashedRectPainter(
                color: style.color.withValues(alpha: 0.6),
                borderRadius: fillGrid ? 11 : 8,
              ),
              child: Container(
                decoration: BoxDecoration(
                  color: style.color.withValues(alpha: 0.08),
                  borderRadius: br,
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      style.icon,
                      size: fillGrid ? 22 : 16,
                      color: Theme.of(context).colorScheme.legible(style.color),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      formatShortMs(durationMs),
                      style: TextStyle(
                        fontSize: fillGrid ? 10.5 : 10,
                        fontWeight: FontWeight.w600,
                        color: Theme.of(context).colorScheme
                            .legible(style.color),
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (fillGrid) kindBadge(),
          ],
        ),
      );
    }

    final isImg = _isImageAsset(asset);
    return Tooltip(
      message: _previewLabel(asset),
      child: InkWell(
        borderRadius: br,
        onTap: () => unawaited(_previewAsset(asset)),
        child: ClipRRect(
          borderRadius: br,
          child: wrapSize(
            Stack(
              fit: StackFit.expand,
              children: [
                if (_isAudioAsset(asset))
                  ColoredBox(color: style.color.withValues(alpha: 0.12))
                else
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
                if (fillGrid) kindBadge(),
                if (!isImg)
                  Center(
                    child: Container(
                      width: fillGrid ? 30 : 24,
                      height: fillGrid ? 30 : 24,
                      decoration: BoxDecoration(
                        color: appBackground.withValues(alpha: 0.68),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.72),
                        ),
                      ),
                      child: Icon(
                        _isAudioAsset(asset)
                            ? style.icon
                            : Icons.play_arrow_rounded,
                        size: fillGrid ? 19 : 16,
                        color: Colors.white,
                      ),
                    ),
                  ),
                Positioned(
                  right: fillGrid ? 6 : 4,
                  bottom: fillGrid ? 6 : 4,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.mediaBadge
                          .withValues(alpha: 0.85),
                      borderRadius: pillRadius,
                    ),
                    child: Text(
                      isImg ? 'IMG' : formatShortMs(durationMs),
                      style: TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.w600,
                        color: Theme.of(context).colorScheme.onSurface,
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
    color: Theme.of(context).colorScheme.surfaceContainerHigh,
    child: Center(
      child: Icon(
        style.icon,
        size: 18,
        color: style.color.withValues(alpha: 0.85),
      ),
    ),
  );

  Widget _assetMenuButton(
    Json asset,
    int usedCount,
    bool canReveal, {
    double iconSize = 18,
    double buttonSize = 32,
  }) => PopupMenuButton<_AssetMenuAction>(
    tooltip: 'Asset actions',
    icon: Icon(
      Icons.more_horiz_rounded,
      size: iconSize,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    ),
    padding: EdgeInsets.zero,
    constraints: const BoxConstraints(minWidth: 180),
    style: IconButton.styleFrom(
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      minimumSize: Size.square(buttonSize),
      maximumSize: Size.square(buttonSize),
    ),
    onSelected: (action) {
      switch (action) {
        case _AssetMenuAction.preview:
          unawaited(_previewAsset(asset));
        case _AssetMenuAction.viewScript:
          unawaited(_openScriptDialog(asset));
        case _AssetMenuAction.addAtPlayhead:
          widget.onAddAtPlayhead(asset);
        case _AssetMenuAction.appendToEnd:
          widget.onAppendToEnd(asset);
        case _AssetMenuAction.moveToFolder:
          unawaited(_moveAssetDialog(asset));
        case _AssetMenuAction.editDetails:
          unawaited(_editAssetDetailsDialog(asset));
        case _AssetMenuAction.rename:
          unawaited(_rename(asset));
        case _AssetMenuAction.reveal:
          unawaited(_reveal(asset));
        case _AssetMenuAction.copyPrompt:
          widget.onCopyAiPrompt(asset);
        case _AssetMenuAction.copyScript:
          unawaited(_copyScript(asset));
        case _AssetMenuAction.delete:
          unawaited(_confirmAndDelete(asset, usedCount));
      }
    },
    itemBuilder: (_) {
      if (_isScriptAsset(asset)) {
        return [
          const PopupMenuItem(
            value: _AssetMenuAction.viewScript,
            child: Text('View / Edit script'),
          ),
          const PopupMenuItem(
            value: _AssetMenuAction.rename,
            child: Text('Rename'),
          ),
          if (widget.onMoveAssetToFolder != null)
            const PopupMenuItem(
              value: _AssetMenuAction.moveToFolder,
              child: Text('Move to folder…'),
            ),
          const PopupMenuItem(
            value: _AssetMenuAction.copyScript,
            child: Text('Copy Script'),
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
                color: usedCount > 0
                    ? Theme.of(context).colorScheme.onSurfaceVariant
                    : recordRed,
              ),
            ),
          ),
        ];
      }
      return [
        if (_isPlayableAsset(asset) || _isImageAsset(asset))
          PopupMenuItem(
            value: _AssetMenuAction.preview,
            child: Text(_previewLabel(asset)),
          ),
        const PopupMenuItem(
          value: _AssetMenuAction.addAtPlayhead,
          child: Text('Add at playhead'),
        ),
        const PopupMenuItem(
          value: _AssetMenuAction.appendToEnd,
          child: Text('Append to end'),
        ),
        if (widget.onMoveAssetToFolder != null)
          const PopupMenuItem(
            value: _AssetMenuAction.moveToFolder,
            child: Text('Move to folder…'),
          ),
        if (widget.onUpdateAsset != null)
          const PopupMenuItem(
            value: _AssetMenuAction.editDetails,
            child: Text('Edit details…'),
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
        if (!_isAudioAsset(asset))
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
              color: usedCount > 0
                  ? Theme.of(context).colorScheme.onSurfaceVariant
                  : recordRed,
            ),
          ),
        ),
      ];
    },
  );

  Widget _folderMenuButton(
    Json folder,
    String folderId, {
    double iconSize = 18,
    double buttonSize = 30,
  }) => PopupMenuButton<_FolderMenuAction>(
    tooltip: 'Folder actions',
    icon: Icon(
      Icons.more_horiz_rounded,
      size: iconSize,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    ),
    padding: EdgeInsets.zero,
    constraints: const BoxConstraints(minWidth: 160),
    style: IconButton.styleFrom(
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      minimumSize: Size.square(buttonSize),
      maximumSize: Size.square(buttonSize),
    ),
    onSelected: (action) {
      switch (action) {
        case _FolderMenuAction.rename:
          unawaited(_renameFolderDialog(folder));
        case _FolderMenuAction.newSubfolder:
          unawaited(_createFolderDialog(parentId: folderId));
        case _FolderMenuAction.delete:
          unawaited(_confirmAndDeleteFolder(folder));
      }
    },
    itemBuilder: (_) => [
      if (widget.onRenameFolder != null)
        const PopupMenuItem(
          value: _FolderMenuAction.rename,
          child: Text('Rename'),
        ),
      if (widget.onCreateFolder != null)
        const PopupMenuItem(
          value: _FolderMenuAction.newSubfolder,
          child: Text('New subfolder'),
        ),
      if (widget.onDeleteFolder != null) ...[
        const PopupMenuDivider(),
        const PopupMenuItem(
          value: _FolderMenuAction.delete,
          child: Text('Delete', style: TextStyle(color: recordRed)),
        ),
      ],
    ],
  );

  Widget _wrapDraggableAsset({
    required Json asset,
    required _KindStyle style,
    required String label,
    required int durationMs,
    required Widget child,
  }) => Draggable<Json>(
    data: asset,
    affinity: Axis.horizontal,
    dragAnchorStrategy: pointerDragAnchorStrategy,
    feedback: Material(
      color: Colors.transparent,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerHigh,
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
            Icon(
              style.icon,
              size: 15,
              color: Theme.of(context).colorScheme.legible(style.color),
            ),
            const SizedBox(width: 8),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: Theme.of(context).colorScheme.onSurface,
              ),
            ),
            const SizedBox(width: 6),
            Text(
              _isScriptAsset(asset)
                  ? _wordCountLabel(_scriptWordCount(_scriptTextFor(asset)))
                  : formatShortMs(durationMs),
              style: TextStyle(
                fontSize: 11,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    ),
    childWhenDragging: Opacity(opacity: 0.45, child: child),
    child: child,
  );

  Widget _usagePill(int usedCount, {bool compact = false}) => Container(
    padding: EdgeInsets.symmetric(
      horizontal: compact ? 5 : 6,
      vertical: compact ? 1.5 : 2,
    ),
    decoration: BoxDecoration(
      color: usedCount > 0
          ? success.withValues(alpha: 0.12)
          : Theme.of(context).colorScheme.surfaceContainerHigh,
      borderRadius: pillRadius,
      border: Border.all(
        color: usedCount > 0
            ? success.withValues(alpha: 0.35)
            : Theme.of(context).colorScheme.outlineVariant,
      ),
    ),
    child: Text(
      usedCount > 0 ? 'Used ×$usedCount' : 'Unused',
      style: TextStyle(
        fontSize: compact ? 9.5 : 10,
        fontWeight: FontWeight.w600,
        color: usedCount > 0
            ? Theme.of(context).colorScheme.legible(success)
            : Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
  );

  Widget _referencePill({bool compact = false}) {
    const color = Color(0xff2dd4bf);
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 5 : 6,
        vertical: compact ? 1.5 : 2,
      ),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: pillRadius,
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Text(
        'Reference',
        style: TextStyle(
          fontSize: compact ? 9.5 : 10,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }

  Widget _assetGridCard(Json asset) {
    final id = asset['id'] as String? ?? '';
    final label = asset['label'] as String? ?? 'Untitled Asset';
    final kind = asset['kind'] as String?;
    final isScript = _isScriptAsset(asset);
    final scriptText = isScript ? _scriptTextFor(asset) : '';
    final style = _kindStyleFor(context, kind);
    final durationMs = (asset['mediaDurationMs'] as num?)?.toInt() ?? 0;
    final width = (asset['width'] as num?)?.toInt() ?? 0;
    final height = (asset['height'] as num?)?.toInt() ?? 0;
    final relativePath = asset['relativeMediaPath'] as String?;
    final usedCount = clipUsedCount(widget.clips, id);
    final canReveal =
        !isScript && widget.supportsRevealInFileManager && relativePath != null;
    final hovering = _hoveredAssetId == id;

    final cardContent = MouseRegion(
      onEnter: (_) => setState(() => _hoveredAssetId = id),
      onExit: (_) {
        if (_hoveredAssetId == id) setState(() => _hoveredAssetId = null);
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        decoration: BoxDecoration(
          color: hovering
              ? Theme.of(context).colorScheme.surfaceContainerHigh
              : Theme.of(context).colorScheme.surfaceContainer,
          borderRadius: BorderRadius.circular(11),
          border: Border.all(
            color: hovering
                ? accent.withValues(alpha: 0.55)
                : Theme.of(context).colorScheme.outlineVariant,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            _thumbnail(asset, fillGrid: true),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 7, 8, 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: Theme.of(context).colorScheme.onSurface,
                          ),
                        ),
                      ),
                      if (!isScript && kind != 'audio')
                        Tooltip(
                          message: 'Copy AI Prompt',
                          child: IconButton(
                            style: IconButton.styleFrom(
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            constraints: const BoxConstraints.tightFor(
                              width: 24,
                              height: 24,
                            ),
                            padding: EdgeInsets.zero,
                            iconSize: 13.5,
                            onPressed: () => widget.onCopyAiPrompt(asset),
                            icon: Icon(
                              Icons.auto_awesome_outlined,
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant,
                            ),
                          ),
                        ),
                      _assetMenuButton(
                        asset,
                        usedCount,
                        canReveal,
                        iconSize: 16,
                        buttonSize: 24,
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 5,
                    runSpacing: 3,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (isScript)
                        _referencePill(compact: true)
                      else
                        _usagePill(usedCount, compact: true),
                      Text(
                        isScript
                            ? '${scriptText.length} chars'
                            : kind == 'image'
                            ? '$width×$height'
                            : kind == 'audio'
                            ? formatShortMs(durationMs)
                            : '${formatShortMs(durationMs)} · $width×$height',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 9.5,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
              child: isScript
                  ? Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          backgroundColor: Theme.of(context)
                              .colorScheme
                              .surfaceContainerHigh,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          minimumSize: const Size(0, 24),
                        ),
                        onPressed: () => unawaited(_openScriptDialog(asset)),
                        icon: const Icon(
                          Icons.description_outlined,
                          size: 13,
                          color: Color(0xff2dd4bf),
                        ),
                        label: const Text(
                          'View Script',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 10),
                        ),
                      ),
                    )
                  : Wrap(
                      spacing: 4,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        TextButton.icon(
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            backgroundColor: Theme.of(context)
                                .colorScheme
                                .surfaceContainerHigh,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 4,
                            ),
                            minimumSize: const Size(0, 24),
                          ),
                          onPressed: () => widget.onAddAtPlayhead(asset),
                          icon: const Icon(Icons.add_rounded, size: 13),
                          label: const Text(
                            'Add at playhead',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 10),
                          ),
                        ),
                        TextButton.icon(
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 4,
                            ),
                            minimumSize: const Size(0, 24),
                          ),
                          onPressed: () => widget.onAppendToEnd(asset),
                          icon: const Icon(
                            Icons.playlist_add_rounded,
                            size: 13,
                          ),
                          label: const Text(
                            'Append',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 10),
                          ),
                        ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );

    return _wrapDraggableAsset(
      asset: asset,
      style: style,
      label: label,
      durationMs: durationMs,
      child: cardContent,
    );
  }

  Widget _assetCard(Json asset) {
    final id = asset['id'] as String? ?? '';
    final label = asset['label'] as String? ?? 'Untitled Asset';
    final kind = asset['kind'] as String?;
    final isScript = _isScriptAsset(asset);
    final scriptText = isScript ? _scriptTextFor(asset) : '';
    final scriptWords = isScript ? _scriptWordCount(scriptText) : 0;
    final style = _kindStyleFor(context, kind);
    final durationMs = (asset['mediaDurationMs'] as num?)?.toInt() ?? 0;
    final width = (asset['width'] as num?)?.toInt() ?? 0;
    final height = (asset['height'] as num?)?.toInt() ?? 0;
    final relativePath = asset['relativeMediaPath'] as String?;
    final usedCount = clipUsedCount(widget.clips, id);
    final canReveal =
        !isScript && widget.supportsRevealInFileManager && relativePath != null;
    final hovering = _hoveredAssetId == id;

    final cardContent = MouseRegion(
      onEnter: (_) => setState(() => _hoveredAssetId = id),
      onExit: (_) {
        if (_hoveredAssetId == id) setState(() => _hoveredAssetId = null);
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: hovering
              ? Theme.of(context).colorScheme.surfaceContainerHigh
              : Theme.of(context).colorScheme.surfaceContainer,
          borderRadius: radius,
          border: Border.all(
            color: hovering
                ? accent.withValues(alpha: 0.55)
                : Theme.of(context).colorScheme.outlineVariant,
          ),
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
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: Theme.of(context).colorScheme.onSurface,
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
                                color: Theme.of(context).colorScheme
                                    .legible(style.color),
                              ),
                            ),
                          ),
                          if (isScript)
                            _referencePill()
                          else
                            _usagePill(usedCount),
                        ],
                      ),
                      const SizedBox(height: 5),
                      Text(
                        isScript
                            ? '${_wordCountLabel(scriptWords)}  ·  ${scriptText.length} chars'
                            : kind == 'image'
                            ? 'Static (5s default)  ·  $width×$height'
                            : kind == 'audio'
                            ? formatShortMs(durationMs)
                            : '${formatShortMs(durationMs)}  ·  $width×$height',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
                _assetMenuButton(asset, usedCount, canReveal),
              ],
            ),
            const SizedBox(height: 8),
            if (isScript)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    backgroundColor: Theme.of(context)
                        .colorScheme
                        .surfaceContainerHigh,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    minimumSize: const Size(0, 28),
                  ),
                  onPressed: () => unawaited(_openScriptDialog(asset)),
                  icon: const Icon(
                    Icons.description_outlined,
                    size: 14,
                    color: Color(0xff2dd4bf),
                  ),
                  label: const Text(
                    'View Script',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11),
                  ),
                ),
              )
            else
              Wrap(
                spacing: 4,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      backgroundColor: Theme.of(context)
                          .colorScheme
                          .surfaceContainerHigh,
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
                  if (kind != 'audio')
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
                        icon: Icon(
                          Icons.auto_awesome_outlined,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                ],
              ),
          ],
        ),
      ),
    );

    return _wrapDraggableAsset(
      asset: asset,
      style: style,
      label: label,
      durationMs: durationMs,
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
            const ExcludeSemantics(child: BrandMark(size: 44)),
            const SizedBox(height: 12),
            Text(
              'No assets in this project yet',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: Theme.of(context).colorScheme.onSurface,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Record a screen or camera take, reserve an AI clip slot, or import existing footage.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
                height: 1.35,
              ),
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
          Icon(
            Icons.search_off_rounded,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
            size: 28,
          ),
          const SizedBox(height: 8),
          Text(
            'No matching assets',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: Theme.of(context).colorScheme.onSurface,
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

  Widget _breadcrumbBar() {
    final chain = _breadcrumbFolders();
    if (chain.isEmpty) return const SizedBox.shrink();

    Widget segment(String label, String? targetFolderId, bool isCurrent) {
      final chip = InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: isCurrent
            ? null
            : () => setState(() => _currentFolderId = targetFolderId),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11,
              fontWeight: isCurrent ? FontWeight.w600 : FontWeight.w500,
              color: isCurrent
                  ? Theme.of(context).colorScheme.onSurface
                  : accent,
            ),
          ),
        ),
      );
      if (widget.onMoveAssetToFolder == null || isCurrent) return chip;
      return DragTarget<Json>(
        onWillAcceptWithDetails: (details) {
          final id = details.data['id'] as String?;
          return id != null && id.isNotEmpty;
        },
        onAcceptWithDetails: (details) {
          final assetId = details.data['id'] as String?;
          if (assetId != null && assetId.isNotEmpty) {
            widget.onMoveAssetToFolder!(assetId, targetFolderId);
          }
        },
        builder: (_, candidateData, _) {
          final hovering = candidateData.isNotEmpty;
          return AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            decoration: BoxDecoration(
              color: hovering
                  ? accent.withValues(alpha: 0.2)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: hovering ? accent : Colors.transparent),
            ),
            child: chip,
          );
        },
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            segment('Root', null, false),
            for (var i = 0; i < chain.length; i++) ...[
              Icon(
                Icons.chevron_right_rounded,
                size: 14,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
              segment(
                chain[i]['name'] as String? ?? 'Folder',
                chain[i]['id'] as String?,
                i == chain.length - 1,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _folderGridTile(Json folder) {
    final folderId = folder['id'] as String? ?? '';
    final name = folder['name'] as String? ?? 'Folder';
    final count = _directItemCount(folderId);
    final countLabel = count == 0
        ? 'Empty'
        : count == 1
        ? '1 item'
        : '$count items';

    Widget buildTile(bool isDragOver) {
      final isHover = _hoveredFolderId == folderId;
      final fillColor = isDragOver
          ? accent.withValues(alpha: 0.16)
          : isHover
          ? Theme.of(context).colorScheme.surfaceContainerHigh
          : Theme.of(context).colorScheme.surfaceContainer;
      final borderColor = isDragOver
          ? accent
          : isHover
          ? accent.withValues(alpha: 0.55)
          : Theme.of(context).colorScheme.outlineVariant;
      final iconColor = isDragOver
          ? accent
          : Theme.of(context).colorScheme.legible(warn);

      return MouseRegion(
        onEnter: (_) => setState(() => _hoveredFolderId = folderId),
        onExit: (_) {
          if (_hoveredFolderId == folderId) {
            setState(() => _hoveredFolderId = null);
          }
        },
        child: InkWell(
          borderRadius: BorderRadius.circular(11),
          onTap: () => setState(() => _currentFolderId = folderId),
          child: SizedBox(
            height: 126,
            child: CustomPaint(
              painter: _FolderShapePainter(
                fillColor: fillColor,
                borderColor: borderColor,
                strokeWidth: isDragOver ? 1.6 : 1.0,
                tabHeight: 11,
                cornerRadius: 10,
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 20, 10, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          (isDragOver || isHover)
                              ? Icons.folder_open_rounded
                              : Icons.folder_rounded,
                          size: 28,
                          color: iconColor,
                        ),
                        const Spacer(),
                        if (widget.onRenameFolder != null ||
                            widget.onCreateFolder != null ||
                            widget.onDeleteFolder != null)
                          _folderMenuButton(
                            folder,
                            folderId,
                            iconSize: 16,
                            buttonSize: 24,
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Expanded(
                      child: Align(
                        alignment: Alignment.topLeft,
                        child: Text(
                          name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: Theme.of(context).colorScheme.onSurface,
                            height: 1.25,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      countLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10.5,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    if (widget.onMoveAssetToFolder == null) return buildTile(false);

    return DragTarget<Json>(
      onWillAcceptWithDetails: (details) {
        final assetId = details.data['id'] as String?;
        return assetId != null && assetId.isNotEmpty;
      },
      onAcceptWithDetails: (details) {
        final assetId = details.data['id'] as String?;
        if (assetId != null && assetId.isNotEmpty) {
          widget.onMoveAssetToFolder!(assetId, folderId);
        }
      },
      builder: (_, candidateData, _) => buildTile(candidateData.isNotEmpty),
    );
  }

  Widget _folderRow(Json folder) {
    final folderId = folder['id'] as String? ?? '';
    final name = folder['name'] as String? ?? 'Folder';
    final count = _directItemCount(folderId);

    Widget buildTile(bool isDragOver) {
      final isHover = _hoveredFolderId == folderId;
      return MouseRegion(
        onEnter: (_) => setState(() => _hoveredFolderId = folderId),
        onExit: (_) {
          if (_hoveredFolderId == folderId) {
            setState(() => _hoveredFolderId = null);
          }
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: isDragOver
                ? accent.withValues(alpha: 0.14)
                : isHover
                ? Theme.of(context).colorScheme.surfaceContainerHigh
                : Theme.of(context).colorScheme.surfaceContainer,
            borderRadius: radius,
            border: Border.all(
              color: isDragOver
                  ? accent
                  : isHover
                  ? accent.withValues(alpha: 0.5)
                  : Theme.of(context).colorScheme.outlineVariant,
              width: isDragOver ? 1.5 : 1,
            ),
          ),
          child: Row(
            children: [
              Icon(
                (isDragOver || isHover)
                    ? Icons.folder_open_rounded
                    : Icons.folder_rounded,
                size: 18,
                color: isDragOver
                    ? accent
                    : Theme.of(context).colorScheme.legible(warn),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: Theme.of(context).colorScheme.onSurface,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHigh,
                  borderRadius: pillRadius,
                  border: Border.all(
                    color: Theme.of(context).colorScheme.outlineVariant,
                  ),
                ),
                child: Text(
                  '$count',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              if (widget.onRenameFolder != null ||
                  widget.onCreateFolder != null ||
                  widget.onDeleteFolder != null) ...[
                const SizedBox(width: 2),
                _folderMenuButton(folder, folderId),
              ],
            ],
          ),
        ),
      );
    }

    final clickable = InkWell(
      borderRadius: radius,
      onTap: () => setState(() => _currentFolderId = folderId),
      child: buildTile(false),
    );

    if (widget.onMoveAssetToFolder == null) return clickable;

    return DragTarget<Json>(
      onWillAcceptWithDetails: (details) {
        final assetId = details.data['id'] as String?;
        return assetId != null && assetId.isNotEmpty;
      },
      onAcceptWithDetails: (details) {
        final assetId = details.data['id'] as String?;
        if (assetId != null && assetId.isNotEmpty) {
          widget.onMoveAssetToFolder!(assetId, folderId);
        }
      },
      builder: (_, candidateData, _) {
        final hovering = candidateData.isNotEmpty;
        return InkWell(
          borderRadius: radius,
          onTap: () => setState(() => _currentFolderId = folderId),
          child: buildTile(hovering),
        );
      },
    );
  }

  /// Shows the view it switches to.
  Widget _viewModeToggle() => IconButton(
    tooltip: _isGridView ? 'List view' : 'Grid view',
    onPressed: () => setState(() => _isGridView = !_isGridView),
    constraints: const BoxConstraints.tightFor(width: 32, height: 32),
    padding: EdgeInsets.zero,
    iconSize: 17,
    style: IconButton.styleFrom(
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    ),
    icon: Icon(
      _isGridView ? Icons.view_list_rounded : Icons.grid_view_rounded,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    ),
  );

  Widget _buildGridList(List<Json> childFolders, List<Json> filtered) {
    return LayoutBuilder(
      builder: (_, constraints) {
        final innerW = (constraints.maxWidth - 24).clamp(0.0, double.infinity);
        final columns = innerW < 210 ? 1 : (innerW / 155).floor().clamp(2, 6);
        const gap = 10.0;

        final folderRows = (childFolders.length / columns).ceil();
        final assetRows = (filtered.length / columns).ceil();
        final hasBoth = childFolders.isNotEmpty && filtered.isNotEmpty;
        final entries = <Widget>[];

        Widget buildChunkRow(
          List<Json> source,
          int rowIndex,
          Widget Function(Json item) builder,
        ) {
          final start = rowIndex * columns;
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var c = 0; c < columns; c++) ...[
                if (c > 0) const SizedBox(width: gap),
                Expanded(
                  child: start + c < source.length
                      ? builder(source[start + c])
                      : const SizedBox.shrink(),
                ),
              ],
            ],
          );
        }

        for (var r = 0; r < folderRows; r++) {
          if (r > 0) entries.add(const SizedBox(height: gap));
          entries.add(buildChunkRow(childFolders, r, _folderGridTile));
        }

        if (hasBoth) {
          entries.add(
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Divider(height: 1),
            ),
          );
        }

        for (var r = 0; r < assetRows; r++) {
          if (r > 0) entries.add(const SizedBox(height: gap));
          entries.add(buildChunkRow(filtered, r, _assetGridCard));
        }

        return ListView.builder(
          padding: const EdgeInsets.all(12),
          itemCount: entries.length,
          itemBuilder: (_, index) => entries[index],
        );
      },
    );
  }

  Widget _emptyFolderState() => Center(
    child: Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.folder_open_rounded,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
            size: 28,
          ),
          const SizedBox(height: 8),
          Text(
            'This folder is empty',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: Theme.of(context).colorScheme.onSurface,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Drag assets here or create a subfolder.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 11,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          if (widget.onCreateFolder != null) ...[
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: () =>
                  unawaited(_createFolderDialog(parentId: _currentFolderId)),
              icon: const Icon(Icons.create_new_folder_outlined, size: 15),
              label: const Text('New subfolder'),
            ),
          ],
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final total = widget.assets.length;
    final filtered = _filteredAssets;
    final showFolders = _effectiveQuery.isEmpty;
    final childFolders = showFolders ? _childFolders : const <Json>[];
    final totalItems = childFolders.length + filtered.length;
    final countText = total == 1 ? '1 asset' : '$total assets';

    return ColoredBox(
      color: Theme.of(context).colorScheme.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 8, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    _addMenu(),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Tooltip(
                        message: 'Filter $countText',
                        child: TextField(
                          controller: _searchController,
                          onChanged: (_) => setState(() {}),
                          style: const TextStyle(fontSize: 12),
                          textAlignVertical: TextAlignVertical.center,
                          decoration: InputDecoration(
                            isDense: true,
                            hintText: 'Filter',
                            hintStyle: const TextStyle(fontSize: 12),
                            constraints: const BoxConstraints.tightFor(
                              height: 32,
                            ),
                            prefixIcon: const Icon(
                              Icons.search_rounded,
                              size: 16,
                            ),
                            prefixIconConstraints:
                                const BoxConstraints.tightFor(
                                  width: 28,
                                  height: 32,
                                ),
                            suffixIcon: _effectiveQuery.isEmpty
                                ? null
                                : IconButton(
                                    tooltip: 'Clear filter',
                                    iconSize: 14,
                                    padding: EdgeInsets.zero,
                                    onPressed: () => setState(
                                      () => _searchController.clear(),
                                    ),
                                    icon: const Icon(Icons.close_rounded),
                                  ),
                            suffixIconConstraints:
                                const BoxConstraints.tightFor(
                                  width: 28,
                                  height: 32,
                                ),
                            contentPadding: const EdgeInsets.only(right: 8),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 2),
                    _viewModeToggle(),
                  ],
                ),
                if (!widget.supportsMultiClip) _unsupportedNote(),
              ],
            ),
          ),
          const Divider(height: 1),
          if (showFolders && _currentFolderId != null) _breadcrumbBar(),
          Expanded(
            child: total == 0 && widget.folders.isEmpty
                ? _emptyState()
                : _effectiveQuery.isNotEmpty && filtered.isEmpty
                ? _noMatchesState()
                : totalItems == 0
                ? (_currentFolderId != null
                      ? _emptyFolderState()
                      : _emptyState())
                : _isGridView
                ? _buildGridList(childFolders, filtered)
                : ListView.separated(
                    padding: const EdgeInsets.all(12),
                    itemCount: totalItems,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (_, index) {
                      if (index < childFolders.length) {
                        return _folderRow(childFolders[index]);
                      }
                      return _assetCard(filtered[index - childFolders.length]);
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _EditAssetDetailsDialog extends StatefulWidget {
  const _EditAssetDetailsDialog({
    required this.initialLabel,
    required this.initialPrompt,
    required this.initialScriptBeatRef,
    required this.initialTranscriptRef,
  });

  final String initialLabel;
  final String initialPrompt;
  final String initialScriptBeatRef;
  final String initialTranscriptRef;

  @override
  State<_EditAssetDetailsDialog> createState() =>
      _EditAssetDetailsDialogState();
}

class _EditAssetDetailsDialogState extends State<_EditAssetDetailsDialog> {
  late final TextEditingController _label = TextEditingController(
    text: widget.initialLabel,
  );
  late final TextEditingController _prompt = TextEditingController(
    text: widget.initialPrompt,
  );
  late final TextEditingController _scriptBeatRef = TextEditingController(
    text: widget.initialScriptBeatRef,
  );
  late final TextEditingController _transcriptRef = TextEditingController(
    text: widget.initialTranscriptRef,
  );
  String? _error;

  @override
  void dispose() {
    _label.dispose();
    _prompt.dispose();
    _scriptBeatRef.dispose();
    _transcriptRef.dispose();
    super.dispose();
  }

  void _submit() {
    final label = _label.text.trim();
    if (label.isEmpty) {
      setState(() => _error = 'Label cannot be empty.');
      return;
    }
    Navigator.pop(context, (
      label: label,
      prompt: _prompt.text,
      scriptBeatRef: _scriptBeatRef.text,
      transcriptRef: _transcriptRef.text,
    ));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Edit asset details'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _label,
                autofocus: true,
                decoration: const InputDecoration(labelText: 'Label'),
                onChanged: (_) {
                  if (_error != null) setState(() => _error = null);
                },
                onSubmitted: (_) => _submit(),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _prompt,
                minLines: 2,
                maxLines: 4,
                decoration: const InputDecoration(
                  labelText: 'AI prompt (optional)',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _scriptBeatRef,
                decoration: const InputDecoration(
                  labelText: 'Script beat ref (optional)',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _transcriptRef,
                decoration: const InputDecoration(
                  labelText: 'Transcript ref (optional)',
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
        FilledButton(onPressed: _submit, child: const Text('Save')),
      ],
    );
  }
}

class _FolderShapePainter extends CustomPainter {
  const _FolderShapePainter({
    required this.fillColor,
    required this.borderColor,
    this.strokeWidth = 1.0,
    this.tabHeight = 11.0,
    this.cornerRadius = 10.0,
  });

  final Color fillColor;
  final Color borderColor;
  final double strokeWidth;
  final double tabHeight;
  final double cornerRadius;

  @override
  void paint(Canvas canvas, Size size) {
    final inset = strokeWidth / 2;
    final w = size.width - inset * 2;
    final h = size.height - inset * 2;
    final r = cornerRadius.clamp(4.0, 14.0);
    final tabW = (w * 0.44).clamp(42.0, 74.0);
    final tabH = tabHeight.clamp(8.0, 16.0);
    const tabR = 6.0;
    const slope = 9.0;

    final path = Path()
      ..moveTo(inset, inset + tabR)
      ..quadraticBezierTo(inset, inset, inset + tabR, inset)
      ..lineTo(inset + tabW - tabR, inset)
      ..quadraticBezierTo(
        inset + tabW,
        inset,
        inset + tabW + slope * 0.45,
        inset + tabH * 0.55,
      )
      ..quadraticBezierTo(
        inset + tabW + slope,
        inset + tabH,
        inset + tabW + slope + 6,
        inset + tabH,
      )
      ..lineTo(inset + w - r, inset + tabH)
      ..quadraticBezierTo(inset + w, inset + tabH, inset + w, inset + tabH + r)
      ..lineTo(inset + w, inset + h - r)
      ..quadraticBezierTo(inset + w, inset + h, inset + w - r, inset + h)
      ..lineTo(inset + r, inset + h)
      ..quadraticBezierTo(inset, inset + h, inset, inset + h - r)
      ..close();

    final fillPaint = Paint()
      ..color = fillColor
      ..style = PaintingStyle.fill;
    final strokePaint = Paint()
      ..color = borderColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;

    canvas.drawPath(path, fillPaint);
    canvas.drawPath(path, strokePaint);
  }

  @override
  bool shouldRepaint(covariant _FolderShapePainter oldDelegate) =>
      oldDelegate.fillColor != fillColor ||
      oldDelegate.borderColor != borderColor ||
      oldDelegate.strokeWidth != strokeWidth ||
      oldDelegate.tabHeight != tabHeight ||
      oldDelegate.cornerRadius != cornerRadius;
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
        _volume = ((status['volume'] as num?)?.toDouble() ?? _volume).clamp(
          0.0,
          1.0,
        );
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
    final style = _kindStyleFor(context, kind);
    final fps = (widget.asset['fps'] as num?)?.toDouble() ?? 0;
    final relativePath = widget.asset['relativeMediaPath'] as String? ?? '';
    final maxSlider = _durationMs > 0 ? _durationMs.toDouble() : 1.0;
    final isAudio = kind == 'audio';
    final aspect = (_videoWidth > 0 && _videoHeight > 0)
        ? (_videoWidth / _videoHeight).clamp(0.4, 3.0)
        : 16 / 9;

    return AlertDialog(
      backgroundColor: Theme.of(context).colorScheme.surface,
      title: Row(
        children: [
          Icon(
            style.icon,
            size: 18,
            color: Theme.of(context).colorScheme.legible(style.color),
          ),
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
            icon: Icon(
              Icons.close_rounded,
              size: 18,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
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
                  height: isAudio
                      ? 120
                      : (MediaQuery.sizeOf(context).height * 0.44).clamp(
                          180.0,
                          360.0,
                        ),
                  color: Colors.black,
                  alignment: Alignment.center,
                  child: _loading
                      ? const CircularProgressIndicator(strokeWidth: 2)
                      : isAudio && _error == null
                      ? Icon(style.icon, size: 44, color: style.color)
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
                              Icon(
                                style.icon,
                                size: 36,
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurfaceVariant,
                              ),
                              const SizedBox(height: 8),
                              Text(
                                _error ?? 'Preview unavailable.',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: Theme.of(context)
                                      .colorScheme
                                      .onSurfaceVariant,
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
                      color: _textureId != null
                          ? accent
                          : Theme.of(context).colorScheme.onSurfaceVariant,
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
                    style: TextStyle(
                      fontSize: 11,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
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
                        color: _muted
                            ? Theme.of(context).colorScheme.legible(warn)
                            : Theme.of(context).colorScheme.onSurface,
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
                  if (!isAudio && _videoWidth > 0 && _videoHeight > 0)
                    _metaChip(
                      '$_videoWidth×$_videoHeight',
                      Theme.of(context).colorScheme.onSurface,
                    ),
                  if (!isAudio && fps > 0)
                    _metaChip(
                      '${fps.round()} fps',
                      Theme.of(context).colorScheme.onSurface,
                    ),
                  _metaChip(
                    _hasAudio ? 'Audio enabled' : 'No audio',
                    _hasAudio
                        ? success
                        : Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ],
              ),
              if (relativePath.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  relativePath,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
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
      color: Theme.of(context).colorScheme.surfaceContainerHigh,
      borderRadius: pillRadius,
      border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
    ),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 10,
        fontWeight: FontWeight.w600,
        color: Theme.of(context).colorScheme.legible(color),
      ),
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
  final future = api
      .getAssetThumbnail(projectId, id, -1)
      .catchError((_) => null);

  return showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      backgroundColor: Theme.of(context).colorScheme.surface,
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
            icon: Icon(
              Icons.close_rounded,
              size: 18,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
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
                          errorBuilder: (_, _, _) => Text(
                            'Unable to render image preview.',
                            style: TextStyle(
                              fontSize: 12,
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant,
                            ),
                          ),
                        );
                      }
                      if (snapshot.connectionState == ConnectionState.waiting) {
                        return const CircularProgressIndicator(strokeWidth: 2);
                      }
                      return Text(
                        'Image preview unavailable.',
                        style: TextStyle(
                          fontSize: 12,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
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
                      color: Theme.of(context).colorScheme.surfaceContainerHigh,
                      borderRadius: pillRadius,
                      border: Border.all(
                        color: Theme.of(context).colorScheme.outlineVariant,
                      ),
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
                        color: Theme.of(context)
                            .colorScheme
                            .surfaceContainerHigh,
                        borderRadius: pillRadius,
                        border: Border.all(
                          color: Theme.of(context).colorScheme.outlineVariant,
                        ),
                      ),
                      child: Text(
                        '$width×$height',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          color: Theme.of(context).colorScheme.onSurface,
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
                  style: TextStyle(
                    fontSize: 11,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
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

int _scriptWordCount(String text) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return 0;
  return trimmed.split(RegExp(r'\s+')).length;
}

String _wordCountLabel(int words) => words == 1 ? '1 word' : '$words words';

/// Opens a preview/edit dialog for a `'script'` project asset.
Future<void> showScriptAssetDialog(
  BuildContext context, {
  required Json asset,
  String? Function(String assetId, String scriptText)? onSave,
}) {
  return showDialog<void>(
    context: context,
    builder: (_) => _ScriptAssetDialog(asset: asset, onSave: onSave),
  );
}

class _ScriptAssetDialog extends StatefulWidget {
  const _ScriptAssetDialog({required this.asset, this.onSave});

  final Json asset;
  final String? Function(String assetId, String scriptText)? onSave;

  @override
  State<_ScriptAssetDialog> createState() => _ScriptAssetDialogState();
}

class _ScriptAssetDialogState extends State<_ScriptAssetDialog> {
  static const _scriptAccent = Color(0xff2dd4bf);

  late final String _initialText;
  late final TextEditingController _controller;
  Timer? _copiedTimer;
  bool _copied = false;
  String? _saveError;

  String get _assetId => widget.asset['id'] as String? ?? '';
  String get _label => widget.asset['label'] as String? ?? 'Script';
  bool get _isEditable => widget.onSave != null;
  bool get _hasChanges => _controller.text != _initialText;

  @override
  void initState() {
    super.initState();
    final meta = widget.asset['metadata'] is Map
        ? widget.asset['metadata'] as Map
        : null;
    final fromMeta = meta?['scriptText'];
    final fromDirect = widget.asset['scriptText'];
    _initialText = fromMeta is String
        ? fromMeta
        : (fromDirect is String ? fromDirect : '');
    _controller = TextEditingController(text: _initialText);
    _controller.addListener(_onTextChanged);
  }

  void _onTextChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _copiedTimer?.cancel();
    _controller.removeListener(_onTextChanged);
    _controller.dispose();
    super.dispose();
  }

  Future<void> _copyText() async {
    await Clipboard.setData(ClipboardData(text: _controller.text));
    if (!mounted) return;
    setState(() => _copied = true);
    _copiedTimer?.cancel();
    _copiedTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  void _save() {
    final cb = widget.onSave;
    if (cb == null || _assetId.isEmpty || !_hasChanges) return;
    final error = cb(_assetId, _controller.text);
    if (error != null) {
      setState(() => _saveError = error);
      return;
    }
    Navigator.of(context).pop();
  }

  Widget _statChip(String label) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainerHigh,
      borderRadius: pillRadius,
      border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
    ),
    child: Text(
      label,
      style: TextStyle(
        fontSize: 10.5,
        fontWeight: FontWeight.w600,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
        fontFeatures: [FontFeature.tabularFigures()],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final text = _controller.text;
    final words = _scriptWordCount(text);
    final chars = text.length;

    return AlertDialog(
      backgroundColor: Theme.of(context).colorScheme.surface,
      title: Row(
        children: [
          const Icon(
            Icons.description_outlined,
            size: 18,
            color: _scriptAccent,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 16),
            ),
          ),
          IconButton(
            tooltip: 'Close',
            onPressed: () => Navigator.of(context).pop(),
            icon: Icon(
              Icons.close_rounded,
              size: 18,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 580,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: _scriptAccent.withValues(alpha: 0.14),
                    borderRadius: pillRadius,
                    border: Border.all(
                      color: _scriptAccent.withValues(alpha: 0.4),
                    ),
                  ),
                  child: Text(
                    _isEditable ? 'Script · Editable' : 'Script · Read-only',
                    style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: _scriptAccent,
                    ),
                  ),
                ),
                _statChip(_wordCountLabel(words)),
                _statChip(chars == 1 ? '1 char' : '$chars chars'),
              ],
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: (MediaQuery.sizeOf(context).height * 0.44).clamp(
                220.0,
                380.0,
              ),
              child: TextField(
                controller: _controller,
                readOnly: !_isEditable,
                maxLines: null,
                expands: true,
                textAlignVertical: TextAlignVertical.top,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.45,
                  color: Theme.of(context).colorScheme.onSurface,
                ),
                decoration: InputDecoration(
                  errorText: _saveError,
                  hintText: _isEditable
                      ? 'Write or paste your script here…'
                      : 'No script text available.',
                  filled: true,
                  fillColor: Theme.of(context)
                      .colorScheme
                      .surfaceContainerLowest,
                  contentPadding: const EdgeInsets.all(12),
                  border: OutlineInputBorder(
                    borderRadius: radius,
                    borderSide: BorderSide(
                      color: Theme.of(context).colorScheme.outline,
                    ),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: radius,
                    borderSide: BorderSide(
                      color: Theme.of(context).colorScheme.outline,
                    ),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: radius,
                    borderSide: const BorderSide(color: _scriptAccent),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton.icon(
          onPressed: () => unawaited(_copyText()),
          icon: Icon(
            _copied ? Icons.check_rounded : Icons.copy_rounded,
            size: 15,
            color: _copied
                ? Theme.of(context).colorScheme.legible(success)
                : null,
          ),
          label: Text(
            _copied ? 'Copied' : 'Copy',
            style: TextStyle(
              color: _copied
                  ? Theme.of(context).colorScheme.legible(success)
                  : null,
            ),
          ),
        ),
        if (_isEditable)
          FilledButton.icon(
            onPressed: _hasChanges ? _save : null,
            icon: const Icon(Icons.save_outlined, size: 15),
            label: const Text('Save'),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

/// What the user typed to be spoken.
typedef VoiceDraft = ({
  String text,
  VoiceInfo voice,
  double rate,
  bool addToTimeline,
});

Future<VoiceDraft?> showCreateVoiceDialog(
  BuildContext context,
  List<VoiceInfo> voices,
) => showDialog<VoiceDraft>(
  context: context,
  builder: (_) => _CreateVoiceDialog(voices),
);

class _CreateVoiceDialog extends StatefulWidget {
  const _CreateVoiceDialog(this.voices);
  final List<VoiceInfo> voices;
  @override
  State<_CreateVoiceDialog> createState() => _CreateVoiceDialogState();
}

class _CreateVoiceDialogState extends State<_CreateVoiceDialog> {
  final _text = TextEditingController();
  late VoiceInfo _voice =
      widget.voices.where((v) => v.language.startsWith('en')).firstOrNull ??
      widget.voices.first;
  double _rate = 1;
  bool _addToTimeline = true;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = _text.text.trim();
    return AlertDialog(
      title: const Text('Create voice'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _text,
                autofocus: true,
                minLines: 4,
                maxLines: 8,
                maxLength: 5000,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(labelText: 'Text to speak'),
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<VoiceInfo>(
                initialValue: _voice,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Voice'),
                items: [
                  for (final v in widget.voices)
                    DropdownMenuItem(
                      value: v,
                      child: Text(
                        '${v.name}  ·  ${v.language}'
                        '${v.quality == 'standard' ? '' : '  ·  ${v.quality}'}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (v) => setState(() => _voice = v ?? _voice),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Text('Speed  ${_rate.toStringAsFixed(1)}×'),
                  Expanded(
                    child: Slider(
                      value: _rate,
                      min: .5,
                      max: 2,
                      divisions: 15,
                      onChanged: (v) => setState(() => _rate = v),
                    ),
                  ),
                ],
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Add to timeline at playhead'),
                value: _addToTimeline,
                onChanged: (v) => setState(() => _addToTimeline = v == true),
              ),
              Text(
                'Uses a voice installed on this Mac. Nothing is sent online.',
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: text.isEmpty
              ? null
              : () => Navigator.pop(context, (
                  text: text,
                  voice: _voice,
                  rate: _rate,
                  addToTimeline: _addToTimeline,
                )),
          child: const Text('Create'),
        ),
      ],
    );
  }
}

/// Formats a duration in milliseconds concisely as `M:SS` or `H:MM:SS`.
String formatShortMs(int ms) {
  final totalSeconds = (ms < 0 ? 0 : ms) ~/ 1000;
  final hours = totalSeconds ~/ 3600;
  final minutes = (totalSeconds % 3600) ~/ 60;
  final seconds = totalSeconds % 60;
  String two(int v) => v.toString().padLeft(2, '0');
  if (hours > 0) return '$hours:${two(minutes)}:${two(seconds)}';
  return '$minutes:${two(seconds)}';
}
