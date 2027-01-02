import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/widgets/brand_logo.dart';
import '../../../../core/platform/media_widgets.dart';
import '../../../../core/theme/desktop.dart';
import '../../../../core/widgets/controls.dart';
import '../../../../core/widgets/dialogs.dart';
import '../../../../core/widgets/thumbnail.dart';
import '../../domain/commands.dart';
import '../../domain/edit_model.dart';
import '../../domain/track_model.dart';
import '../controllers/editor_controller.dart';
import 'color_picker.dart';
import 'track_header.dart';

class Monitor extends StatelessWidget {
  const Monitor(
    this.view,
    this.child,
    this.refresh, {
    super.key,
    this.full = false,
    this.timelineVisible,
    this.onToggleTimeline,
    this.onShowBrowser,
  });
  final Workbench view;
  final Widget child;
  final VoidCallback refresh;
  final bool full;
  final bool? timelineVisible;
  final VoidCallback? onToggleTimeline;
  final VoidCallback? onShowBrowser;
  @override
  Widget build(BuildContext context) {
    final pan = view.tool == 'Pan';
    final actions = <Widget>[
      if (onToggleTimeline != null)
        tool(
          'Toggle timeline',
          Icons.view_timeline_outlined,
          onToggleTimeline,
          color: timelineVisible == true ? accent : null,
        ),
      SizedBox(
        width: 72,
        child: choices<double>(
          view.zoom,
          {
            0: 'Fit',
            for (final z in [.25, .5, .75, 1.0, 1.5, 2.0])
              z: '${(z * 100).round()}%',
          },
          (v) {
            view.zoom = v;
            refresh();
          },
        ),
      ),
      tool('Safe areas', Icons.crop_free, () {
        view.safe = !view.safe;
        refresh();
      }, color: view.safe ? accent : null),
      tool('Snap to guides', Icons.grid_4x4, () {
        view.snap = !view.snap;
        refresh();
      }, color: view.snap ? accent : null),
      tool('Pan', Icons.pan_tool_outlined, () {
        view.tool = pan ? 'Select' : 'Pan';
        refresh();
      }, color: pan ? accent : null),
    ];
    return ColoredBox(
      color: Theme.of(context).colorScheme.surfaceContainerLowest,
      child: Column(
        children: [
          if (!full)
            onShowBrowser == null
                ? PanelBar('Program', actions: actions)
                : Container(
                    height: 36,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.surface,
                      border: Border(
                        bottom: BorderSide(
                          color: Theme.of(context).colorScheme.outlineVariant,
                        ),
                      ),
                    ),
                    child: Row(
                      children: [
                        tool(
                          'Show Assets & Project',
                          Icons.view_sidebar_outlined,
                          onShowBrowser,
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            'Program',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: panelTitle.copyWith(
                              color: Theme.of(context).colorScheme.onSurface,
                            ),
                          ),
                        ),
                        ...actions,
                      ],
                    ),
                  ),
          Expanded(
            child: Padding(
              padding: EdgeInsets.all(full ? 0 : 12),
              child: ClipRect(
                child: InteractiveViewer(
                  key: ValueKey((view.zoom, full)),
                  minScale: 1,
                  maxScale: 4,
                  scaleEnabled: false,
                  panEnabled: pan,
                  boundaryMargin: const EdgeInsets.all(2400),
                  child: GestureDetector(
                    onTap: view.tool == 'Zoom'
                        ? () {
                            view.zoom = view.zoom < 1.5 ? 1.5 : 2;
                            refresh();
                          }
                        : null,
                    child: Transform.scale(
                      scale: full || view.zoom == 0 ? 1 : view.zoom,
                      child: Center(
                        child: IgnorePointer(
                          ignoring: pan || view.tool == 'Zoom',
                          child: child,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class SourceBrowser extends StatefulWidget {
  const SourceBrowser(
    this.e,
    this.open, {
    super.key,
    this.assetsPanel,
    this.initialTab = 0,
    this.onYouTube,
    this.onYouTubeThumbnail,
    this.youTubeCard,
    this.onInstagram,
    this.instagramCard,
    this.onLinkedIn,
    this.linkedInCard,
  });
  final EditorController e;
  final ValueChanged<String> open;
  final Widget? assetsPanel;
  final int initialTab;

  /// Opens the YouTube upload. Null where it is not supported.
  final Future<void> Function()? onYouTube;
  final VoidCallback? onYouTubeThumbnail;

  /// The upload button and the project's video on YouTube. Gets null while uploading is not possible.
  final Widget Function(VoidCallback? upload)? youTubeCard;

  /// The same for a Reel on Instagram.
  final Future<void> Function()? onInstagram;
  final Widget Function(VoidCallback? publish)? instagramCard;

  /// The same for a post on LinkedIn.
  final Future<void> Function()? onLinkedIn;
  final Widget Function(VoidCallback? publish)? linkedInCard;
  @override
  State<SourceBrowser> createState() => _SourceBrowserState();
}

class _SourceBrowserState extends State<SourceBrowser> {
  late int _tab = widget.assetsPanel != null ? widget.initialTab : 1;

  late final TextEditingController _titleController = TextEditingController();
  late final TextEditingController _descriptionController =
      TextEditingController();
  late final TextEditingController _tagController = TextEditingController();
  final FocusNode _titleFocus = FocusNode();
  final FocusNode _descriptionFocus = FocusNode();

  Timer? _titleDebounce;
  Timer? _descriptionDebounce;
  Timer? _copiedResetTimer;
  Timer? _thumbStatusTimer;

  String? _copiedField; // 'title' | 'description' | 'tags'
  String? _thumbStatus;
  bool _thumbBusy = false;

  String _lastSyncedProjectId = '';
  String _lastSyncedTitle = '';
  String _lastSyncedDescription = '';

  int _cachedThumbVersion = -1;
  String? _cachedThumbProjectId;
  Future<String?>? _customThumbPathFuture;

  @override
  void initState() {
    super.initState();
    _titleFocus.addListener(_onTitleFocusChange);
    _descriptionFocus.addListener(_onDescriptionFocusChange);
    _syncFromEditor(force: true);
  }

  @override
  void didUpdateWidget(covariant SourceBrowser oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.assetsPanel == null && _tab == 0) {
      _tab = 1;
    }
    _syncFromEditor(force: widget.e.id != _lastSyncedProjectId);
  }

  @override
  void dispose() {
    _titleDebounce?.cancel();
    _descriptionDebounce?.cancel();
    _copiedResetTimer?.cancel();
    _thumbStatusTimer?.cancel();
    _titleFocus.removeListener(_onTitleFocusChange);
    _descriptionFocus.removeListener(_onDescriptionFocusChange);
    _titleFocus.dispose();
    _descriptionFocus.dispose();
    _titleController.dispose();
    _descriptionController.dispose();
    _tagController.dispose();
    super.dispose();
  }

  void _syncFromEditor({bool force = false}) {
    final e = widget.e;
    final projectChanged = force || e.id != _lastSyncedProjectId;
    final title = (e.project['name'] as String?) ?? '';
    final description = e.projectDescription;

    if (projectChanged) {
      _titleDebounce?.cancel();
      _descriptionDebounce?.cancel();
      _lastSyncedProjectId = e.id;
      _titleController.text = title;
      _lastSyncedTitle = title;
      _descriptionController.text = description;
      _lastSyncedDescription = description;
      _tagController.clear();
      _copiedField = null;
      _thumbStatus = null;
    } else {
      if (!_titleFocus.hasFocus && title != _lastSyncedTitle) {
        _titleController.text = title;
        _lastSyncedTitle = title;
      }
      if (!_descriptionFocus.hasFocus &&
          description != _lastSyncedDescription) {
        _descriptionController.text = description;
        _lastSyncedDescription = description;
      }
    }

    if (_cachedThumbProjectId != e.id ||
        _cachedThumbVersion != e.thumbnailVersion) {
      _cachedThumbProjectId = e.id;
      _cachedThumbVersion = e.thumbnailVersion;
      _customThumbPathFuture = e.hasCustomThumbnail
          ? e.getCustomThumbnailFilePath().catchError((_) => null)
          : null;
    }
  }

  void _onTitleFocusChange() {
    if (!_titleFocus.hasFocus) {
      _titleDebounce?.cancel();
      unawaited(_persistTitle());
    }
  }

  void _onDescriptionFocusChange() {
    if (!_descriptionFocus.hasFocus) {
      _descriptionDebounce?.cancel();
      unawaited(_persistDescription());
    }
  }

  Future<void> _persistTitle() async {
    final next = _titleController.text.trim();
    if (next.isEmpty || next == _lastSyncedTitle) return;
    final prev = _lastSyncedTitle;
    _lastSyncedTitle = next;
    try {
      await widget.e.updateProjectMetadata(name: next);
    } catch (error) {
      _lastSyncedTitle = prev;
      if (mounted) message(context, error);
    }
  }

  Future<void> _persistDescription() async {
    final raw = _descriptionController.text;
    final next = raw.length > maxDescriptionChars
        ? raw.substring(0, maxDescriptionChars)
        : raw;
    if (next == _lastSyncedDescription) return;
    final prev = _lastSyncedDescription;
    _lastSyncedDescription = next;
    try {
      await widget.e.updateProjectMetadata(description: next);
    } catch (error) {
      _lastSyncedDescription = prev;
      if (mounted) message(context, error);
    }
  }

  Future<void> _persistTags(List<String> rawTags) async {
    final normalized = normalizeProjectTags(rawTags);
    try {
      await widget.e.updateProjectMetadata(tags: normalized);
    } catch (error) {
      if (mounted) message(context, error);
    }
  }

  void _addTagsFromText(String raw) {
    final parts = raw
        .split(',')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    if (parts.isEmpty) {
      _tagController.clear();
      return;
    }
    _tagController.clear();
    final merged = normalizeProjectTags([...widget.e.projectTags, ...parts]);
    if (merged.length != widget.e.projectTags.length ||
        !_listEquals(merged, widget.e.projectTags)) {
      unawaited(_persistTags(merged));
    }
  }

  bool _listEquals(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// Saves what is still being typed, so the upload gets the newest text.
  Future<void> _upload(Future<void> Function()? open) async {
    _titleDebounce?.cancel();
    _descriptionDebounce?.cancel();
    await _persistTitle();
    await _persistDescription();
    final tags = normalizeProjectTags([
      ...widget.e.projectTags,
      for (final tag in _tagController.text.split(','))
        if (tag.trim().isNotEmpty) tag.trim(),
    ]);
    _tagController.clear();
    if (!_listEquals(tags, widget.e.projectTags)) await _persistTags(tags);
    if (mounted) await open?.call();
  }

  void _removeTag(String tag) {
    final next = widget.e.projectTags
        .where((t) => t.toLowerCase() != tag.toLowerCase())
        .toList();
    unawaited(_persistTags(next));
  }

  Future<void> _copyText(String field, String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    setState(() => _copiedField = field);
    _copiedResetTimer?.cancel();
    _copiedResetTimer = Timer(const Duration(seconds: 2), () {
      if (mounted && _copiedField == field) {
        setState(() => _copiedField = null);
      }
    });
  }

  void _setThumbStatus(String text) {
    if (!mounted) return;
    setState(() => _thumbStatus = text);
    _thumbStatusTimer?.cancel();
    _thumbStatusTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && _thumbStatus == text) {
        setState(() => _thumbStatus = null);
      }
    });
  }

  Future<void> _downloadThumbnail() async {
    if (_thumbBusy) return;
    setState(() => _thumbBusy = true);
    try {
      final path = await widget.e.exportProjectThumbnail();
      if (!mounted) return;
      if (path != null && path.isNotEmpty) {
        _setThumbStatus('Thumbnail saved');
      }
    } catch (error) {
      if (mounted) message(context, error);
    } finally {
      if (mounted) setState(() => _thumbBusy = false);
    }
  }

  Future<void> _clearThumbnail() async {
    if (_thumbBusy) return;
    setState(() => _thumbBusy = true);
    try {
      await widget.e.clearCustomThumbnail();
      if (!mounted) return;
      _syncFromEditor();
      _setThumbStatus('Reset to default');
    } catch (error) {
      if (mounted) message(context, error);
    } finally {
      if (mounted) setState(() => _thumbBusy = false);
    }
  }

  Widget _copyButton(String field, String label, VoidCallback onCopy) {
    final copied = _copiedField == field;
    return TextButton.icon(
      style: TextButton.styleFrom(
        visualDensity: VisualDensity.compact,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        minimumSize: const Size(0, 24),
      ),
      onPressed: onCopy,
      icon: Icon(
        copied ? Icons.check_rounded : Icons.copy_rounded,
        size: 13,
        color: copied
            ? Theme.of(context).colorScheme.legible(success)
            : Theme.of(context).colorScheme.onSurfaceVariant,
      ),
      label: Text(
        copied ? 'Copied' : label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w500,
          color: copied
              ? Theme.of(context).colorScheme.legible(success)
              : Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }

  Widget _projectSectionCard({
    required Widget child,
    EdgeInsetsGeometry padding = const EdgeInsets.all(10),
  }) => Container(
    padding: padding,
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainer,
      borderRadius: radius,
      border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
    ),
    child: child,
  );

  Widget _buildThumbnailCard(EditorController e) {
    final generatedThumb = Thumbnail(
      e.api,
      e.id,
      key: ValueKey('${e.id}-${e.thumbnailVersion}'),
    );
    final isCustom = e.hasCustomThumbnail;
    return _projectSectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: AspectRatio(
                  aspectRatio: 16 / 9,
                  child: isCustom && _customThumbPathFuture != null
                      ? FutureBuilder<String?>(
                          future: _customThumbPathFuture,
                          builder: (_, snapshot) {
                            final path = snapshot.data;
                            if (path != null && path.isNotEmpty) {
                              return platformImage(
                                path,
                                fit: BoxFit.cover,
                                errorBuilder: (_, _, _) => generatedThumb,
                              );
                            }
                            return generatedThumb;
                          },
                        )
                      : generatedThumb,
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 6,
            runSpacing: 4,
            children: [
              Text(
                '${e.project["width"] ?? "—"} × ${e.project["height"] ?? "—"} · ${e.project["fps"]} fps',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                  fontSize: 11,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: isCustom
                      ? accent.withValues(alpha: 0.14)
                      : Theme.of(context).colorScheme.surfaceContainerHigh,
                  borderRadius: pillRadius,
                  border: Border.all(
                    color: isCustom
                        ? accent.withValues(alpha: 0.35)
                        : Theme.of(context).colorScheme.outlineVariant,
                  ),
                ),
                child: Text(
                  isCustom ? 'Custom' : 'Auto',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    color: isCustom
                        ? accent
                        : Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  minimumSize: const Size(0, 30),
                  side: BorderSide(
                    color: Theme.of(context).colorScheme.outlineVariant,
                  ),
                  backgroundColor: Theme.of(context)
                      .colorScheme
                      .surfaceContainerHigh,
                ),
                onPressed: _thumbBusy ? null : _downloadThumbnail,
                icon: const Icon(Icons.download_rounded, size: 14),
                label: const Text('Download', style: TextStyle(fontSize: 11)),
              ),
              if (isCustom)
                TextButton.icon(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 6,
                    ),
                    minimumSize: const Size(0, 30),
                  ),
                  onPressed: _thumbBusy ? null : _clearThumbnail,
                  icon: Icon(
                    Icons.restart_alt_rounded,
                    size: 14,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                  label: Text(
                    'Reset to default',
                    style: TextStyle(
                      fontSize: 11,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
            ],
          ),
          if (isCustom && widget.onYouTubeThumbnail != null) ...[
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _thumbBusy || e.blocked
                  ? null
                  : widget.onYouTubeThumbnail,
              icon: const BrandLogo(Brand.youTube, size: 15),
              label: const Text(
                'Use this thumbnail on YouTube',
                style: TextStyle(fontSize: 12),
              ),
            ),
          ],
          if (_thumbStatus != null) ...[
            const SizedBox(height: 6),
            Text(
              _thumbStatus!,
              style: TextStyle(
                fontSize: 11,
                color: Theme.of(context).colorScheme.legible(success),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildProjectTab(EditorController e) {
    final tags = e.projectTags;
    final descLen = _descriptionController.text.length;
    return ListView(
      padding: const EdgeInsets.all(10),
      children: [
        _buildThumbnailCard(e),
        const SizedBox(height: 10),
        // Title
        _projectSectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 6,
                runSpacing: 2,
                children: [
                  Text(
                    'Title',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: Theme.of(context).colorScheme.onSurface,
                    ),
                  ),
                  _copyButton(
                    'title',
                    'Copy',
                    () => unawaited(_copyText('title', _titleController.text)),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              TextField(
                controller: _titleController,
                focusNode: _titleFocus,
                textInputAction: TextInputAction.done,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
                decoration: const InputDecoration(
                  hintText: 'YouTube video title',
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 9,
                  ),
                ),
                onChanged: (_) {
                  _titleDebounce?.cancel();
                  _titleDebounce = Timer(
                    const Duration(milliseconds: 500),
                    () => unawaited(_persistTitle()),
                  );
                },
                onSubmitted: (_) {
                  _titleDebounce?.cancel();
                  unawaited(_persistTitle());
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        // Description
        _projectSectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 6,
                runSpacing: 2,
                children: [
                  Text(
                    'Description',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: Theme.of(context).colorScheme.onSurface,
                    ),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          '$descLen / $maxDescriptionChars',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 10,
                            color: Theme.of(context)
                                .colorScheme
                                .onSurfaceVariant,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      _copyButton(
                        'description',
                        'Copy',
                        () => unawaited(
                          _copyText('description', _descriptionController.text),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 6),
              TextField(
                controller: _descriptionController,
                focusNode: _descriptionFocus,
                minLines: 4,
                maxLines: 8,
                maxLength: maxDescriptionChars,
                buildCounter: (
                  _, {
                  required currentLength,
                  required isFocused,
                  maxLength,
                }) => null,
                style: const TextStyle(fontSize: 12, height: 1.4),
                decoration: const InputDecoration(
                  hintText: 'Write a video description for YouTube…',
                  contentPadding: EdgeInsets.all(10),
                ),
                onChanged: (_) {
                  setState(() {});
                  _descriptionDebounce?.cancel();
                  _descriptionDebounce = Timer(
                    const Duration(milliseconds: 600),
                    () => unawaited(_persistDescription()),
                  );
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        // Tags
        _projectSectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 6,
                runSpacing: 2,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Tags',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: Theme.of(context).colorScheme.onSurface,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '${tags.length}/$maxTagCount',
                        style: TextStyle(
                          fontSize: 10,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                  _copyButton(
                    'tags',
                    'Copy all',
                    () => unawaited(_copyText('tags', tags.join(', '))),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              TextField(
                controller: _tagController,
                enabled: tags.length < maxTagCount,
                style: const TextStyle(fontSize: 12),
                decoration: InputDecoration(
                  hintText: tags.length < maxTagCount
                      ? 'Add tag (Enter or comma)…'
                      : 'Tag limit reached',
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                ),
                onChanged: (value) {
                  if (value.contains(',')) {
                    _addTagsFromText(value);
                  }
                },
                onSubmitted: _addTagsFromText,
              ),
              if (tags.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final tag in tags)
                      InputChip(
                        label: Text(tag, style: const TextStyle(fontSize: 11)),
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        backgroundColor: Theme.of(context)
                            .colorScheme
                            .surfaceContainerHigh,
                        side: BorderSide(
                          color: Theme.of(context).colorScheme.outlineVariant,
                        ),
                        deleteIcon: const Icon(Icons.close_rounded, size: 13),
                        onDeleted: () => _removeTag(tag),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
        if (widget.youTubeCard case final card?) ...[
          const SizedBox(height: 10),
          card(
            e.blocked || e.duration == 0
                ? null
                : () => unawaited(_upload(widget.onYouTube)),
          ),
        ],
        if (widget.instagramCard case final card?) ...[
          const SizedBox(height: 10),
          card(
            e.blocked || e.duration == 0
                ? null
                : () => unawaited(_upload(widget.onInstagram)),
          ),
        ],
        if (widget.linkedInCard case final card?) ...[
          const SizedBox(height: 10),
          card(
            e.blocked || e.duration == 0
                ? null
                : () => unawaited(_upload(widget.onLinkedIn)),
          ),
        ],
      ],
    );
  }

  Widget _tabButton(int index, IconData icon, String label) {
    final active = _tab == index;
    return Expanded(
      child: Material(
        color: active
            ? Theme.of(context).colorScheme.surfaceBright
            : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () => setState(() => _tab = index),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 6),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  icon,
                  size: 14,
                  color: active
                      ? accent
                      : Theme.of(context).colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: active
                          ? Theme.of(context).colorScheme.onSurface
                          : Theme.of(context).colorScheme.onSurfaceVariant,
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

  @override
  Widget build(BuildContext context) {
    final e = widget.e;
    _syncFromEditor();
    final hasAssetsTab = widget.assetsPanel != null;
    final showAssets = hasAssetsTab && _tab == 0;
    final collapse = tool('Collapse sources', Icons.chevron_left, () {
      e.view.browser = false;
      e.refresh();
    });
    return Material(
      color: Theme.of(context).colorScheme.surface,
      child: Column(
        children: [
          if (!hasAssetsTab)
            PanelBar('Project', actions: [collapse])
          else
            // The tabs name the panel, so they need no title bar above them.
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 6, 4, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        color: Theme.of(context)
                            .colorScheme
                            .surfaceContainerLowest,
                        borderRadius: radius,
                        border: Border.all(
                          color: Theme.of(context).colorScheme.outlineVariant,
                        ),
                      ),
                      child: Row(
                        children: [
                          _tabButton(0, Icons.video_library_outlined, 'Assets'),
                          _tabButton(
                            1,
                            Icons.video_settings_outlined,
                            'Project',
                          ),
                        ],
                      ),
                    ),
                  ),
                  collapse,
                ],
              ),
            ),
          Expanded(
            child: showAssets ? widget.assetsPanel! : _buildProjectTab(e),
          ),
        ],
      ),
    );
  }
}

class TrackHeaders extends StatelessWidget {
  const TrackHeaders(this.e, {super.key});
  final EditorController e;
  @override
  Widget build(BuildContext context) {
    Widget row(String key, String label, Color color) {
      final audio = key == 'audio', flat = e.project['flattened'] == true;
      final hidden = audio ? e.edit['muted'] : !e.layout[key]['visible'];
      final locked = e.view.locks.contains(key);
      return Container(
        height: audio ? 28 : null,
        padding: const EdgeInsets.only(left: 6, right: 2),
        decoration: BoxDecoration(
          color: e.view.track == key
              ? Theme.of(context).colorScheme.surfaceContainerHigh
              : Theme.of(context).colorScheme.surfaceContainer,
          borderRadius: BorderRadius.circular(8),
          border: Border(left: BorderSide(color: color, width: 3)),
        ),
        child: Row(
          children: [
            Expanded(
              child: InkWell(
                onTap: () {
                  e.view.track = key;
                  e.select(audio || flat ? 'layout' : key);
                },
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: Theme.of(context).colorScheme.onSurface,
                  ),
                ),
              ),
            ),
            IconButton(
              tooltip: 'Lock linked edits',
              style: IconButton.styleFrom(
                minimumSize: const Size(24, 24),
                padding: EdgeInsets.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              iconSize: 14,
              onPressed: () {
                if (locked) {
                  e.view.locks.remove(key);
                } else {
                  e.view.locks.add(key);
                }
                e.refresh();
              },
              icon: Icon(
                locked ? Icons.lock_rounded : Icons.lock_open_rounded,
                color: locked
                    ? Theme.of(context).colorScheme.legible(warn)
                    : Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            IconButton(
              tooltip: audio ? 'Mute track' : 'Show or hide track',
              style: IconButton.styleFrom(
                minimumSize: const Size(24, 24),
                padding: EdgeInsets.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              iconSize: 14,
              onPressed: locked || flat && !audio
                  ? null
                  : () => e.change((s) {
                      if (audio) {
                        s['muted'] = !hidden;
                      } else {
                        s['layout'][key]['visible'] = hidden;
                      }
                    }),
              icon: Icon(
                audio
                    ? (hidden
                          ? Icons.volume_off_rounded
                          : Icons.volume_up_rounded)
                    : (hidden
                          ? Icons.visibility_off_rounded
                          : Icons.visibility_rounded),
                color: hidden
                    ? Theme.of(context).colorScheme.onSurfaceVariant
                    : Theme.of(context).colorScheme.onSurface,
              ),
            ),
          ],
        ),
      );
    }

    return SizedBox(
      width: 120,
      child: Padding(
        padding: const EdgeInsets.only(right: 6),
        child: Column(
          children: [
            const SizedBox(height: 26),
            if (!e.project['flattened'])
              Expanded(
                flex: 44,
                child: row('camera', 'Cam', const Color(0xff8b5cf6)),
              ),
            if (!e.project['flattened']) const SizedBox(height: 6),
            Expanded(flex: 56, child: row('screen', 'Screen', accent)),
            if (e.project['channels'] > 0) ...[
              const SizedBox(height: 6),
              SizedBox(height: 28, child: row('audio', 'Mic', success)),
            ],
            const SizedBox(height: 10),
          ],
        ),
      ),
    );
  }
}

void applyMarker(EditorController e, String id) => e.change(
  (s) => runEdit(
    s,
    {'action': 'remove_marker', 'markerId': id},
    e.project['duration'],
    {},
  ),
);

Color? parseGroupColor(String? hex) {
  if (hex == null || hex.isEmpty) return null;
  final clean = hex.replaceFirst('#', '');
  if (clean.length == 6) {
    final v = int.tryParse('FF$clean', radix: 16);
    return v == null ? null : Color(v);
  }
  if (clean.length == 8) {
    final v = int.tryParse(clean, radix: 16);
    return v == null ? null : Color(v);
  }
  return null;
}

const clipColorPresets = <ColorPreset>[
  ColorPreset('Default', null),
  ColorPreset('Indigo', '6366F1'),
  ColorPreset('Teal', '14B8A6'),
  ColorPreset('Amber', 'F59E0B'),
  ColorPreset('Rose', 'F43F5E'),
  ColorPreset('Sky', '38BDF8'),
];

String _formatClipRange(int startMs, int endMs) {
  String fmt(int ms) {
    final total = (ms / 1000).round();
    final m = total ~/ 60;
    final s = (total % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  return '${fmt(startMs)}–${fmt(endMs)}';
}

/// Groups 2+ clips, prompting the user to pick a winner if any same-track clips
/// have conflicting frame positions/sizes.
Future<String?> groupClipsWithConflictCheck(
  BuildContext context,
  EditorController editor, {
  List<String>? clipIds,
  String? name,
  String? color,
}) async {
  final targetIds = clipIds ?? editor.selectedClipIds.toList();
  final conflicts = editor.detectGroupFrameConflicts(targetIds);
  if (conflicts.isEmpty) {
    return editor.groupSelectedClips(
      clipIds: targetIds,
      name: name,
      color: color,
    );
  }
  final resolved = await showGroupFrameConflictDialog(context, conflicts);
  if (resolved == null) return null; // User cancelled grouping.
  return editor.groupSelectedClips(
    clipIds: targetIds,
    name: name,
    color: color,
    resolvedTrackLayouts: resolved,
  );
}

/// Opens a conflict resolver dialog showing visual mini-canvas previews for each
/// conflicting frame position. Returns a track -> chosen LayerStyle map (empty map
/// means "keep each clip's own position"), or `null` if cancelled.
Future<Map<String, Json>?> showGroupFrameConflictDialog(
  BuildContext context,
  List<GroupFrameConflict> conflicts,
) {
  return showDialog<Map<String, Json>>(
    context: context,
    builder: (_) => _GroupFrameConflictDialog(conflicts: conflicts),
  );
}

class _GroupFrameConflictDialog extends StatefulWidget {
  const _GroupFrameConflictDialog({required this.conflicts});

  final List<GroupFrameConflict> conflicts;

  @override
  State<_GroupFrameConflictDialog> createState() =>
      _GroupFrameConflictDialogState();
}

class _GroupFrameConflictDialogState extends State<_GroupFrameConflictDialog> {
  // Value is option index, or -1 for "Keep each clip's own position".
  late final Map<String, int> _choices = {
    for (final c in widget.conflicts) c.track: 0,
  };

  String _fmtFrame(Json s) {
    final x = ((s['x'] as num?) ?? 0).round();
    final y = ((s['y'] as num?) ?? 0).round();
    final w = ((s['width'] as num?) ?? 0).round();
    final h = ((s['height'] as num?) ?? 0).round();
    final mode = s['fill'] == true ? 'Fill' : 'Fit';
    return 'X: $x, Y: $y · $w×$h · $mode';
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: Theme.of(context).colorScheme.surface,
      title: Row(
        children: [
          Icon(
            Icons.compare_arrows_rounded,
            size: 18,
            color: Theme.of(context).colorScheme.legible(warn),
          ),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              'Resolve Frame Position Conflict',
              style: TextStyle(fontSize: 16),
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Some clips you are grouping have different frame positions or sizes. '
                'Choose which layout you want to keep for the group:',
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                  height: 1.35,
                ),
              ),
              const SizedBox(height: 12),
              for (final conflict in widget.conflicts) ...[
                Text(
                  '${conflict.trackName} track',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: Theme.of(context).colorScheme.onSurface,
                  ),
                ),
                const SizedBox(height: 6),
                for (var i = 0; i < conflict.options.length; i++)
                  _optionCard(
                    selected: _choices[conflict.track] == i,
                    onTap: () => setState(() => _choices[conflict.track] = i),
                    canvasW: conflict.canvasWidth,
                    canvasH: conflict.canvasHeight,
                    style: conflict.options[i].style,
                    title: conflict.options[i].clipLabels.join(', '),
                    subtitle: _fmtFrame(conflict.options[i].style),
                  ),
                _optionCard(
                  selected: _choices[conflict.track] == -1,
                  onTap: () => setState(() => _choices[conflict.track] = -1),
                  title: "Keep each clip's own position",
                  subtitle: 'Do not overwrite existing per-clip framing',
                ),
                const SizedBox(height: 10),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          onPressed: () {
            final resolved = <String, Json>{};
            for (final conflict in widget.conflicts) {
              final idx = _choices[conflict.track] ?? 0;
              if (idx >= 0 && idx < conflict.options.length) {
                resolved[conflict.track] = clone(conflict.options[idx].style);
              }
            }
            Navigator.of(context).pop(resolved);
          },
          icon: const Icon(Icons.link_rounded, size: 16),
          label: const Text('Apply & Group'),
        ),
      ],
    );
  }

  Widget _optionCard({
    required bool selected,
    required VoidCallback onTap,
    required String title,
    required String subtitle,
    double? canvasW,
    double? canvasH,
    Json? style,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      decoration: BoxDecoration(
        color: selected
            ? accent.withValues(alpha: 0.14)
            : Theme.of(context).colorScheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: selected
              ? accent
              : Theme.of(context).colorScheme.outlineVariant,
          width: selected ? 1.5 : 1,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Row(
            children: [
              Icon(
                selected
                    ? Icons.radio_button_checked_rounded
                    : Icons.radio_button_unchecked_rounded,
                size: 16,
                color: selected
                    ? accent
                    : Theme.of(context).colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              if (canvasW != null && canvasH != null && style != null) ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: SizedBox(
                    width: 56,
                    height: 32,
                    child: CustomPaint(
                      painter: _MiniFramePainter(
                        canvasW: canvasW,
                        canvasH: canvasH,
                        style: style,
                        highlight: selected ? accent : Colors.white70,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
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
            ],
          ),
        ),
      ),
    );
  }
}

class _MiniFramePainter extends CustomPainter {
  const _MiniFramePainter({
    required this.canvasW,
    required this.canvasH,
    required this.style,
    required this.highlight,
  });

  final double canvasW;
  final double canvasH;
  final Json style;
  final Color highlight;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = const Color(0xFF0D1721),
    );
    if (canvasW <= 0 || canvasH <= 0) return;
    final sx = size.width / canvasW;
    final sy = size.height / canvasH;
    final rect = Rect.fromLTWH(
      (((style['x'] as num?) ?? 0) * sx).clamp(0.0, size.width),
      (((style['y'] as num?) ?? 0) * sy).clamp(0.0, size.height),
      (((style['width'] as num?) ?? 0) * sx).clamp(2.0, size.width),
      (((style['height'] as num?) ?? 0) * sy).clamp(2.0, size.height),
    );
    canvas.drawRect(rect, Paint()..color = highlight.withValues(alpha: 0.35));
    canvas.drawRect(
      rect,
      Paint()
        ..color = highlight
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
  }

  @override
  bool shouldRepaint(_MiniFramePainter old) =>
      old.style != style ||
      old.highlight != highlight ||
      old.canvasW != canvasW ||
      old.canvasH != canvasH;
}

/// Interactive picker so users can group 2+ clips without modifier-key multi-select.
Future<void> showGroupClipsDialog(
  BuildContext context,
  EditorController editor, {
  Iterable<String>? initialClipIds,
}) async {
  final order = [for (final t in editor.tracks) t['id']];
  final allClips = [...editor.clips]
    ..sort((a, b) {
      final t = ((a['timelineStartMs'] as num?) ?? 0).compareTo(
        (b['timelineStartMs'] as num?) ?? 0,
      );
      if (t != 0) return t;
      int row(Json c) => order.indexOf(c['trackId']);
      return row(a).compareTo(row(b));
    });
  if (allClips.length < 2) return;

  final result = await showDialog<({List<String> clipIds, String name})>(
    context: context,
    builder: (dialogContext) => _GroupClipsDialog(
      editor: editor,
      allClips: allClips,
      initialClipIds: initialClipIds ?? editor.selectedClipIds,
    ),
  );
  if (result != null && result.clipIds.length >= 2 && context.mounted) {
    await groupClipsWithConflictCheck(
      context,
      editor,
      clipIds: result.clipIds,
      name: result.name,
    );
  }
}

class _GroupClipsDialog extends StatefulWidget {
  const _GroupClipsDialog({
    required this.editor,
    required this.allClips,
    required this.initialClipIds,
  });

  final EditorController editor;
  final List<Json> allClips;
  final Iterable<String> initialClipIds;

  @override
  State<_GroupClipsDialog> createState() => _GroupClipsDialogState();
}

class _GroupClipsDialogState extends State<_GroupClipsDialog> {
  late final TextEditingController _nameCtrl;
  late final Set<String> _selectedIds;
  late final Map<String, Json> _groupById;

  @override
  void initState() {
    super.initState();
    final validIds = {for (final c in widget.allClips) c['id'] as String};
    _selectedIds = {
      for (final id in widget.initialClipIds)
        if (validIds.contains(id)) id,
    };
    _nameCtrl = TextEditingController(
      text: 'Group ${widget.editor.groups.length + 1}',
    );
    _groupById = {for (final g in widget.editor.groups) g['id'] as String: g};
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final canConfirm = _selectedIds.length >= 2;
    return AlertDialog(
      backgroundColor: Theme.of(context).colorScheme.surface,
      title: const Row(
        children: [
          Icon(Icons.link_rounded, size: 18, color: accent),
          SizedBox(width: 8),
          Text('Group Clips', style: TextStyle(fontSize: 16)),
        ],
      ),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _nameCtrl,
              decoration: const InputDecoration(
                labelText: 'Group name',
                isDense: true,
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              canConfirm
                  ? 'Selected ${_selectedIds.length} clips to move, delete, and prompt together:'
                  : 'Select at least 2 clips to group together:',
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 280),
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: widget.allClips.length,
                itemBuilder: (context, index) {
                  final clip = widget.allClips[index];
                  final cid = clip['id'] as String;
                  final checked = _selectedIds.contains(cid);
                  final track =
                      '${widget.editor.trackOf(clip)?['name'] ?? 'Clip'}';
                  final label =
                      (clip['label'] as String?)?.trim().isNotEmpty == true
                      ? (clip['label'] as String).trim()
                      : track;
                  final startMs = ((clip['timelineStartMs'] as num?) ?? 0)
                      .round();
                  final endMs = ((clip['timelineEndMs'] as num?) ?? 0).round();
                  final gid = clip['groupId'] as String?;
                  final existingGroup = gid != null ? _groupById[gid] : null;
                  return CheckboxListTile(
                    dense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                    value: checked,
                    onChanged: (value) {
                      setState(() {
                        if (value == true) {
                          _selectedIds.add(cid);
                        } else {
                          _selectedIds.remove(cid);
                        }
                      });
                    },
                    title: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    subtitle: Text(
                      '$track · ${_formatClipRange(startMs, endMs)}'
                      '${existingGroup != null ? " · in ${existingGroup['name']}" : ""}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          onPressed: canConfirm
              ? () => Navigator.of(context).pop((
                  clipIds: _selectedIds.toList(),
                  name: _nameCtrl.text.trim(),
                ))
              : null,
          icon: const Icon(Icons.link_rounded, size: 16),
          label: Text(
            canConfirm ? 'Group ${_selectedIds.length} clips' : 'Group',
          ),
        ),
      ],
    );
  }
}

class ClipInspector extends StatelessWidget {
  const ClipInspector({
    super.key,
    required this.editor,
    required this.clip,
    required this.onCopyAiPrompt,
    this.onBack,
  });

  final EditorController editor;
  final Json clip;
  final VoidCallback onCopyAiPrompt;
  final VoidCallback? onBack;

  Widget _kv(BuildContext context, String key, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(
      children: [
        Text(
          key,
          style: TextStyle(
            fontSize: 11,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            value,
            textAlign: TextAlign.right,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11,
              color: Theme.of(context).colorScheme.onSurface,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final clipId = clip['id'] as String;
    final assetId = clip['assetId'] as String? ?? '';
    final asset = editor.assetById(assetId);
    final kind = asset?['kind'] as String? ?? 'imported_video';
    final origin = asset?['origin'] as String? ?? 'imported';
    final isPlaceholder =
        clip['placeholder'] == true || kind == 'ai_placeholder';
    final isLegacyFlat = kind == 'flattened_legacy';
    final track = editor.trackOf(clip);
    final trackId = track?['id'] as String? ?? '';
    final trackName = track?['name'] as String? ?? 'No track';
    final isAudio = isAudioClip(clip);
    final label =
        (clip['label'] as String?) ?? (asset?['label'] as String?) ?? 'Clip';
    final fitMode = (clip['fitMode'] as String?) ?? 'fit';
    final isMuted = clip['muted'] == true;
    final volume = ((clip['volume'] as num?)?.toDouble() ?? 1.0).clamp(
      0.0,
      1.0,
    );
    final tlStart = (clip['timelineStartMs'] as int?) ?? 0;
    final tlEnd = (clip['timelineEndMs'] as int?) ?? 0;
    final srcStart = (clip['sourceStartMs'] as int?) ?? 0;
    final srcEnd = (clip['sourceEndMs'] as int?) ?? 0;
    final mediaDuration =
        (asset?['mediaDurationMs'] as int?) ?? (srcEnd - srcStart);
    final groupId = clip['groupId'] as String?;
    final group = groupId != null ? editor.groupById(groupId) : null;
    final meta = asset?['metadata'] is Map ? asset!['metadata'] as Map : null;
    final prompt = meta?['prompt'] as String?;
    final scriptBeatRef = meta?['scriptBeatRef'] as String?;
    final transcriptRef = meta?['transcriptRef'] as String?;

    final badgeColor = isPlaceholder
        ? warn
        : kind == 'ai_video'
        ? accentSecondary
        : trackColor(context, track);

    return Container(
      margin: const EdgeInsets.only(top: 6),
      child: Material(
        color: Theme.of(context).colorScheme.surfaceContainer,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: badgeColor.withValues(alpha: 0.45)),
        ),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    isPlaceholder
                        ? Icons.auto_awesome_outlined
                        : isAudio
                        ? Icons.graphic_eq_rounded
                        : clip['sourceRole'] == 'camera'
                        ? Icons.videocam_rounded
                        : Icons.movie_outlined,
                    size: 16,
                    color: Theme.of(context).colorScheme.legible(badgeColor),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: Theme.of(context).colorScheme.onSurface,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Rename clip',
                    iconSize: 15,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints.tightFor(
                      width: 24,
                      height: 24,
                    ),
                    onPressed: () async {
                      final next = await askName(context, 'Rename clip', label);
                      if (next == null) return;
                      editor.updateClipProps(clipId, (c) => c['label'] = next);
                    },
                    icon: Icon(
                      Icons.edit_outlined,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  if (onBack != null)
                    IconButton(
                      tooltip: 'Back to layout',
                      iconSize: 16,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints.tightFor(
                        width: 24,
                        height: 24,
                      ),
                      onPressed: onBack,
                      icon: Icon(
                        Icons.close_rounded,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 5,
                runSpacing: 4,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: badgeColor.withValues(alpha: 0.16),
                      borderRadius: pillRadius,
                      border: Border.all(
                        color: badgeColor.withValues(alpha: 0.5),
                      ),
                    ),
                    child: Text(
                      isPlaceholder ? 'AI Slot' : kind.replaceAll('_', ' '),
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: Theme.of(context).colorScheme
                            .legible(badgeColor),
                      ),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.surfaceContainerHigh,
                      borderRadius: pillRadius,
                      border: Border.all(
                        color: Theme.of(context).colorScheme.outlineVariant,
                      ),
                    ),
                    child: Text(
                      '$trackName  ·  $origin',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerLowest,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: Theme.of(context).colorScheme.outlineVariant,
                  ),
                ),
                child: Column(
                  children: [
                    _kv(
                      context,
                      'Timeline',
                      '${timestamp(tlStart, precise: true)} – ${timestamp(tlEnd, precise: true)}',
                    ),
                    _kv(
                      context,
                      'Source',
                      '${timestamp(srcStart, precise: true)} – ${timestamp(srcEnd, precise: true)}',
                    ),
                    _kv(
                      context,
                      'Media',
                      timestamp(mediaDuration, precise: true),
                    ),
                  ],
                ),
              ),
              if (isLegacyFlat) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: Theme.of(context).colorScheme.outlineVariant,
                    ),
                  ),
                  child: Text(
                    'Flattened legacy asset — independent layer geometry controls are disabled.',
                    style: TextStyle(
                      fontSize: 11,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
              if (!isAudio) ...[
                const SizedBox(height: 10),
                Text(
                  'Scaling',
                  style: TextStyle(
                    fontSize: 11,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 5),
                Opacity(
                  opacity: isLegacyFlat ? 0.45 : 1,
                  child: Container(
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                      color: Theme.of(context)
                          .colorScheme
                          .surfaceContainerLowest,
                      borderRadius: radius,
                      border: Border.all(
                        color: Theme.of(context).colorScheme.outlineVariant,
                      ),
                    ),
                    child: Row(
                      children: [
                        for (final mode in ['fit', 'fill'])
                          Expanded(
                            child: Material(
                              color: fitMode == mode
                                  ? Theme.of(context).colorScheme.surfaceBright
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(8),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(8),
                                onTap: isLegacyFlat
                                    ? null
                                    : () => editor.updateClipProps(
                                        clipId,
                                        (c) => c['fitMode'] = mode,
                                      ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 6,
                                  ),
                                  child: Text(
                                    mode == 'fit' ? 'Fit' : 'Fill',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                      color: fitMode == mode
                                          ? Theme.of(context)
                                                .colorScheme
                                                .onSurface
                                          : Theme.of(context)
                                                .colorScheme
                                                .onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 10),
              Row(
                children: [
                  Text(
                    'Track',
                    style: TextStyle(
                      fontSize: 11,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      trackName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.end,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  for (final (label, icon, delta) in [
                    ('Move track up', Icons.arrow_upward_rounded, -1),
                    ('Move track down', Icons.arrow_downward_rounded, 1),
                  ])
                    IconButton(
                      tooltip: label,
                      iconSize: 16,
                      visualDensity: VisualDensity.compact,
                      onPressed: editor.canMoveTrack(trackId, delta)
                          ? () => editor.moveTrackBy(trackId, delta)
                          : null,
                      icon: Icon(icon, semanticLabel: label),
                    ),
                ],
              ),
              if (!isAudio) ...[
                const SizedBox(height: 8),
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    Text(
                      'Frame position',
                      style: TextStyle(
                        fontSize: 11,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: clip['layerOverride'] != null
                            ? accent.withValues(alpha: 0.16)
                            : Theme.of(context)
                                  .colorScheme
                                  .surfaceContainerHigh,
                        borderRadius: pillRadius,
                      ),
                      child: Text(
                        clip['layerOverride'] != null
                            ? 'Custom'
                            : 'Track frame',
                        style: TextStyle(
                          fontSize: 9,
                          fontWeight: FontWeight.w600,
                          color: clip['layerOverride'] != null
                              ? accent
                              : Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Builder(
                  builder: (_) {
                    final style = editor.effectiveClipLayerStyle(clip);
                    final fx = ((style['x'] as num?) ?? 0).round();
                    final fy = ((style['y'] as num?) ?? 0).round();
                    final fw = ((style['width'] as num?) ?? 0).round();
                    final fh = ((style['height'] as num?) ?? 0).round();
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          'X: $fx, Y: $fy  ·  $fw × $fh',
                          style: TextStyle(
                            fontSize: 11,
                            color: Theme.of(context).colorScheme.onSurface,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 4,
                          runSpacing: 4,
                          children: [
                            if (!isLegacyFlat)
                              TextButton.icon(
                                style: TextButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                  ),
                                  minimumSize: const Size(0, 26),
                                ),
                                onPressed: () => editor
                                  ..showSelection()
                                  ..select(
                                    clip['sourceRole'] == 'camera'
                                        ? 'camera'
                                        : 'screen',
                                  ),
                                icon: const Icon(
                                  Icons.open_with_rounded,
                                  size: 13,
                                ),
                                label: const Text(
                                  'Edit on canvas',
                                  style: TextStyle(fontSize: 10),
                                ),
                              ),
                            if (!isLegacyFlat)
                              TextButton.icon(
                                style: TextButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                  ),
                                  minimumSize: const Size(0, 26),
                                ),
                                onPressed: () =>
                                    editor.applyClipFrameToTrackFrame(clipId),
                                icon: const Icon(
                                  Icons.copy_all_rounded,
                                  size: 13,
                                ),
                                label: const Text(
                                  'Apply frame to track',
                                  style: TextStyle(fontSize: 10),
                                ),
                              ),
                            if (clip['layerOverride'] != null && !isLegacyFlat)
                              TextButton(
                                style: TextButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                  ),
                                  minimumSize: const Size(0, 26),
                                ),
                                onPressed: () => editor.useTrackFrame(clipId),
                                child: Text(
                                  'Use track frame',
                                  style: TextStyle(
                                    fontSize: 10,
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onSurfaceVariant,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Text(
                      'Visibility',
                      style: TextStyle(
                        fontSize: 11,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const Spacer(),
                    TextButton.icon(
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        minimumSize: const Size(0, 28),
                      ),
                      onPressed: () => editor.setClipVisibility(
                        clipId,
                        EditorController.isClipHidden(clip),
                      ),
                      icon: Icon(
                        EditorController.isClipHidden(clip)
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                        size: 15,
                        color: EditorController.isClipHidden(clip)
                            ? Theme.of(context).colorScheme.legible(warn)
                            : Theme.of(context).colorScheme.onSurface,
                      ),
                      label: Text(
                        EditorController.isClipHidden(clip) ? 'Show' : 'Hide',
                        style: TextStyle(
                          fontSize: 11,
                          color: EditorController.isClipHidden(clip)
                              ? Theme.of(context).colorScheme.legible(warn)
                              : Theme.of(context).colorScheme.onSurface,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 6),
              Row(
                children: [
                  Text(
                    'Clip audio',
                    style: TextStyle(
                      fontSize: 11,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    isMuted ? 'Muted' : '${(volume * 100).round()}%',
                    style: TextStyle(
                      fontSize: 11,
                      color: Theme.of(context).colorScheme.onSurface,
                    ),
                  ),
                ],
              ),
              Row(
                children: [
                  tool(
                    isMuted ? 'Unmute clip' : 'Mute clip',
                    isMuted
                        ? Icons.volume_off_rounded
                        : Icons.volume_up_rounded,
                    () => editor.updateClipProps(
                      clipId,
                      (c) => c['muted'] = !isMuted,
                    ),
                  ),
                  Expanded(
                    child: Slider(
                      value: volume,
                      onChangeStart: (_) => editor.history.begin(),
                      onChangeEnd: (_) => editor.history.end(),
                      onChanged: (val) => editor.updateClipProps(clipId, (c) {
                        c['volume'] = val;
                        if (val > 0 && c['muted'] == true) c['muted'] = false;
                      }),
                    ),
                  ),
                ],
              ),
              if (group != null) ...[
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surfaceContainerLowest,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color:
                          (parseGroupColor(group['color'] as String?) ?? accent)
                              .withValues(alpha: 0.5),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.link_rounded,
                        size: 14,
                        color:
                            parseGroupColor(group['color'] as String?) ??
                            accent,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          '${group['name']}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      TextButton(
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                        ),
                        onPressed: () =>
                            editor.selectGroup(group['id'] as String),
                        child: const Text(
                          'Select',
                          style: TextStyle(fontSize: 11),
                        ),
                      ),
                      TextButton(
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                        ),
                        onPressed: () =>
                            editor.ungroupClips(group['id'] as String),
                        child: const Text(
                          'Ungroup',
                          style: TextStyle(fontSize: 11),
                        ),
                      ),
                    ],
                  ),
                ),
              ] else if (editor.selectedClipIds.length >= 2) ...[
                const SizedBox(height: 6),
                OutlinedButton.icon(
                  onPressed: () => groupClipsWithConflictCheck(context, editor),
                  icon: const Icon(Icons.link_rounded, size: 15),
                  label: Text(
                    'Group ${editor.selectedClipIds.length} Selected Clips',
                    style: const TextStyle(fontSize: 11),
                  ),
                ),
              ] else if (editor.clips.length >= 2) ...[
                const SizedBox(height: 6),
                OutlinedButton.icon(
                  onPressed: () => showGroupClipsDialog(
                    context,
                    editor,
                    initialClipIds: [clipId],
                  ),
                  icon: const Icon(Icons.link_rounded, size: 15),
                  label: const Text(
                    'Group with…',
                    style: TextStyle(fontSize: 11),
                  ),
                ),
              ],
              if (group != null && editor.clips.length >= 2) ...[
                const SizedBox(height: 4),
                TextButton.icon(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                  ),
                  onPressed: () => showGroupClipsDialog(
                    context,
                    editor,
                    initialClipIds: editor.selectedClipIds.isNotEmpty
                        ? editor.selectedClipIds
                        : [clipId],
                  ),
                  icon: const Icon(Icons.add_link_rounded, size: 14),
                  label: const Text(
                    'Group with another clip…',
                    style: TextStyle(fontSize: 11),
                  ),
                ),
              ],
              if ((prompt != null && prompt.isNotEmpty) ||
                  (scriptBeatRef != null && scriptBeatRef.isNotEmpty) ||
                  (transcriptRef != null && transcriptRef.isNotEmpty)) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surfaceContainerLowest,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: warn.withValues(alpha: 0.35)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'AI Slot Metadata',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: Theme.of(context).colorScheme.legible(warn),
                        ),
                      ),
                      if (prompt != null && prompt.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          prompt,
                          style: TextStyle(
                            fontSize: 11,
                            color: Theme.of(context).colorScheme.onSurface,
                            height: 1.3,
                          ),
                        ),
                      ],
                      if (scriptBeatRef != null && scriptBeatRef.isNotEmpty)
                        _kv(context, 'Script beat', scriptBeatRef),
                      if (transcriptRef != null && transcriptRef.isNotEmpty)
                        _kv(context, 'Transcript ref', transcriptRef),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  OutlinedButton.icon(
                    onPressed: () => editor.splitClipAtPlayhead(clipId: clipId),
                    icon: const Icon(Icons.content_cut_rounded, size: 14),
                    label: const Text('Split', style: TextStyle(fontSize: 11)),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => editor.duplicateClip(clipId),
                    icon: const Icon(Icons.copy_rounded, size: 14),
                    label: const Text(
                      'Duplicate',
                      style: TextStyle(fontSize: 11),
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => editor.reorderClip(clipId, -1),
                    icon: const Icon(Icons.arrow_back_rounded, size: 14),
                    label: const Text(
                      'Earlier',
                      style: TextStyle(fontSize: 11),
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => editor.reorderClip(clipId, 1),
                    icon: const Icon(Icons.arrow_forward_rounded, size: 14),
                    label: const Text('Later', style: TextStyle(fontSize: 11)),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              FilledButton.tonalIcon(
                onPressed: onCopyAiPrompt,
                icon: const Icon(Icons.auto_awesome_outlined, size: 15),
                label: const Text('Copy AI Prompt'),
              ),
              const SizedBox(height: 6),
              TextButton.icon(
                style: TextButton.styleFrom(foregroundColor: recordRed),
                onPressed: () =>
                    editor.removeClip(clipId, deleteWholeGroup: false),
                icon: const Icon(Icons.delete_outline_rounded, size: 15),
                label: const Text('Remove from timeline'),
              ),
              Text(
                'Source asset remains safe in the Assets pool.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 10,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class GroupInspector extends StatelessWidget {
  const GroupInspector({
    super.key,
    required this.editor,
    required this.group,
    required this.onCopyAiPrompt,
    this.onBack,
  });

  final EditorController editor;
  final Json group;
  final VoidCallback onCopyAiPrompt;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final groupId = group['id'] as String;
    final name = (group['name'] as String?) ?? 'Group';
    final colorHex = group['color'] as String?;
    final groupColor = parseGroupColor(colorHex) ?? accent;
    final memberIds = [
      for (final cid in (group['clipIds'] as List? ?? const []))
        if (cid is String) cid,
    ];
    final members = [
      for (final cid in memberIds)
        if (editor.clipById(cid) != null) editor.clipById(cid)!,
    ];

    return Container(
      margin: const EdgeInsets.only(top: 6),
      child: Material(
        color: Theme.of(context).colorScheme.surfaceContainer,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: groupColor.withValues(alpha: 0.5)),
        ),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.link_rounded, size: 16, color: groupColor),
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
                  IconButton(
                    tooltip: 'Rename group',
                    iconSize: 15,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints.tightFor(
                      width: 24,
                      height: 24,
                    ),
                    onPressed: () async {
                      final next = await askName(context, 'Rename group', name);
                      if (next == null) return;
                      editor.renameGroup(groupId, next);
                    },
                    icon: Icon(
                      Icons.edit_outlined,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  if (onBack != null)
                    IconButton(
                      tooltip: 'Back to layout',
                      iconSize: 16,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints.tightFor(
                        width: 24,
                        height: 24,
                      ),
                      onPressed: onBack,
                      icon: Icon(
                        Icons.close_rounded,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              ColorPalettePicker(
                label: 'Group color',
                value: colorHex,
                presets: clipColorPresets,
                onChanged: (hex) => editor.updateGroupColor(
                  groupId,
                  hex == null ? null : '#$hex',
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'Linked clips (${members.length})',
                style: TextStyle(
                  fontSize: 11,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 6),
              for (final m in members)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Material(
                    color: Theme.of(context).colorScheme.surfaceContainerLowest,
                    borderRadius: BorderRadius.circular(8),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: () => editor.selectClip(m['id'] as String),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 6,
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(
                                color: groupColor,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                '${editor.trackOf(m)?['name']} · ${m['label'] ?? 'Clip'}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 11),
                              ),
                            ),
                            Text(
                              timestamp(
                                (m['timelineEndMs'] as int) -
                                    (m['timelineStartMs'] as int),
                              ),
                              style: TextStyle(
                                fontSize: 10,
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurfaceVariant,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  if (members.isNotEmpty) ...[
                    OutlinedButton.icon(
                      onPressed: () => editor.splitClipAtPlayhead(
                        clipId: members.first['id'] as String,
                      ),
                      icon: const Icon(Icons.content_cut_rounded, size: 14),
                      label: const Text(
                        'Split group',
                        style: TextStyle(fontSize: 11),
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: () =>
                          editor.duplicateClip(members.first['id'] as String),
                      icon: const Icon(Icons.copy_rounded, size: 14),
                      label: const Text(
                        'Duplicate',
                        style: TextStyle(fontSize: 11),
                      ),
                    ),
                  ],
                  OutlinedButton.icon(
                    onPressed: () => editor.ungroupClips(groupId),
                    icon: const Icon(Icons.link_off_rounded, size: 14),
                    label: const Text(
                      'Ungroup',
                      style: TextStyle(fontSize: 11),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              FilledButton.tonalIcon(
                onPressed: onCopyAiPrompt,
                icon: const Icon(Icons.auto_awesome_outlined, size: 15),
                label: const Text('Copy AI Prompt'),
              ),
              if (members.isNotEmpty) ...[
                const SizedBox(height: 6),
                TextButton.icon(
                  style: TextButton.styleFrom(foregroundColor: recordRed),
                  onPressed: () => editor.removeClip(
                    members.first['id'] as String,
                    deleteWholeGroup: true,
                  ),
                  icon: const Icon(Icons.delete_outline_rounded, size: 15),
                  label: const Text('Remove group from timeline'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
