part of 'integration.dart';

extension MediaTools on Integration {
  Future<Json> handleMedia(
    EditorController e,
    String name,
    Json args,
    int version,
    int generation,
  ) async {
    final placing = args['placeAtMs'] != null;
    await authorize({if (placing) 2, 22}, name);
    _checkMediaAccess(e, generation);
    return switch (name) {
      'list_import_files' => _listImportFiles(e, args, generation),
      'import_files' => _importFiles(e, args, version, generation),
      'list_voices' => _listVoices(e, args, generation),
      'create_voice_clip' => _createVoiceClip(e, args, version, generation),
      _ => throw const FormatException('Unknown tool'),
    };
  }

  void _checkMediaAccess(EditorController e, int generation) {
    if (generation != epoch || editor != e) {
      invalid('Access changed during operation');
    }
  }

  /// The checks before a tool adds something, and the one question when it also
  /// changes the timeline and the user did not turn automatic changes on.
  Future<void> _prepareMediaChange(
    EditorController e,
    Json args,
    int version,
    int generation,
    String question,
    String details,
  ) async {
    void check() {
      _checkMediaAccess(e, generation);
      if (e.revision != version ||
          args['revision'] != null && args['revision'] != version) {
        invalid('Stale revision');
      }
      if (e.blocked) invalid('Editor busy. Restore the preview first');
    }

    check();
    if (args['placeAtMs'] != null && !access.automatic) {
      await confirm(question, details);
      check();
    }
    await e.flush();
    _checkMediaAccess(e, generation);
  }

  Future<Json> _listImportFiles(
    EditorController e,
    Json args,
    int generation,
  ) async {
    final folder = await _importFolder();
    _checkMediaAccess(e, generation);
    if (folder?.available != true) {
      return {
        'projectId': e.id,
        'available': false,
        'reason': folder == null ? _noImportFolder : 'The import folder is not available. Ask the user to connect its disk, or to choose it again in Settings → MCP integration.',
        'total': 0,
        'files': const <Json>[],
      };
    }
    final List<FolderFile> all;
    try {
      all = await e.api.importFolderFiles();
    } catch (error) {
      throw FormatException(_mediaError(error, 'Could not read the folder.'));
    }
    _checkMediaAccess(e, generation);
    final query = (args['query'] as String?)?.toLowerCase();
    final files = [
      for (final f in all)
        if ((args['kind'] == null || f.kind == args['kind']) &&
            (query == null || f.path.toLowerCase().contains(query)) &&
            _isFolderPath(f.path))
          f,
    ];
    final offset = args['offset'] as int? ?? 0;
    final limit = args['limit'] as int? ?? 50;
    return {
      'projectId': e.id,
      'available': true,
      'folder': folder!.name,
      'total': files.length,
      'files': [
        for (final f in files.skip(offset).take(limit))
          {
            'path': f.path,
            'kind': f.kind,
            'bytes': f.bytes,
            'modifiedMs': f.modifiedMs,
          },
      ],
    };
  }

  Future<MediaFolderInfo?> _importFolder() async =>
      capabilities?.supportsMediaFolders == false
      ? null
      : await workspace.api.mediaFolder(MediaFolder.imports);

  Future<Json> _importFiles(
    EditorController e,
    Json args,
    int version,
    int generation,
  ) async {
    final folder = await _importFolder();
    _checkMediaAccess(e, generation);
    if (folder == null) invalid(_noImportFolder);
    final files = List<Json>.from(args['files'] as List);
    final count = files.length == 1 ? '1 file' : '${files.length} files';
    await _prepareMediaChange(
      e,
      args,
      version,
      generation,
      'Import and place on the timeline?',
      '${e.project['name']}\nImport $count from "${folder.name}" and place the sound on the timeline. Undo is available.',
    );
    final imported = <Json>[], failed = <Json>[];
    var placeAt = args['placeAtMs'] as int?;
    for (final (index, file) in files.indexed) {
      final path = file['path'] as String;
      if (!_isFolderPath(path)) {
        // Not repeated: it can be a path on this Mac.
        failed.add({
          'index': index,
          'reason': 'Use a relative path from list_import_files.',
        });
        continue;
      }
      final Json asset;
      try {
        asset = await e.importFromFolder(
          path,
          label: _normalizeOptionalText((file['label'] as String?)?.trim()),
          origin: args['origin'] as String? ?? 'imported',
        );
      } catch (error) {
        _checkMediaAccess(e, generation);
        failed.add({
          'index': index,
          'path': path,
          'reason': _mediaError(error, 'Could not import this file.'),
        });
        continue;
      }
      _checkMediaAccess(e, generation);
      final item = <String, dynamic>{'path': path};
      if (placeAt != null) {
        if (asset['kind'] == 'audio') {
          final placed = _placeAudio(e, asset, args, placeAt);
          item.addAll(placed);
          if (placed['clip'] case final Json clip) {
            placeAt = clip['timelineEndMs'] as int;
          }
        } else {
          item['note'] =
              'Not placed. Use add_clip_to_timeline with this asset id.';
        }
      }
      item['asset'] = _sanitizeProjectAsset(
        asset,
        usedCount: clipUsedCount(e.clips, asset['id'] as String),
      );
      imported.add(item);
    }
    await e.flush();
    _checkMediaAccess(e, generation);
    return {
      'projectId': e.id,
      'revision': e.revision,
      'imported': imported,
      'failed': failed,
      ...e.persistenceState,
    };
  }

