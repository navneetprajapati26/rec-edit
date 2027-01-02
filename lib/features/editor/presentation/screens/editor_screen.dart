import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/platform/media_widgets.dart';
import '../../../../core/platform/platform_selection.dart';
import '../../../../core/platform/responsive.dart';
import '../../../../core/theme/desktop.dart';
import '../../../../core/widgets/controls.dart';
import '../../../../core/widgets/dialogs.dart';
import '../../../../core/workspace/workspace.dart';
import '../../../../generated/recorder.g.dart';
import '../../../library/presentation/screens/settings.dart';
import '../../../mcp/application/integration.dart';
import '../../../mcp/presentation/widgets/clip_prompt.dart';
import '../../../mcp/presentation/widgets/permissions_dialog.dart';
import '../../../mcp/presentation/widgets/settings.dart';
import '../../../silence/presentation/widgets/panel.dart';
import '../../../studio/presentation/screens/studio_screen.dart';
import '../../../instagram/presentation/widgets/instagram_card.dart';
import '../../../instagram/presentation/widgets/instagram_dialog.dart';
import '../../../linkedin/presentation/widgets/linkedin_card.dart';
import '../../../linkedin/presentation/widgets/linkedin_dialog.dart';
import '../../../youtube/presentation/widgets/youtube_dialog.dart';
import '../../../youtube/presentation/widgets/youtube_link_card.dart';
import '../../../youtube/presentation/widgets/youtube_thumbnail_dialog.dart';
import '../../domain/edit_model.dart';
import '../controllers/editor_controller.dart';
import '../widgets/assets_panel.dart';
import '../widgets/export_dialog.dart';
import '../widgets/layout_controls.dart';
import '../widgets/panels.dart';
import '../widgets/preset_dialog.dart';
import '../widgets/timeline_view.dart';

class EditorScreen extends ConsumerStatefulWidget {
  const EditorScreen(this.data, {super.key});
  final Json data;
  @override
  ConsumerState<EditorScreen> createState() => _EditorScreenState();
}

class _EditorScreenState extends ConsumerState<EditorScreen> {
  /// Kept, because `ref` stops working when this screen is gone.
  late final workspace = ref.read(workspaceProvider.notifier);

