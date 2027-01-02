part of 'integration.dart';

/// Writes what each platform gets when the user publishes. Nothing here can publish.
extension PublishTools on Integration {
  Json publishTexts(Json project) {
    final texts = PublishTexts(project);
    return {
      for (final platform in PublishPlatform.values)
        platform.name: {
          ...texts.of(platform),
          'followsProject': !texts.isOwn(platform),
        },
    };
  }

  /// What a platform would refuse. The length of the video is checked when the user publishes.
  Json _publishProblems(Json project) {
    final texts = PublishTexts(project);
    const long = 60000;
    return {
      PublishPlatform.youTube.name: ?youTubeProblem(
        texts.youTubeTitle.trim(),
        texts.youTubeAbout,
        texts.youTubeTags,
      ),
      PublishPlatform.instagram.name: ?instagramProblem(
        texts.caption.trim(),
        durationMs: long,
      ),
      PublishPlatform.linkedIn.name: ?linkedInProblem(
        texts.linkedInPost.trim(),
        durationMs: long,
      ),
    };
  }

  Future<Json> handlePublishTexts(
    EditorController e,
    String name,
    Json args,
    int version,
    int generation,
  ) async {
    final preview = args['previewOnly'] as bool? ?? true;
    await authorize({preview ? 2 : 13}, name);
    void check() {
      if (generation != epoch || editor != e) {
        invalid('Access changed during operation');
      }
      if (e.revision != version ||
          args['revision'] != null && args['revision'] != version) {
        invalid('Stale revision');
      }
    }

    check();
    final reset = List<String>.from(args['useProjectText'] as List? ?? []);
    var next = {...e.project};
    for (final platform in PublishPlatform.values) {
      if (reset.contains(platform.name)) {
        next['publishTexts'] = PublishTexts(next).changed(platform, null);
      }
      if (args[platform.name] case final Map<dynamic, dynamic> written) {
        final changes = Map<String, dynamic>.from(written);
        if (changes['tags'] case final List<dynamic> tags) {
          changes['tags'] = normalizeProjectTags(List<String>.from(tags));
        }
        next['publishTexts'] = PublishTexts(next).changed(platform, changes);
      }
    }
    if (reset.isEmpty &&
        !PublishPlatform.values.any((p) => args[p.name] != null)) {
      invalid('Give the texts of youTube, instagram or linkedIn.');
    }
    final previous = publishTexts(e.project);
    if (!preview) {
      await e.flush();
      check();
      final texts = next['publishTexts'];
      await e.api.setPublishTexts(
        e.id,
        texts == null ? null : jsonEncode(texts),
      );
      check();
      e.project['publishTexts'] = texts;
      e.lastSavedAt = DateTime.now().toUtc();
      e.refresh();
    }
    return {
      'projectId': e.id,
      'revision': e.revision,
      'preview': preview,
      'previous': previous,
      'proposed': publishTexts(next),
      'problems': _publishProblems(next),
      if (!preview) ...e.persistenceState,
    };
  }
}