  Future<Json> _listVoices(
    EditorController e,
    Json args,
    int generation,
  ) async {
    final all = capabilities?.supportsVoiceClips == false
        ? const <VoiceInfo>[]
        : await e.api.voices();
    _checkMediaAccess(e, generation);
    String code(String value) => value.toLowerCase().replaceAll('_', '-');
    final prefix = code(args['language'] as String? ?? '');
    final voices = [
      for (final v in all)
        if (code(v.language).startsWith(prefix)) v,
    ];
    return {
      'projectId': e.id,
      'available': all.isNotEmpty,
      if (all.isEmpty)
        'reason': 'No voices here. Voice clips need the RECedit Mac app.'
      else if (voices.isEmpty)
        'reason': 'No installed voice for this language. The user can add one in System Settings → Accessibility.',
      'total': voices.length,
      'voices': [
        for (final v in voices)
          {
            'id': v.id,
            'name': v.name,
            'language': v.language,
            'quality': v.quality,
          },
      ],
    };
  }

  Future<Json> _createVoiceClip(
    EditorController e,
    Json args,
    int version,
    int generation,
  ) async {
    if (capabilities?.supportsVoiceClips == false) {
      invalid('Voice clips need the RECedit Mac app.');
    }
    final text = (args['text'] as String).trim();
    if (text.isEmpty) invalid('text must not be empty');
    await _prepareMediaChange(
      e,
      args,
      version,
      generation,
      'Add a voice clip?',
      '${e.project['name']}\nSpeak "${text.length > 160 ? '${text.substring(0, 160)}…' : text}" and place it on the timeline. Undo is available.',
    );
    final Json asset;
    try {
      asset = await e.createVoice(
        text,
        voiceId: args['voiceId'] as String?,
        language: args['language'] as String?,
        rate: (args['rate'] as num?)?.toDouble(),
        pitch: (args['pitch'] as num?)?.toDouble(),
        label: _normalizeOptionalText((args['label'] as String?)?.trim()),
      );
    } catch (error) {
      throw FormatException(_mediaError(error, 'Could not create the voice.'));
    }
    _checkMediaAccess(e, generation);
    final placeAt = args['placeAtMs'] as int?;
    final placed = placeAt == null
        ? const <String, dynamic>{}
        : _placeAudio(e, asset, {'trackName': 'Voice', ...args}, placeAt);
    await e.flush();
    _checkMediaAccess(e, generation);
    return {
      'projectId': e.id,
      'revision': e.revision,
      'asset': _sanitizeProjectAsset(
        asset,
        usedCount: clipUsedCount(e.clips, asset['id'] as String),
      ),
      ...placed,
      'durationMs': asset['mediaDurationMs'],
      ...e.persistenceState,
    };
  }

  /// The new clip, or why there is none: the asset is already saved, so a
  /// refused placement must not hide it from the client.
  Json _placeAudio(EditorController e, Json asset, Json args, int startMs) {
    try {
      final clip = e.placeAudio(
        asset,
        startMs: startMs,
        volume: (args['volume'] as num?)?.toDouble() ?? 1,
        trackName: _normalizeOptionalText(
          (args['trackName'] as String?)?.trim(),
        ),
      );
      return {'clip': _sanitizeTimelineClip(clip)};
    } catch (error) {
      return {
        'placementError': _mediaError(error, 'Could not place the sound.'),
      };
    }
  }
}

const _noImportFolder =
    'No import folder is approved. Ask the user to choose one in Settings → MCP integration.';

/// Whether [path] can only be inside the approved folder.
bool _isFolderPath(String path) =>
    path.trim().isNotEmpty &&
    !path.startsWith(RegExp(r'[/\\~]')) &&
    !path.contains('\u0000') &&
    !path.split(RegExp(r'[/\\]')).contains('..');

/// The app's own message for a failed step, unless it names a place on this Mac.
String _mediaError(Object error, String fallback) {
  final message = switch (error) {
    final PlatformException e => nativeMessage(e),
    FormatException(:final message) => message,
    StateError(:final message) => message,
    UnsupportedError(:final message?) => message,
    _ => '',
  };
  return message.isEmpty || message.contains(RegExp(r'(^|[^\w])(/|~/|file:)'))
      ? fallback
      : message;
}