  /// A snapshot: read it again after every change or `await`.
  WorkspaceState get _workspaceState => ref.read(workspaceProvider);
  late final e = EditorController(workspace.api, widget.data['project']);
  int get texture => (widget.data['texture'] as num?)?.toInt() ?? -1;
  bool full = false, leaving = false;
  late final integration = ref.read(mcpProvider.notifier).service;
  @override
  void initState() {
    super.initState();
    e.view.restore(_workspaceState.prefs['desktop']);
    e.showSilence = e.view.workspace == 'Audio';
    final firstTakeId = widget.data['firstTakeId'] as String?;
    if (firstTakeId != null && e.clips.isEmpty) {
      final asset = e.assetById(firstTakeId);
      if (asset != null) e.addClipFromAsset(asset, startMs: 0);
    }
    e.exportConfig.addAll({
      for (final k in ['height', 'codec'])
        if (_workspaceState.prefs.containsKey(k)) k: _workspaceState.prefs[k],
    });
    if (widget.data['export'] == true) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) export();
      });
    }
    integration.close = close;
    integration.editor = e;
    integration.screen = context;
  }

  static const double _kMinProgramWidth = 290;
  static const double _kLeftHandleWidth = 12;
  static const double _kToolRailWidth = 0;
  static const double _kRightHandleWidth = 12;

  double _maxLeftWidth(
    double totalWidth, {
    required bool hasRight,
    required double rightWidth,
  }) {
    final reserved =
        _kLeftHandleWidth +
        _kToolRailWidth +
        _kMinProgramWidth +
        (hasRight ? rightWidth + _kRightHandleWidth : 0);
    final byAvailable = totalWidth - reserved;
    final byFraction = totalWidth * 0.70;
    return math.max(
      Workbench.minLeft,
      math.min(Workbench.maxLeft, math.min(byAvailable, byFraction)),
    );
  }

  final _leftHandleKey = GlobalKey();

  Workbench get v => e.view;
  void persist() {
    workspace.setting('desktop', v.json);
  }

  void toggle(String key) {
    v.maximized = v.maximized == key ? '' : key;
    e.refresh();
  }

  Future<void> leaveFor(String destination) async {
    if (e.blocked || leaving) return;
    leaving = true;
    e.externalBusy = true;
    try {
      await e.flush();
      await e.api.closeProject();
      if (mounted) {
        setState(() {});
        Navigator.pop(context, destination);
      }
    } catch (error) {
      leaving = false;
      e.externalBusy = false;
      if (mounted) message(context, error);
    }
  }

  @override
  void dispose() {
    integration.clearProjectState(e.id);
    integration.close = null;
    integration.editor = null;
    integration.screen = null;
    e.dispose();
    super.dispose();
  }

  Future<void> save() async {
    try {
      await e.flush();
    } catch (error) {
      if (mounted) message(context, error);
    }
  }

  Future<void> close() async {
    if (leaving || e.transition) return;
    e.externalBusy = true;
    setState(() => leaving = true);
    try {
      await e.flush();
      await e.api.closeProject();
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (mounted) {
        e.externalBusy = false;
        setState(() => leaving = false);
        message(context, error);
      }
    }
  }

  Future<void> rename() async {
    final next = await askName(context, 'Rename recording', e.project['name']);
    if (next == null) return;
    try {
      await e.api.manage(e.id, LibraryAction.rename, next);
      if (mounted) setState(() => e.project['name'] = next);
    } catch (error) {
      if (mounted) message(context, error);
    }
  }

  bool get supportsYouTube =>
      ref.read(platformBundleProvider).capabilities.supportsYouTube;

  bool get supportsInstagram =>
      ref.read(platformBundleProvider).capabilities.supportsInstagram;

  bool get supportsLinkedIn =>
      ref.read(platformBundleProvider).capabilities.supportsLinkedIn;

  Future<void> openSettings([
    SettingsSection section = SettingsSection.general,
  ]) => showDialog<void>(
    context: context,
    builder: (_) => Dialog(
      child: SizedBox(
        width: 960,
        height: 720,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: SettingsScreen(initial: section),
        ),
      ),
    ),
  );

  Future<void> uploadToYouTube() => _publishing(
    YouTubeDialog(e, openSettings: () => openSettings(SettingsSection.youTube)),
  );

  Future<void> publishToInstagram() => _publishing(
    InstagramDialog(
      e,
      openSettings: () => openSettings(SettingsSection.instagram),
    ),
  );

  Future<void> postToLinkedIn() => _publishing(
    LinkedInDialog(
      e,
      openSettings: () => openSettings(SettingsSection.linkedIn),
    ),
  );

  Future<void> sendYouTubeThumbnail() => _publishing(
    YouTubeThumbnailDialog(
      e,
      openSettings: () => openSettings(SettingsSection.youTube),
    ),
  );

  Future<void> _publishing(Widget dialog) async {
    if (e.blocked) return;
    e.externalBusy = true;
    try {
      if (e.playing) await e.command(EditorAction.playPause);
      if (mounted) {
        await showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (_) => dialog,
        );
      }
    } finally {
      e.externalBusy = false;
      if (mounted) e.refresh();
    }
  }

  Future<void> export() async {
    if (e.blocked) return;
    e.externalBusy = true;
    try {
      if (e.playing) await e.command(EditorAction.playPause);
      if (mounted) {
        await showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (_) => ExportDialog(
            e,
            texture,
            capabilities: ref.read(platformBundleProvider).capabilities,
          ),
        );
      }
    } finally {
      e.externalBusy = false;
      e.refresh();
    }
  }

  void fullscreen() {
    setState(() => full = !full);
    e.command(EditorAction.fullscreen);
  }

  Widget _topBarDivider() => Container(
    width: 1,
    height: 20,
    margin: const EdgeInsets.symmetric(horizontal: 6),
    color: Theme.of(context).colorScheme.outlineVariant,
  );

  Widget _buildMcpAiPill() {
    final caps =
        ref.watch(platformCapabilitiesProvider).asData?.value ??
        ref.read(platformBundleProvider).capabilities;
    final canEmbed = caps.embeddedMcpServer;

    Widget pillIcon(
      String tip,
      IconData icon,
      VoidCallback? onPressed, {
      Color? color,
    }) => IconButton(
      tooltip: tip,
      icon: Icon(icon, size: 17, color: color),
      onPressed: onPressed,
      style: IconButton.styleFrom(
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        minimumSize: const Size(28, 28),
        maximumSize: const Size(28, 28),
        padding: EdgeInsets.zero,
      ),
    );

    return Consumer(
      builder: (_, ref, _) {
        final mcp = ref.watch(
          mcpProvider.select(
            (mcp) => (
              running: canEmbed ? mcp.running : mcp.bridge.connected,
              endpoint: mcp.endpoint,
              canStart: !mcp.changing && mcp.validPort,
              allowed: mcp.allowed.length,
              allPermissionsAllowed: mcp.allPermissionsAllowed,
            ),
          ),
        );
        final running = mcp.running;
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: Theme.of(context).colorScheme.outlineVariant,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (canEmbed)
                pillIcon(
                  running
                      ? 'Stop MCP server (${mcp.endpoint})'
                      : 'Start MCP server (${mcp.endpoint})',
                  running
                      ? Icons.stop_circle_outlined
                      : Icons.play_circle_outline_rounded,
                  !mcp.canStart
                      ? null
                      : () =>
                            running ? integration.stop() : integration.start(),
                  color: running
                      ? Theme.of(context).colorScheme.legible(success)
                      : null,
                ),
              if (canEmbed)
                pillIcon(
                  'Copy MCP prompt (includes config & token)',
                  Icons.content_copy_rounded,
                  () => copyMcpConnectionPrompt(
                    context,
                    integration,
                    workspace.api,
                  ),
                ),
              pillIcon(
                'MCP Permissions (${mcp.allowed}/${rights.length} allowed)',
                Icons.verified_user_outlined,
                () => showMcpPermissionsDialog(context),
                color: mcp.allPermissionsAllowed
                    ? Theme.of(context).colorScheme.legible(success)
                    : null,
              ),
              pillIcon(
                'Copy AI Prompt',
                Icons.auto_awesome_outlined,
                _openCopyAiPrompt,
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _previewSurface() {
    if (texture < 0 || e.isEmptyContainer) {
      return DecoratedBox(
        decoration: BoxDecoration(
          color: const Color(0xff0d1721),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: Theme.of(context).colorScheme.outlineVariant,
          ),
        ),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.movie_creation_outlined,
                  size: 36,
                  color: Colors.white60,
                ),
                const SizedBox(height: 10),
                Text(
                  'Empty Multi-Clip Project',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Record a screen or camera take, import media, or add an AI Clip Slot from Assets.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12, color: Colors.white60),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return platformPreviewSurface(
      textureId: texture,
      surfaceKind: 'editor',
      layout: e.layout,
    );
  }

  Future<void> _openCopyAiPrompt({
    ClipPromptSelectionType? forceType,
    Json? asset,
  }) async {
    final ClipPromptSelectionType selectionType;
    final List<Json> selectedClips;
    final List<Json> promptAssets;
    String? groupId;
    String? groupName;

    if (forceType == ClipPromptSelectionType.asset && asset != null) {
      selectionType = ClipPromptSelectionType.asset;
      selectedClips = const [];
      promptAssets = [asset];
    } else if (e.selectedGroup != null &&
        (e.selected == 'group' || e.selectedClipIds.length > 1)) {
      final group = e.selectedGroup!;
      selectionType = ClipPromptSelectionType.group;
      groupId = group['id'] as String?;
      groupName = group['name'] as String?;
      final ids = {
        for (final cid in (group['clipIds'] as List? ?? const []))
          if (cid is String) cid,
      };
      selectedClips = [
        for (final c in e.clips)
          if (ids.contains(c['id'])) c,
      ];
      promptAssets = e.assets;
    } else if (e.selectedClips.isNotEmpty) {
      selectionType = ClipPromptSelectionType.clip;
      selectedClips = e.selectedClips;
      promptAssets = e.assets;
    } else if (e.assets.isNotEmpty) {
      selectionType = ClipPromptSelectionType.asset;
      selectedClips = const [];
      promptAssets = e.assets;
    } else {
      selectionType = ClipPromptSelectionType.clip;
      selectedClips = e.clips;
      promptAssets = e.assets;
    }

    final scriptText = e.projectScript['text'] as String?;
    final transcriptSegments = e.cachedTranscript?['segments'];
    String? transcriptExcerpt;
    if (transcriptSegments is List && transcriptSegments.isNotEmpty) {
      transcriptExcerpt = transcriptSegments
          .take(12)
          .map((s) => s is Map ? (s['text'] ?? '').toString() : '')
          .where((s) => s.isNotEmpty)
          .join(' ');
    }

    final width = (e.layout['width'] as num?)?.round() ?? 1920;
    final height = (e.layout['height'] as num?)?.round() ?? 1080;
    final fps = (e.project['fps'] as num?)?.toDouble() ?? 30.0;

    await showCopyClipPromptDialog(
      context: context,
      title: switch (selectionType) {
        ClipPromptSelectionType.group =>
          'Copy AI Prompt · ${groupName ?? "Group"}',
        ClipPromptSelectionType.asset =>
          'Copy AI Prompt · ${promptAssets.length == 1 ? (promptAssets.first['label'] ?? "Asset") : "Assets"}',
        ClipPromptSelectionType.clip => 'Copy AI Prompt',
      },
      mcpRunning: integration.running,
      fetchToken: () => workspace.api.mcpCredential(false),
      copiedMessage: 'AI prompt copied to clipboard.',
      promptBuilder:
          ({bool includeConnectionConfig = false, String? bearerToken}) =>
              buildClipPrompt(
                projectName: e.project['name'] as String? ?? 'Project',
                projectId: e.id,
                editRevision: e.revision,
                canvasWidth: width,
                canvasHeight: height,
                fps: fps,
                totalTimelineDurationMs: e.duration,
                mcpEndpoint: integration.endpoint,
                mcpRunning: integration.running,
                selectionType: selectionType,
                groupId: groupId,
                groupName: groupName,
                selectedClips: selectedClips,
                tracks: e.tracks,
                assets: promptAssets,
                allClips: e.clips,
                scriptText: scriptText,
                transcriptExcerpt: transcriptExcerpt,
                schemaVersion: (e.project['version'] as int?) ?? 3,
                includeConnectionConfig: includeConnectionConfig,
                bearerToken: bearerToken,
              ),
    );
  }

  Future<void> _recordInProject(CaptureMode mode) async {
    if (e.blocked) return;
    e.externalBusy = true;
    try {
      if (e.playing) await e.command(EditorAction.playPause);
      await e.flush();
      if (!mounted) return;
      final result = await Navigator.of(context).push<StudioCaptureResult>(
        MaterialPageRoute(
          builder: (_) => StudioScreen(
            targetProjectId: e.id,
            targetProjectName: e.project['name'] as String?,
            initialCaptureMode: mode,
            returnAssetOnFinish: true,
          ),
        ),
      );
      if (result != null && mounted) {
        final asset = await e.registerRecordedAsset(result, autoPlace: false);
        if (!mounted || asset == null) return;
        e.externalBusy = false;
        e.addClipFromAsset(asset, append: true);
      }
    } catch (error) {
      if (mounted) message(context, error);
    } finally {
      e.externalBusy = false;
      e.refresh();
    }
  }

  Future<void> _createAiSlot() async {
    if (e.blocked) return;
    final defaultWidth = (e.layout['width'] as num?)?.round() ?? 1920;
    final defaultHeight = (e.layout['height'] as num?)?.round() ?? 1080;
    final draft = await showCreateAiPlaceholderDialog(
      context,
      defaultWidth: defaultWidth,
      defaultHeight: defaultHeight,
    );
    if (draft == null || !mounted) return;
    final asset = await e.createAiPlaceholderAsset(draft, autoPlace: false);
    if (asset != null && mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text('Added AI Clip Slot “${draft.label}” to Assets.'),
          action: SnackBarAction(
            label: 'Place',
            onPressed: () => e.addClipFromAsset(asset, startMs: e.position),
          ),
        ),
      );
    }
  }

  Future<void> _createVoice() async {
    if (e.blocked) return;
    try {
      final voices = await e.api.voices();
      if (!mounted) return;
      if (voices.isEmpty) {
        message(context, 'No voices are installed on this Mac.');
        return;
      }
      final draft = await showCreateVoiceDialog(context, voices);
      if (draft == null || !mounted) return;
      message(context, 'Creating the voice…');
      final asset = await e.createVoice(
        draft.text,
        voiceId: draft.voice.id,
        rate: draft.rate,
      );
      if (!mounted) return;
      if (draft.addToTimeline) {
        e.placeAudio(asset, startMs: e.position, trackName: 'Voice');
      }
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      message(
        context,
        draft.addToTimeline
            ? 'Added the voice to the timeline.'
            : 'Added the voice to Assets.',
      );
    } catch (error) {
      if (mounted) message(context, error);
    }
  }

  Widget _buildAssetsPanel() {
    final caps = ref.read(platformBundleProvider).capabilities;
    return AssetsPanel(
      projectId: e.id,
      api: e.api,
      assets: e.assets,
      clips: e.clips,
      folders: e.assetFolders,
      supportsMultiClip: caps.supportsMultiClipProjects,
      supportsRevealInFileManager: caps.supportsRevealInFileManager,
      fileManagerLabel: caps.fileManagerLabel,
      onAddAtPlayhead: (asset) =>
          e.addClipFromAsset(asset, startMs: e.position),
      onAppendToEnd: (asset) => e.addClipFromAsset(asset, append: true),
      onRenameAsset: e.renameAsset,
      onDeleteAsset: e.deleteAsset,
      onCreateFolder: (name, parentId) {
        e.createAssetFolder(name, parentId: parentId);
      },
      onRenameFolder: (folderId, name) {
        e.renameAssetFolder(folderId, name);
      },
      onDeleteFolder: (folderId, onNonEmpty) async {
        await e.deleteAssetFolder(folderId, onNonEmpty: onNonEmpty);
      },
      onMoveAssetToFolder: (assetId, folderId) {
        e.moveAssetToFolder(assetId, folderId);
      },
      onUpdateScriptAsset: (assetId, scriptText) {
        if (e.updateScriptAsset(assetId, scriptText)) return null;
        return e.error ?? 'Could not save the script.';
      },
      onUpdateAsset: (assetId, {label, prompt, scriptBeatRef, transcriptRef}) {
        e.updateAssetMetadata(
          assetId,
          label: label,
          prompt: prompt,
          scriptBeatRef: scriptBeatRef,
          transcriptRef: transcriptRef,
        );
      },
      onCopyAiPrompt: (asset) => _openCopyAiPrompt(
        forceType: ClipPromptSelectionType.asset,
        asset: asset,
      ),
      onCreateAiSlot: _createAiSlot,
      onRecordScreen: _recordInProject,
      onRecordCamera: () => _recordInProject(CaptureMode.cameraOnly),
      onImportMedia: () async {
        await e.importMediaAssets();
      },
      onCreateVoice: caps.supportsVoiceClips ? _createVoice : null,
      onRevealAsset: e.revealAsset,
    );
  }

  bool get _screenLayerDisabled =>
      isCameraOnlyProject(e.project) && e.visualClips.isEmpty;

  String get _effectiveSelectedLayer {
    if (e.selected == 'screen' || e.selected == 'camera') return e.selected;
    if (e.selected == 'clip' && e.selectedClip != null) {
      final role = e.selectedClip!['sourceRole'];
      if (role != 'audio') return role == 'camera' ? 'camera' : 'screen';
    }
    return e.selected;
  }

  void _applyPreset(String name, Json preset) =>
      choosePreset(context, e, name, preset);

  void arrow(int dx, int dy) {
    final layer = _effectiveSelectedLayer;
    if (layer != 'screen' && layer != 'camera') {
      if (dx != 0) e.step(dx);
      return;
    }
    if (layer == 'screen' && _screenLayerDisabled) return;
    if (HardwareKeyboard.instance.isShiftPressed) {
      dx *= 10;
      dy *= 10;
    }
    e.changeLayout(
      (layout) =>
          moveLayer(layout[layer], layout, dx.toDouble(), dy.toDouble()),
    );
  }

  KeyEventResult keyboard(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent ||
        FocusManager.instance.primaryFocus?.context
                ?.findAncestorWidgetOfExactType<EditableText>() !=
            null) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isMetaPressed) {
      if (key == LogicalKeyboardKey.keyS) {
        save();
      } else if (key == LogicalKeyboardKey.keyE) {
        export();
      } else if (key == LogicalKeyboardKey.keyZ) {
        e.undo(keyboard.isShiftPressed);
      } else if (key == LogicalKeyboardKey.keyB) {
        if (e.isMultiClipProject && e.clips.isNotEmpty) {
          e.splitClipAtPlayhead();
        } else {
          e.cut('split');
        }
      } else {
        return KeyEventResult.ignored;
      }
    } else if (key == LogicalKeyboardKey.keyM) {
      e.markAt(e.position);
    } else if (key == LogicalKeyboardKey.keyV ||
        key == LogicalKeyboardKey.keyC ||
        key == LogicalKeyboardKey.keyH) {
      v.tool = key == LogicalKeyboardKey.keyV
          ? 'Select'
          : key == LogicalKeyboardKey.keyC
          ? 'Razor'
          : 'Pan';
      e.refresh();
    } else if (key == LogicalKeyboardKey.space) {
      e.command(EditorAction.playPause);
    } else if (key == LogicalKeyboardKey.keyI) {
      e.mark(true);
    } else if (key == LogicalKeyboardKey.keyO) {
      e.mark(false);
    } else if (key == LogicalKeyboardKey.delete ||
        key == LogicalKeyboardKey.backspace) {
      if (e.selectedClipIds.isNotEmpty) {
        e.removeSelectedClips();
      } else {
        e.cut('delete');
      }
    } else if (keyboard.isAltPressed &&
        e.selectedTrack != null &&
        (key == LogicalKeyboardKey.arrowUp ||
            key == LogicalKeyboardKey.arrowDown)) {
      e.moveTrackBy(
        e.selectedTrackId!,
        key == LogicalKeyboardKey.arrowUp ? -1 : 1,
      );
    } else if (key == LogicalKeyboardKey.arrowLeft) {
      arrow(-1, 0);
    } else if (key == LogicalKeyboardKey.arrowRight) {
      arrow(1, 0);
    } else if (key == LogicalKeyboardKey.arrowUp) {
      arrow(0, -1);
    } else if (key == LogicalKeyboardKey.arrowDown) {
      arrow(0, 1);
    } else if (key == LogicalKeyboardKey.escape) {
      if (e.draggingTrack) {
        // The timeline cancels the drag itself.
      } else if (full) {
        fullscreen();
      } else {
        e.clear();
      }
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  Widget properties() {
    final gain = (e.edit['volume'] as num).toDouble();
    return SizedBox(
      width: v.right,
      child: Material(
        color: Theme.of(context).colorScheme.surface,
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          children: [
            PanelBar('Properties', maximize: () => toggle('right')),
            if (e.selected == 'group' && e.selectedGroup != null)
              GroupInspector(
                editor: e,
                group: e.selectedGroup!,
                onBack: () => e.clearClipSelection(),
                onCopyAiPrompt: () => _openCopyAiPrompt(),
              )
            else if (e.selected == 'clip' && e.selectedClip != null)
              ClipInspector(
                editor: e,
                clip: e.selectedClip!,
                onBack: () => e.clearClipSelection(),
                onCopyAiPrompt: () => _openCopyAiPrompt(),
              )
            else if (e.project['flattened'])
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Text(
                  'Flattened video · Screen and camera are combined. You can cut, adjust audio and export.',
                ),
              )
            else if (e.selected == 'visualClip' && e.selectedVisualClip != null)
              VisualClipInspector(
                clip: e.selectedVisualClip!,
                timeline: e.timeline,
                history: e.history,
                onBack: () => e.select('layout'),
                onUpdate: (mutate) =>
                    e.updateVisualClip(e.selectedVisualClipId!, mutate),
                onRemove: () => e.removeVisualClip(e.selectedVisualClipId!),
              )
            else
              LayoutControls(
                layout: e.effectivePreviewLayout,
                change: e.changeLayout,
                applyPreset: _applyPreset,
                current: e.currentPreset(),
                history: e.history,
                selected: e.selected,
                select: e.select,
                screenLayerDisabled: _screenLayerDisabled,
              ),
            const Divider(height: 24),
            if (e.project['channels'] > 0) ...[
              Row(
                children: [
                  const Text('Audio'),
                  const Spacer(),
                  Text('${(gain * 100).round()}%'),
                  tool(
                    'Reset audio',
                    Icons.restore,
                    () => e.change((v) {
                      v['volume'] = 1.0;
                      v['muted'] = false;
                    }),
                  ),
                ],
              ),
              Row(
                children: [
                  tool(
                    'Mute audio in project',
                    e.edit['muted'] ? Icons.volume_off : Icons.volume_up,
                    () => e.change((v) => v['muted'] = !v['muted']),
                  ),
                  Expanded(
                    child: Slider(
                      value: gain,
                      onChangeStart: (_) => e.history.begin(),
                      onChangeEnd: (_) => e.history.end(),
                      onChanged: (value) =>
                          e.change((v) => v['volume'] = value),
                    ),
                  ),
                ],
              ),
            ] else
              const Text('Source has no audio'),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: leaving,
    child: Focus(
      autofocus: true,
      onKeyEvent: keyboard,
      child: ListenableBuilder(
        listenable: e,
        builder: (context, _) {
          final flat = e.project['flattened'] as bool;
          final size = MediaQuery.sizeOf(context);
          final metrics = ResponsiveMetrics.of(context);
          final isCompact = metrics.size.width < 820;
          final failure = e.saveError ?? e.error;

          void showMobileSheet(String title, WidgetBuilder builder) {
            showModalBottomSheet<void>(
              context: context,
              isScrollControlled: true,
              backgroundColor: Theme.of(context).colorScheme.surface,
              builder: (ctx) => SafeArea(
                child: SizedBox(
                  height: size.height * 0.65,
                  child: Column(
                    children: [
                      PanelBar(
                        title,
                        actions: [
                          tool('Close', Icons.close, () => Navigator.pop(ctx)),
                        ],
                      ),
                      Expanded(
                        child: ListenableBuilder(
                          listenable: e,
                          builder: (sheetCtx, _) => builder(sheetCtx),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }

          if (isCompact) {
            return Scaffold(
              body: SafeArea(
                child: Column(
                  children: [
                    // Modern mobile top bar
                    Container(
                      color: Theme.of(context).colorScheme.surface,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 6,
                      ),
                      child: Row(
                        children: [
                          IconButton(
                            tooltip: 'Back',
                            onPressed: leaving ? null : close,
                            icon: const Icon(Icons.arrow_back_rounded),
                          ),
                          Expanded(
                            child: TextButton(
                              onPressed: rename,
                              child: Text(
                                e.project['name'],
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 15,
                                ),
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Undo',
                            onPressed: e.history.undoStack.isEmpty
                                ? null
                                : () => e.undo(false),
                            icon: const Icon(Icons.undo_rounded, size: 20),
                          ),
                          IconButton(
                            tooltip: 'Redo',
                            onPressed: e.history.redoStack.isEmpty
                                ? null
                                : () => e.undo(true),
                            icon: const Icon(Icons.redo_rounded, size: 20),
                          ),
                          const SizedBox(width: 4),
                          Container(
                            decoration: const BoxDecoration(
                              color: accent,
                              borderRadius: pillRadius,
                            ),
                            child: Material(
                              color: Colors.transparent,
                              child: InkWell(
                                borderRadius: pillRadius,
                                onTap: e.blocked ? null : export,
                                child: const Padding(
                                  padding: EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 8,
                                  ),
                                  child: Text(
                                    'Export',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (failure != null)
                      Container(
                        color: Theme.of(context).colorScheme.surfaceContainer,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 4,
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                failure,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: Theme.of(context).colorScheme
                                      .legible(warn),
                                  fontSize: 11,
                                ),
                              ),
                            ),
                            tool(
                              'Dismiss',
                              Icons.close_rounded,
                              () => setState(() => e.error = null),
                            ),
                          ],
                        ),
                      ),
                    // Rounded upper preview stage
                    Expanded(
                      flex: 5,
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          full ? 0 : 10,
                          full ? 0 : 10,
                          full ? 0 : 10,
                          full ? 0 : 6,
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(full ? 0 : 16),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(
                                full ? 0 : 16,
                              ),
                              border: full
                                  ? null
                                  : Border.all(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .outlineVariant,
                                    ),
                            ),
                            child: Monitor(
                              v,
                              LayerCanvas(
                                layout: e.canvasBoxes,
                                trackFrames: full
                                    ? const []
                                    : e.emptyTrackFrames,
                                selected: full
                                    ? 'layout'
                                    : _effectiveSelectedLayer,
                                editable: !flat && !full && !e.blocked,
                                screenEditable: !_screenLayerDisabled,
                                snap: v.snap,
                                safe: v.safe && !full,
                                select: (k) {
                                  v.track = k;
                                  e.select(k);
                                },
                                begin: e.history.begin,
                                end: () {
                                  e.history.end();
                                  e.refresh();
                                },
                                change: e.changeLayout,
                                child: _previewSurface(),
                              ),
                              e.refresh,
                              full: full,
                            ),
                          ),
                        ),
                      ),
                    ),
                    // Modern transport capsule
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.surface,
                          borderRadius: pillRadius,
                          border: Border.all(
                            color: Theme.of(context).colorScheme.outlineVariant,
                          ),
                        ),
                        child: Row(
                          children: [
                            IconButton(
                              tooltip: 'Back 5s',
                              onPressed: () => e.seek(e.position - 5000),
                              icon: const Icon(
                                Icons.replay_5_rounded,
                                size: 20,
                              ),
                            ),
                            Container(
                              width: 38,
                              height: 38,
                              decoration: const BoxDecoration(
                                color: accent,
                                shape: BoxShape.circle,
                              ),
                              child: IconButton(
                                tooltip: 'Play/Pause',
                                padding: EdgeInsets.zero,
                                onPressed: () =>
                                    e.command(EditorAction.playPause),
                                icon: Icon(
                                  e.playing
                                      ? Icons.pause_rounded
                                      : Icons.play_arrow_rounded,
                                  color: Colors.white,
                                  size: 22,
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: 'Forward 5s',
                              onPressed: () => e.seek(e.position + 5000),
                              icon: const Icon(
                                Icons.forward_5_rounded,
                                size: 20,
                              ),
                            ),
                            Expanded(
                              child: ValueListenableBuilder(
                                valueListenable: e.playhead,
                                builder: (_, ms, _) => Text(
                                  '${timestamp(ms)}  /  ${timestamp(e.duration)}',
                                  textAlign: TextAlign.center,
                                  style: timeStyle,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: 'Fullscreen',
                              onPressed: fullscreen,
                              icon: Icon(
                                full
                                    ? Icons.fullscreen_exit_rounded
                                    : Icons.fullscreen_rounded,
                                size: 20,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    // Scrollable timeline card
                    if (!full)
                      Expanded(
                        flex: 3,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(10, 4, 10, 6),
                          child: TimelineView(
                            e,
                            onCopyAiPrompt: _openCopyAiPrompt,
                            presets: _workspaceState.presets,
                          ),
                        ),
                      ),
                    // Elevated modern bottom editing dock
                    if (!full)
                      Container(
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.surface,
                          border: Border(
                            top: BorderSide(
                              color: Theme.of(context)
                                  .colorScheme
                                  .outlineVariant,
                            ),
                          ),
                        ),
                        height: 76,
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 6,
                          ),
                          children: [
                            for (final item
                                in <(String, IconData, VoidCallback)>[
                                  (
                                    'Assets',
                                    Icons.video_library_outlined,
                                    () => showMobileSheet(
                                      'Assets',
                                      (_) => _buildAssetsPanel(),
                                    ),
                                  ),
                                  (
                                    'Layout',
                                    Icons.dashboard_rounded,
                                    () {
                                      e.select('layout');
                                      showMobileSheet(
                                        'Layout & Canvas',
                                        (_) => SingleChildScrollView(
                                          padding: const EdgeInsets.all(14),
                                          child: LayoutControls(
                                            layout: e.effectivePreviewLayout,
                                            change: e.changeLayout,
                                            applyPreset: _applyPreset,
                                            current: e.currentPreset(),
                                            history: e.history,
                                            selected: e.selected,
                                            select: e.select,
                                            screenLayerDisabled:
                                                _screenLayerDisabled,
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                                  if (!flat)
                                    (
                                      'Camera',
                                      Icons.videocam_rounded,
                                      () {
                                        e.select('camera');
                                        showMobileSheet(
                                          'Camera Layer',
                                          (_) => SingleChildScrollView(
                                            padding: const EdgeInsets.all(14),
                                            child: LayoutControls(
                                              layout: e.effectivePreviewLayout,
                                              change: e.changeLayout,
                                              applyPreset: _applyPreset,
                                              current: e.currentPreset(),
                                              history: e.history,
                                              selected: e.selected,
                                              select: e.select,
                                              screenLayerDisabled:
                                                  _screenLayerDisabled,
                                            ),
                                          ),
                                        );
                                      },
                                    ),
                                  if (!flat)
                                    (
                                      'Screen',
                                      Icons.desktop_windows_rounded,
                                      () {
                                        e.select('screen');
                                        showMobileSheet(
                                          'Screen Layer',
                                          (_) => SingleChildScrollView(
                                            padding: const EdgeInsets.all(14),
                                            child: LayoutControls(
                                              layout: e.effectivePreviewLayout,
                                              change: e.changeLayout,
                                              applyPreset: _applyPreset,
                                              current: e.currentPreset(),
                                              history: e.history,
                                              selected: e.selected,
                                              select: e.select,
                                              screenLayerDisabled:
                                                  _screenLayerDisabled,
                                            ),
                                          ),
                                        );
                                      },
                                    ),
                                  (
                                    'Audio',
                                    Icons.volume_up_rounded,
                                    () => showMobileSheet(
                                      'Audio',
                                      (_) => ListView(
                                        padding: const EdgeInsets.all(16),
                                        children: [
                                          SwitchListTile(
                                            title: const Text(
                                              'Mute project audio',
                                            ),
                                            value: e.edit['muted'] == true,
                                            onChanged: (val) => e.change(
                                              (s) => s['muted'] = val,
                                            ),
                                          ),
                                          Slider(
                                            value: (e.edit['volume'] as num)
                                                .toDouble(),
                                            onChanged: (val) => e.change(
                                              (s) => s['volume'] = val,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                  (
                                    'Silence',
                                    Icons.graphic_eq_rounded,
                                    () => showMobileSheet(
                                      'Remove Silence',
                                      (_) => SilencePanel(e),
                                    ),
                                  ),
                                  (
                                    'MCP',
                                    Icons.hub_rounded,
                                    () => showMobileSheet(
                                      'MCP Integration',
                                      (_) => const SingleChildScrollView(
                                        padding: EdgeInsets.all(12),
                                        child: McpSettings(),
                                      ),
                                    ),
                                  ),
                                ])
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 4,
                                ),
                                child: Material(
                                  color: Theme.of(context)
                                      .colorScheme
                                      .surfaceContainer,
                                  borderRadius: radius,
                                  child: InkWell(
                                    borderRadius: radius,
                                    onTap: item.$3,
                                    child: Container(
                                      width: 62,
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 4,
                                      ),
                                      decoration: BoxDecoration(
                                        borderRadius: radius,
                                        border: Border.all(
                                          color: Theme.of(context)
                                              .colorScheme
                                              .outlineVariant,
                                        ),
                                      ),
                                      child: Column(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        children: [
                                          Icon(
                                            item.$2,
                                            size: 19,
                                            color: accent,
                                          ),
                                          const SizedBox(height: 3),
                                          Text(
                                            item.$1,
                                            style: const TextStyle(
                                              fontSize: 10,
                                              fontWeight: FontWeight.w500,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            );
          }

          final right =
              !full &&
              (v.properties || e.showSilence) &&
              v.maximized != 'timeline' &&
              v.maximized != 'left';
          final effectiveRightWidth = right
              ? (e.showSilence ? 312.0 : v.right)
              : 0.0;
          final maxLeft = _maxLeftWidth(
            size.width,
            hasRight: right,
            rightWidth: effectiveRightWidth,
          );
          final minWorkspaceForLeft =
              Workbench.minLeft +
              _kLeftHandleWidth +
              _kToolRailWidth +
              _kMinProgramWidth +
              (right ? effectiveRightWidth + _kRightHandleWidth : 0);
          final left =
              !full &&
              ((v.browser &&
                      v.maximized.isEmpty &&
                      size.width >= minWorkspaceForLeft) ||
                  v.maximized == 'left');
          final leftWidth = v.maximized == 'left'
              ? size.width
              : v.left.clamp(Workbench.minLeft, maxLeft).toDouble();
          return Scaffold(
            body: Column(
              children: [
                if (!full)
                  Container(
                    color: Theme.of(context).colorScheme.surface,
                    padding: EdgeInsets.symmetric(
                      horizontal: size.width < 1040 ? 10 : 14,
                      vertical: 8,
                    ),
                    child: Row(
                      children: [
                        tool(
                          'Back to library',
                          Icons.arrow_back_rounded,
                          leaving ? null : close,
                        ),
                        const SizedBox(width: 4),
                        const BrandMark(size: 24),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Row(
                            children: [
                              Flexible(
                                child: TextButton(
                                  style: TextButton.styleFrom(
                                    minimumSize: const Size(0, 32),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 6,
                                    ),
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                  ),
                                  onPressed: rename,
                                  child: Text(
                                    e.project['name'],
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ),
                              TextButton(
                                style: TextButton.styleFrom(
                                  minimumSize: const Size(0, 32),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 6,
                                  ),
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                                onPressed: save,
                                child: Text(
                                  e.saveLabel,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        _buildMcpAiPill(),
                        _topBarDivider(),
                        if (size.width < 1380)
                          tool('Remove Silence', Icons.graphic_eq, () {
                            v.properties = true;
                            e.showSilence = true;
                            e.refresh();
                          })
                        else
                          TextButton.icon(
                            icon: const Icon(Icons.graphic_eq),
                            label: const Text('Remove Silence'),
                            onPressed: () => setState(() {
                              v.properties = true;
                              e.showSilence = true;
                            }),
                          ),
                        tool(
                          'Undo (⌘Z)',
                          Icons.undo,
                          e.history.undoStack.isEmpty
                              ? null
                              : () => e.undo(false),
                        ),
                        tool(
                          'Redo (⇧⌘Z)',
                          Icons.redo,
                          e.history.redoStack.isEmpty
                              ? null
                              : () => e.undo(true),
                        ),
                        if (ref
                            .read(platformBundleProvider)
                            .capabilities
                            .supportsRevealInFileManager)
                          tool(
                            ref
                                .read(platformBundleProvider)
                                .capabilities
                                .fileManagerLabel,
                            Icons.folder_open,
                            () => e.command(EditorAction.reveal),
                          ),
                        tool(
                          right ? 'Hide inspector' : 'Show inspector',
                          Icons.tune,
                          () {
                            if (right) {
                              v.properties = false;
                              e.showSilence = false;
                            } else {
                              v.properties = true;
                              v.maximized = '';
                            }
                            persist();
                            e.refresh();
                          },
                          color: right ? accent : null,
                        ),
                        _topBarDivider(),
                        FilledButton.icon(
                          onPressed: e.blocked ? null : export,
                          icon: const Icon(Icons.ios_share, size: 16),
                          label: const Text('Export'),
                        ),
                        _topBarDivider(),
                        tool('Settings', Icons.settings_outlined, openSettings),
                      ],
                    ),
                  ),
                if (e.previewEdit != null && !full)
                  ColoredBox(
                    color: Theme.of(context).colorScheme.surface,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Text(
                          "Proposal preview · Original timeline unchanged",
                          style: TextStyle(color: accent),
                        ),
                        TextButton(
                          onPressed: e.transition
                              ? null
                              : () async {
                                  try {
                                    await e.preview(null);
                                  } catch (error) {
                                    if (context.mounted) {
                                      message(context, error);
                                    }
                                  }
                                },
                          child: const Text('Restore original'),
                        ),
                      ],
                    ),
                  ),
                if (failure != null)
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          failure,
                          maxLines: 2,
                          style: const TextStyle(color: Colors.orangeAccent),
                        ),
                      ),
                      tool(
                        'Dismiss',
                        Icons.close,
                        () => setState(() => e.error = null),
                      ),
                    ],
                  ),
                if (full || v.maximized != 'timeline')
                  Expanded(
                    child: Row(
                      children: [
                        if (left) ...[
                          SizedBox(
                            width: leftWidth,
                            child: GestureDetector(
                              onDoubleTap: () => toggle('left'),
                              child: SourceBrowser(
                                e,
                                leaveFor,
                                assetsPanel: _buildAssetsPanel(),
                                initialTab: e.isMultiClipProject ? 0 : 1,
                                onYouTube: supportsYouTube
                                    ? uploadToYouTube
                                    : null,
                                onYouTubeThumbnail: supportsYouTube
                                    ? sendYouTubeThumbnail
                                    : null,
                                youTubeCard: supportsYouTube
                                    ? (upload) =>
                                          YouTubeLinkCard(e.id, upload: upload)
                                    : null,
                                onInstagram: supportsInstagram
                                    ? publishToInstagram
                                    : null,
                                instagramCard: supportsInstagram
                                    ? (publish) =>
                                          InstagramCard(e.id, publish: publish)
                                    : null,
                                onLinkedIn: supportsLinkedIn
                                    ? postToLinkedIn
                                    : null,
                                linkedInCard: supportsLinkedIn
                                    ? (publish) =>
                                          LinkedInCard(e.id, publish: publish)
                                    : null,
                              ),
                            ),
                          ),
                          if (v.maximized != 'left')
                            _ResizeHandle(
                              key: _leftHandleKey,
                              thickness: _kLeftHandleWidth,
                              onDragUpdate: (dx) {
                                final current = v.left
                                    .clamp(Workbench.minLeft, maxLeft)
                                    .toDouble();
                                v.left = (current + dx).clamp(
                                  Workbench.minLeft,
                                  maxLeft,
                                );
                                e.refresh();
                              },
                              onDragEnd: persist,
                              onDoubleTap: () {
                                final expanded = math.min(
                                  maxLeft,
                                  math.max(
                                    Workbench.defaultLeft + 160,
                                    size.width * 0.55,
                                  ),
                                );
                                v.left =
                                    (leftWidth - Workbench.defaultLeft).abs() <
                                        24
                                    ? expanded
                                    : Workbench.defaultLeft;
                                persist();
                                e.refresh();
                              },
                            ),
                        ],
                        if (full || v.maximized.isEmpty)
                          Expanded(
                            child: Column(
                              children: [
                                Expanded(
                                  child: DragTarget<String>(
                                    onAcceptWithDetails: (item) {
                                      if (!flat &&
                                          _workspaceState.presets.containsKey(
                                            item.data,
                                          )) {
                                        _applyPreset(
                                          item.data,
                                          _workspaceState.presets[item.data]!,
                                        );
                                      }
                                    },
                                    builder: (_, _, _) => Monitor(
                                      v,
                                      LayerCanvas(
                                        layout: e.canvasBoxes,
                                        trackFrames: full
                                            ? const []
                                            : e.emptyTrackFrames,
                                        selected: full
                                            ? 'layout'
                                            : _effectiveSelectedLayer,
                                        editable: !flat && !full && !e.blocked,
                                        screenEditable: !_screenLayerDisabled,
                                        snap: v.snap,
                                        safe: v.safe && !full,
                                        select: (k) {
                                          v.track = k;
                                          e.select(k);
                                        },
                                        begin: e.history.begin,
                                        end: () {
                                          e.history.end();
                                          e.refresh();
                                        },
                                        change: e.changeLayout,
                                        child: _previewSurface(),
                                      ),
                                      e.refresh,
                                      full: full,
                                      timelineVisible: v.timeline,
                                      onToggleTimeline: () {
                                        v.timeline = !v.timeline;
                                        v.maximized = '';
                                        persist();
                                        e.refresh();
                                      },
                                      onShowBrowser: !left
                                          ? () {
                                              v.browser = true;
                                              v.maximized = '';
                                              persist();
                                              e.refresh();
                                            }
                                          : null,
                                    ),
                                  ),
                                ),
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      SizedBox(
                                        width: 64,
                                        child: choices<int>(v.quality, {
                                          for (final n in [360, 540, 720, 1080])
                                            n: '${n}p',
                                        }, e.quality),
                                      ),
                                      tool(
                                        'Back 5 seconds',
                                        Icons.replay_5,
                                        () => e.seek(e.position - 5000),
                                      ),
                                      tool(
                                        'Play or pause',
                                        e.playing
                                            ? Icons.pause
                                            : Icons.play_arrow,
                                        () => e.command(EditorAction.playPause),
                                      ),
                                      tool(
                                        'Forward 5 seconds',
                                        Icons.forward_5,
                                        () => e.seek(e.position + 5000),
                                      ),
                                      ValueListenableBuilder(
                                        valueListenable: e.playhead,
                                        builder: (_, ms, _) => Text(
                                          '${timestamp(ms, precise: true)}  /  ${timestamp(e.duration, precise: true)}',
                                          style: timeStyle,
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      SizedBox(
                                        width: 72,
                                        child: choices<double>(
                                          e.speed,
                                          {
                                            for (final n in [
                                              .5,
                                              1.0,
                                              1.25,
                                              1.5,
                                              2.0,
                                            ])
                                              n: '$n×',
                                          },
                                          (v) {
                                            setState(() => e.speed = v);
                                            e.command(EditorAction.rate, v);
                                          },
                                        ),
                                      ),
                                      tool(
                                        'Mute preview',
                                        e.muted
                                            ? Icons.volume_off
                                            : Icons.volume_up,
                                        () {
                                          setState(() => e.muted = !e.muted);
                                          e.command(
                                            EditorAction.mute,
                                            e.muted ? 1 : 0,
                                          );
                                        },
                                      ),
                                      tool(
                                        'Fullscreen preview',
                                        full
                                            ? Icons.fullscreen_exit
                                            : Icons.fullscreen,
                                        fullscreen,
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        if (right) ...[
                          if (v.maximized.isEmpty)
                            _ResizeHandle(
                              key: const ValueKey('inspector-split-handle'),
                              thickness: _kRightHandleWidth,
                              onDragUpdate: (dx) {
                                final maxRight = (size.width * 0.48)
                                    .clamp(
                                      Workbench.minRight,
                                      Workbench.maxRight,
                                    )
                                    .toDouble();
                                final current =
                                    (e.showSilence ? 312.0 : v.right)
                                        .clamp(Workbench.minRight, maxRight)
                                        .toDouble();
                                e.showSilence = false;
                                v.right = (current - dx).clamp(
                                  Workbench.minRight,
                                  maxRight,
                                );
                                e.refresh();
                              },
                              onDragEnd: persist,
                              onDoubleTap: () {
                                final maxRight = (size.width * 0.48)
                                    .clamp(
                                      Workbench.minRight,
                                      Workbench.maxRight,
                                    )
                                    .toDouble();
                                final expanded = (maxRight < 420
                                    ? maxRight
                                    : 420.0);
                                e.showSilence = false;
                                v.right =
                                    (v.right - Workbench.defaultRight).abs() <
                                        24
                                    ? expanded
                                    : Workbench.defaultRight;
                                persist();
                                e.refresh();
                              },
                            ),
                          SizedBox(
                            width: v.maximized == 'right'
                                ? size.width
                                : e.showSilence
                                ? 312
                                : v.right.clamp(
                                    Workbench.minRight,
                                    (size.width * 0.48)
                                        .clamp(
                                          Workbench.minRight,
                                          Workbench.maxRight,
                                        )
                                        .toDouble(),
                                  ),
                            child: e.showSilence
                                ? SilencePanel(e)
                                : properties(),
                          ),
                        ] else if (!full && v.maximized.isEmpty)
                          Tooltip(
                            message: 'Open inspector',
                            child: InkWell(
                              onTap: () {
                                v.properties = true;
                                v.maximized = '';
                                persist();
                                e.refresh();
                              },
                              child: Container(
                                width: 20,
                                color: Theme.of(context).colorScheme.surface,
                                alignment: Alignment.center,
                                child: Icon(
                                  Icons.chevron_left_rounded,
                                  size: 16,
                                  color: Theme.of(context)
                                      .colorScheme
                                      .onSurfaceVariant,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                if (!full &&
                    v.timeline &&
                    (v.maximized.isEmpty || v.maximized == 'timeline')) ...[
                  _ResizeHandle(
                    key: const ValueKey('timeline-split-handle'),
                    thickness: 12,
                    vertical: true,
                    onDragUpdate: (dy) {
                      final maxH = (size.height * .52).clamp(168.0, 900.0);
                      v.height = (v.height - dy).clamp(168.0, maxH);
                      e.refresh();
                    },
                    onDragEnd: persist,
                    onDoubleTap: () {
                      final maxH = (size.height * .52).clamp(168.0, 900.0);
                      final expanded = (size.height * .50).clamp(260.0, maxH);
                      v.height = (v.height - Workbench.defaultHeight).abs() < 24
                          ? expanded
                          : math.min(Workbench.defaultHeight, maxH);
                      persist();
                      e.refresh();
                    },
                  ),
                  if (v.maximized == 'timeline')
                    Expanded(
                      child: TimelineView(
                        e,
                        onCopyAiPrompt: _openCopyAiPrompt,
                        presets: _workspaceState.presets,
                      ),
                    )
                  else
                    SizedBox(
                      height: v.height.clamp(168, size.height * .52),
                      child: TimelineView(
                        e,
                        onCopyAiPrompt: _openCopyAiPrompt,
                        presets: _workspaceState.presets,
                      ),
                    ),
                ],
                if (!full)
                  Container(
                    height: 24,
                    color: Theme.of(context).colorScheme.surfaceContainer,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Row(
                      children: [
                        Icon(
                          Icons.circle,
                          size: 7,
                          color: e.saveError == null
                              ? Theme.of(context).colorScheme.legible(success)
                              : Theme.of(context).colorScheme.legible(warn),
                        ),
                        Expanded(
                          child: Text(
                            '  ${e.saveLabel}    ·    ${v.quality}p preview    ·    ${(e.project["fps"] as num).toStringAsFixed(2)} fps source    ·    ${v.tool}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (e.externalBusy)
                          Text('Export ${(e.progress * 100).round()}%   '),
                        if (e.operation?.state == 'running')
                          const Text('Analyzing audio    '),
                        Consumer(
                          builder: (_, ref, _) {
                            // The whole state: clients come and go without a
                            // change of their own, so count them at every one.
                            final running = ref.watch(mcpProvider).running;
                            return Text(
                              running
                                  ? 'MCP  ●  ${integration.server.clients.length} clients'
                                  : 'MCP  off',
                              style: TextStyle(
                                color: running
                                    ? Theme.of(context).colorScheme
                                          .legible(success)
                                    : Theme.of(context)
                                          .colorScheme
                                          .onSurfaceVariant,
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    ),
  );
}

class _ResizeHandle extends StatefulWidget {
  const _ResizeHandle({
    super.key,
    required this.thickness,
    required this.onDragUpdate,
    required this.onDragEnd,
    required this.onDoubleTap,
    this.vertical = false,
  });

  final double thickness;
  final ValueChanged<double> onDragUpdate;
  final VoidCallback onDragEnd;
  final VoidCallback onDoubleTap;
  final bool vertical;

  @override
  State<_ResizeHandle> createState() => _ResizeHandleState();
}

class _ResizeHandleState extends State<_ResizeHandle> {
  bool _hovered = false;
  bool _dragging = false;

  @override
  Widget build(BuildContext context) {
    final active = _hovered || _dragging;
    final v = widget.vertical;
    return MouseRegion(
      cursor: v
          ? SystemMouseCursors.resizeUpDown
          : SystemMouseCursors.resizeLeftRight,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragStart: v
            ? null
            : (_) => setState(() => _dragging = true),
        onHorizontalDragUpdate: v
            ? null
            : (details) => widget.onDragUpdate(details.delta.dx),
        onHorizontalDragEnd: v
            ? null
            : (_) {
                setState(() => _dragging = false);
                widget.onDragEnd();
              },
        onHorizontalDragCancel: v
            ? null
            : () {
                setState(() => _dragging = false);
                widget.onDragEnd();
              },
        onVerticalDragStart: v ? (_) => setState(() => _dragging = true) : null,
        onVerticalDragUpdate: v
            ? (details) => widget.onDragUpdate(details.delta.dy)
            : null,
        onVerticalDragEnd: v
            ? (_) {
                setState(() => _dragging = false);
                widget.onDragEnd();
              }
            : null,
        onVerticalDragCancel: v
            ? () {
                setState(() => _dragging = false);
                widget.onDragEnd();
              }
            : null,
        onDoubleTap: widget.onDoubleTap,
        child: SizedBox(
          width: v ? double.infinity : widget.thickness,
          height: v ? widget.thickness : null,
          child: ColoredBox(
            color: Theme.of(context).colorScheme.surfaceContainerLowest,
            child: LayoutBuilder(
              builder: (_, constraints) {
                final maxSpan = v
                    ? constraints.maxWidth
                    : constraints.maxHeight;
                final barLength = active
                    ? (maxSpan.isFinite ? maxSpan : 48.0)
                    : 48.0;
                return Center(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 120),
                    width: v ? barLength : (active ? 2 : 1.5),
                    height: v ? (active ? 2 : 1.5) : barLength,
                    decoration: BoxDecoration(
                      color: active
                          ? accent
                          : Theme.of(context).colorScheme.outlineVariant,
                      borderRadius: active ? BorderRadius.zero : pillRadius,
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
