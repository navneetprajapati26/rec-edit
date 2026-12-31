part of 'editor_controller.dart';

class Workbench {
  static const double defaultLeft = 204;
  static const double minLeft = 160;
  static const double maxLeft = 1600;
  static const double defaultRight = 280;
  static const double minRight = 240;
  static const double maxRight = 620;

  /// Shows three tracks of the default height without scrolling.
  static const double defaultHeight = 290;

  double left = defaultLeft,
      right = defaultRight,
      height = defaultHeight,
      zoom = 0;
  bool browser = true,
      properties = true,
      timeline = true,
      safe = false,
      snap = true;
  String workspace = 'Editing',
      tool = 'Select',
      track = 'screen',
      maximized = '';
  int quality = 720;
  final locks = <String>{};
  void restore(Json? value) {
    if (value == null) return;
    left = (value['left'] as num).toDouble().clamp(minLeft, maxLeft);
    right = (value['right'] as num).toDouble().clamp(minRight, maxRight);
    height = (value['height'] as num).toDouble().clamp(168, 480);
    browser = value['browser'];
    properties = value['properties'];
    timeline = value['timeline'];
    workspace = value['workspace'];
  }

  Json get json => {
    'left': left,
    'right': right,
    'height': height,
    'browser': browser,
    'properties': properties,
    'timeline': timeline,
    'workspace': workspace,
  };
  void switchTo(String value) {
    workspace = value;
    maximized = '';
    browser = value == 'Editing';
    properties = true;
    timeline = value != 'Layout';
    height = defaultHeight;
  }
}

extension WorkbenchEditing on EditorController {
  void markAt(int time) {
    if (blocked || time >= duration) return;
    change(
      (state) => runEdit(
        state,
        {'action': 'add_marker', 'timestampMs': time},
        (project['duration'] as int?) ?? 0,
        {},
      ),
    );
  }

  Future<void> quality(int height) async {
    if (![360, 540, 720, 1080].contains(height)) {
      throw const FormatException('Choose 360, 540, 720 or 1080');
    }
    await api.previewQuality(height);
    view.quality = height;
    refresh();
  }

  Future<void> commitDraft(Json next, int base) async {
    if (blocked || revision != base || history.grouping) {
      throw const FormatException('Editor changed');
    }
    transition = true;
    refresh();
    try {
      await flush();
      if (_closed || base != revision) {
        throw const FormatException('Stale revision');
      }
      final version = revision + 1;
      await api.updateEdit(id, jsonEncode(next), version);
      try {
        await api.saveProject();
      } catch (_) {
        await api.updateEdit(id, jsonEncode(edit), version + 1);
        revision = _submitted = version + 1;
        await api.saveProject();
        rethrow;
      }
      history.change((v) {
        v.clear();
        v.addAll(clone(next));
      });
      _syncProjectFromEdit();
      _pruneClipSelection();
      revision = _submitted = saved = version;
      proposal = null;
      if (operation?.active != true) operation = null;
      drafts.clear();
      markIn = markOut = null;
      position = position.clamp(0, duration);
      token++;
    } finally {
      transition = false;
      refresh();
    }
  }

  Json exportEstimate(Json config) {
    final int h = config['height'];
    final factor = h / min(layout['width'] as num, layout['height'] as num);
    final int ms = config['selected'] == true
        ? (markOut ?? duration) - (markIn ?? 0)
        : duration;
    return {
      ...config,
      'durationMs': ms,
      'widthPx': (layout['width'] * factor / 2).round() * 2,
      'heightPx': (layout['height'] * factor / 2).round() * 2,
      'estimatedBytes':
          ((config['mbps'] + (config['omitAudio'] == true ? 0 : .192)) *
                  ms *
                  125)
              .round(),
    };
  }

  Future<String?> render(Json config) async {
    await flush();
    final from = markIn ?? 0, to = markOut ?? duration;
    // Clips are selected in timeline time, a plain recording in source time.
    final selection = config['selected'] != true
        ? null
        : isMultiClipProject && clips.isNotEmpty
        ? [
            if (from < to) [from, to],
          ]
        : timeline.slice(from, to);
    if (selection != null && selection.isEmpty) {
      throw const FormatException('Empty selection');
    }
    final result = await api.exportMovie(
      ExportOptions(
        height: config['height'],
        fps: config['fps'],
        hevc: config['codec'] == 'HEVC',
        mbps: config['mbps'],
        rangeJson: selection == null ? null : jsonEncode(selection),
        omitAudio: config['omitAudio'],
        targetLufs: (config['targetLufs'] as num?)?.toDouble(),
        toExportFolder: config['toExportFolder'] == true,
      ),
      config['filename'],
    );
    return result;
  }

  Future<void> exportJob() async {
    externalBusy = true;
    refresh();
    progress = 0;
    final status = exportStatus = {
      'operationId': uniqueId(),
      'state': 'saving',
      'progress': 0.0,
    };
    try {
      final path = await render(exportConfig);
      if (path == null) {
        status['state'] = 'cancelled';
      } else {
        // The polled progress can lag behind the finished file.
        progress = 1;
        status.addAll({
          ...jsonDecode(await api.exportMetadata()) as Json,
          'state': 'completed',
          'progress': 1.0,
        });
      }
    } catch (err) {
      status.addAll({
        'state': 'failed',
        'error': errorText(err, 'Export failed.'),
      });
    } finally {
      externalBusy = false;
      refresh();
    }
  }
}
