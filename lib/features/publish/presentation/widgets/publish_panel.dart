import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/desktop.dart';
import '../../../../core/widgets/brand_logo.dart';
import '../../../../core/widgets/controls.dart' as controls;
import '../../../../generated/recorder.g.dart';
import '../../../editor/domain/edit_model.dart';
import '../../../editor/presentation/controllers/editor_controller.dart';
import '../../../instagram/domain/instagram_rules.dart';
import '../../../instagram/presentation/controllers/instagram_controller.dart';
import '../../../instagram/presentation/widgets/instagram_card.dart';
import '../../../linkedin/domain/linkedin_rules.dart';
import '../../../linkedin/presentation/controllers/linkedin_controller.dart';
import '../../../linkedin/presentation/widgets/linkedin_card.dart';
import '../../../youtube/domain/youtube_rules.dart';
import '../../../youtube/presentation/controllers/youtube_controller.dart';
import '../../../youtube/presentation/widgets/youtube_link_card.dart';
import '../../../youtube/presentation/widgets/youtube_thumbnail_dialog.dart';
import '../../../youtube/presentation/widgets/youtube_time.dart';
import '../../domain/publish_texts.dart';
import '../controllers/publish_choices.dart';
import '../controllers/publish_controller.dart';
import 'publish_notices.dart';

/// "YouTube, Instagram and LinkedIn".
String _names(Iterable<PublishPlatform> platforms) {
  final names = [for (final platform in platforms) platform.label];
  if (names.length < 2) return names.join();
  return '${names.take(names.length - 1).join(', ')} and ${names.last}';
}

/// The Publish tab of the editor: where the project's video already is, each platform's own text, a
/// page to check it all, and the uploads that run.
class PublishPanel extends ConsumerStatefulWidget {
  const PublishPanel(
    this.editor, {
    required this.platforms,
    required this.openSettings,
    super.key,
  });
  final EditorController editor;
  final List<PublishPlatform> platforms;

  /// Shows the settings where this platform is connected.
  final ValueChanged<PublishPlatform> openSettings;

  @override
  ConsumerState<PublishPanel> createState() => _PublishPanelState();
}

/// What a card needs to know about its account and the project's video there.
typedef _Status = ({bool known, bool connected, String? name, bool published});

class _PublishPanelState extends ConsumerState<PublishPanel> {
  /// The platforms on the check page, also those unticked there. Null while the list shows.
  List<PublishPlatform>? checking;
  final open = <PublishPlatform>{};

  EditorController get e => widget.editor;
  ColorScheme get colors => Theme.of(context).colorScheme;
  TextStyle get muted =>
      TextStyle(fontSize: 11, color: colors.onSurfaceVariant);
  TextStyle get warning => TextStyle(fontSize: 12, color: colors.legible(warn));

  _Status _status(PublishPlatform platform) {
    switch (platform) {
      case PublishPlatform.youTube:
        final account = ref.watch(youTubeProvider.select((s) => s.account));
        final link = ref.watch(youTubeLinkProvider(e.id));
        return (
          known: account != null && !link.isLoading,
          connected: account?.connected ?? false,
          name: null,
          published: link.value != null,
        );
      case PublishPlatform.instagram:
        final account = ref.watch(instagramProvider.select((s) => s.account));
        final post = ref.watch(instagramPostProvider(e.id));
        return (
          known: account != null && !post.isLoading,
          connected: account?.connected ?? false,
          name: account?.username == null ? null : '@${account!.username}',
          published: post.value != null,
        );
      case PublishPlatform.linkedIn:
        final account = ref.watch(linkedInProvider.select((s) => s.account));
        final post = ref.watch(linkedInPostProvider(e.id));
        return (
          known: account != null && !post.isLoading,
          connected: account?.connected ?? false,
          name: account?.name,
          published: post.value != null,
        );
    }
  }

  /// Why the account could not be read at all.
  String? _accountError(PublishPlatform platform) => switch (platform) {
    PublishPlatform.youTube => ref.watch(
      youTubeProvider.select((s) => s.account == null ? s.error : null),
    ),
    PublishPlatform.instagram => ref.watch(
      instagramProvider.select((s) => s.account == null ? s.error : null),
    ),
    PublishPlatform.linkedIn => ref.watch(
      linkedInProvider.select((s) => s.account == null ? s.error : null),
    ),
  };

  bool _can(_Status status, PublishRun? run) =>
      status.known && status.connected && run?.active != true;

  Widget _tick(PublishPlatform platform, bool on) => Padding(
    padding: const EdgeInsets.only(right: 6),
    child: SizedBox.square(
      dimension: 24,
      child: Checkbox(
        value: on,
        semanticLabel: platform.label,
        onChanged: (on) => ref
            .read(publishChoicesProvider(e.id).notifier)
            .tick(platform, on == true),
      ),
    ),
  );

  void _write(PublishPlatform platform, Map<String, dynamic>? changes) {
    final texts = PublishTexts(e.project);
    setState(() => e.writePublishTexts(texts.changed(platform, changes)));
  }

  void _upload(List<PublishPlan> plans) {
    final choices = ref.read(publishChoicesProvider(e.id).notifier);
    unawaited(
      ref.read(publishProvider.notifier).start(
        e.id,
        '${e.project['name'] ?? ''}',
        [for (final plan in plans) plan.job],
        e.flush,
      ),
    );
    for (final plan in plans) {
      choices.tick(plan.platform, false);
    }
    setState(() {
      checking = null;
      open.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final runs = ref.watch(publishProvider);
    final choices = ref.watch(publishChoicesProvider(e.id));
    final status = {for (final p in widget.platforms) p: _status(p)};
    final plans = [
      for (final platform in widget.platforms)
        if (choices.ticks.contains(platform) &&
            _can(status[platform]!, runs[platform]))
          PublishPlan(platform, e, choices),
    ];
    final checked = [
      for (final platform in checking ?? const <PublishPlatform>[])
        if (_can(status[platform]!, runs[platform])) platform,
    ];
    final check = checked.isNotEmpty;
    final fine = plans.isNotEmpty && plans.every((p) => p.problem == null);
    final atOnce = [
      for (final plan in plans)
        if (plan.platform != PublishPlatform.youTube ||
            choices.visibility == YouTubeVisibility.everyone)
          plan.platform,
    ];
    return Column(
      children: [
        Expanded(
          child: ListView(
            key: ValueKey(check),
            padding: const EdgeInsets.all(10),
            children: check
                ? [
                    Text(
                      'This is exactly what goes out.',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: colors.onSurface,
                      ),
                    ),
                    const SizedBox(height: 10),
                    for (final platform in checked) ...[
                      _check(
                        PublishPlan(platform, e, choices),
                        status[platform]!,
                        choices.ticks.contains(platform),
                      ),
                      const SizedBox(height: 10),
                    ],
                  ]
                : [
                    for (final platform in widget.platforms) ...[
                      _card(
                        platform,
                        status[platform]!,
                        choices,
                        runs[platform],
                      ),
                      const SizedBox(height: 10),
                    ],
                  ],
          ),
        ),
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: colors.outlineVariant)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (check) ...[
                if (atOnce.isNotEmpty) ...[
                  Text(
                    '${_names(atOnce)} show${atOnce.length == 1 ? 's' : ''} it '
                    'at once, not as a draft.',
                    style: muted,
                  ),
                  const SizedBox(height: 8),
                ],
                FilledButton(
                  onPressed: fine && !e.blocked ? () => _upload(plans) : null,
                  child: Text(
                    plans.isEmpty
                        ? 'Choose a platform'
                        : 'Upload to ${_names(plans.map((p) => p.platform))}',
                    textAlign: TextAlign.center,
                  ),
                ),
                const SizedBox(height: 4),
                TextButton(
                  onPressed: () => setState(() => checking = null),
                  child: const Text('Back'),
                ),
              ] else ...[
                FilledButton(
                  onPressed: plans.isEmpty || e.duration == 0
                      ? null
                      : () => setState(
                          () => checking = [for (final p in plans) p.platform],
                        ),
                  child: const Text(
                    'Check before uploading',
                    textAlign: TextAlign.center,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  e.duration == 0
                      ? 'Add a clip to the timeline first.'
                      : plans.isNotEmpty
                      ? 'For ${_names(plans.map((p) => p.platform))}. Nothing '
                            'is sent yet.'
                      : runs.values.any((run) => run.active)
                      ? 'You can keep working. Leave RECedit open until the '
                            'upload is done.'
                      : 'Tick where the video should go.',
                  textAlign: TextAlign.center,
                  style: muted,
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _frame(List<Widget> children) => Material(
    color: colors.surfaceContainer,
    shape: RoundedRectangleBorder(
      borderRadius: radius,
      side: BorderSide(color: colors.outlineVariant),
    ),
    child: Padding(
      padding: const EdgeInsets.all(10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    ),
  );

  Widget _card(
    PublishPlatform platform,
    _Status status,
    PublishChoices choices,
    PublishRun? run,
  ) {
    final running = run?.active == true;
    final here = run?.projectId == e.id;
    final chosen = choices.ticks.contains(platform) && _can(status, run);
    final again = status.published && chosen;
    final plan = _can(status, run) && (!status.published || again)
        ? PublishPlan(platform, e, choices)
        : null;
    final notifier = ref.read(publishChoicesProvider(e.id).notifier);
    final accountError = _accountError(platform);
    final line = running
        ? (here ? 'Uploading' : 'Busy with “${run!.projectName}”')
        : accountError != null
        ? 'Not available'
        : !status.known
        ? 'Checking…'
        : !status.connected
        ? 'Not connected'
        : status.name ?? 'Connected';
    final showFields = plan != null && open.contains(platform);
    return _frame([
      Row(
        children: [
          if (plan != null) _tick(platform, chosen),
          BrandLogo(brandOf(platform), size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  platform.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  line,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: muted,
                ),
              ],
            ),
          ),
          if (plan != null)
            controls.tool(
              showFields
                  ? 'Hide the ${platform.label} details'
                  : 'Edit the ${platform.label} details',
              showFields
                  ? Icons.expand_less_rounded
                  : Icons.expand_more_rounded,
              () => setState(
                () => showFields ? open.remove(platform) : open.add(platform),
              ),
            ),
        ],
      ),
      if (running && here) ..._progress(run!),
      if (accountError ??
              (run?.step == PublishStep.failed && here
                  ? 'The last upload failed. ${run!.problem}'
                  : null)
          case final text?) ...[
        const SizedBox(height: 8),
        SelectableText(text, style: warning),
      ],
      if (!running && status.known && !status.connected) ...[
        const SizedBox(height: 8),
        OutlinedButton(
          onPressed: () => widget.openSettings(platform),
          child: Text('Connect ${platform.label}'),
        ),
      ],
      if (!(running && here) && (status.published || !showFields)) ...[
        SizedBox(height: status.published ? 10 : 4),
        switch (platform) {
          PublishPlatform.youTube => YouTubeLinkCard(
            e.id,
            again: _again(platform, status, running, again),
          ),
          PublishPlatform.instagram => InstagramCard(
            e.id,
            again: _again(platform, status, running, again),
          ),
          PublishPlatform.linkedIn => LinkedInCard(
            e.id,
            again: _again(platform, status, running, again),
          ),
        },
      ],
      if (again) ...[
        const SizedBox(height: 8),
        Text(
          'This makes a second one on ${platform.label} and keeps the first.',
          style: warning,
        ),
      ],
      if (platform == PublishPlatform.youTube &&
          plan != null &&
          (chosen || showFields))
        ..._visibility(choices),
      if (showFields) ...[
        const SizedBox(height: 10),
        ..._fields(plan, choices, notifier),
      ] else if (plan?.problem case final problem?
          when chosen && e.duration > 0) ...[
        const SizedBox(height: 4),
        Text(problem, style: warning),
      ],
    ]);
  }

  VoidCallback? _again(
    PublishPlatform platform,
    _Status status,
    bool running,
    bool chosen,
  ) => !status.connected || running || chosen || e.duration == 0
      ? null
      : () {
          ref.read(publishChoicesProvider(e.id).notifier).tick(platform, true);
          setState(() => open.add(platform));
        };

  List<Widget> _progress(PublishRun run) {
    final percent = '${(run.fraction * 100).floor()}%';
    final (text, value) = switch (run.step) {
      _ when run.cancelling => ('Stopping…', null),
      PublishStep.waiting => ('Waiting until the other video is made', null),
      PublishStep.rendering => ('Making the video · $percent', run.fraction),
      PublishStep.sending => ('Sending · $percent', run.fraction),
      PublishStep.processing => (
        '${run.platform.label} prepares the video. This can take some minutes.',
        null,
      ),
      _ => ('Publishing…', null),
    };
    return [
      const SizedBox(height: 10),
      LinearProgressIndicator(value: value == 0 ? null : value),
      const SizedBox(height: 6),
      Text(text, style: const TextStyle(fontSize: 12)),
      Align(
        alignment: Alignment.centerRight,
        child: TextButton(
          onPressed: run.canCancel
              ? () => ref.read(publishProvider.notifier).cancel(run.platform)
              : null,
          child: const Text('Cancel'),
        ),
      ),
    ];
  }

  /// Private, public at once or at a chosen time. On the card and on the check page, because it
  /// decides who sees the video.
  List<Widget> _visibility(PublishChoices choices) {
    final notifier = ref.read(publishChoicesProvider(e.id).notifier);
    return [
      const SizedBox(height: 10),
      Text('Who can see it', style: muted),
      const SizedBox(height: 4),
      controls.choices(
        choices.visibility,
        youTubeVisibilities,
        (value) => notifier.change((c) => c.copyWith(visibility: value)),
      ),
      if (choices.scheduled case final time?) ...[
        const SizedBox(height: 8),
        OutlinedButton(
          onPressed: () async {
            final next = await askPublishTime(context, time);
            if (next != null && mounted) {
              notifier.change((c) => c.copyWith(publishAt: next));
            }
          },
          child: Text(
            'Public from ${youTubeTime(context, time.millisecondsSinceEpoch)}',
            textAlign: TextAlign.center,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'This Mac’s time. Press it to change it. Private until then. '
          'YouTube publishes it even when RECedit is closed.',
          style: muted,
        ),
      ],
    ];
  }

  List<Widget> _fields(
    PublishPlan plan,
    PublishChoices choices,
    PublishChoicesNotifier notifier,
  ) {
    final platform = plan.platform;
    final texts = plan.texts;
    const gap = SizedBox(height: 12);
    Widget field(
      String label,
      String key,
      String value,
      int max, {
      int lines = 1,
      Object Function(String)? read,
      int Function(String)? count,
      String? hint,
    }) => _TextField(
      // A new project or "Use the project's text" starts the field again.
      key: ValueKey('${e.id} ${platform.name} $key'),
      label: label,
      value: value,
      max: max,
      lines: lines,
      hint: hint,
      count: count,
      onChanged: (text) => _write(platform, {key: read?.call(text) ?? text}),
    );
    return [
      ...switch (platform) {
        PublishPlatform.youTube => [
          field('Title', 'title', texts.youTubeTitle, maxYouTubeTitle),
          gap,
          field(
            'Description',
            'description',
            texts.youTubeAbout,
            maxYouTubeAbout,
            lines: 4,
          ),
          gap,
          field(
            'Tags',
            'tags',
            texts.youTubeTags.join(', '),
            maxYouTubeTags,
            lines: 2,
            hint: 'With commas between them',
            read: tagsFrom,
            count: (text) => youTubeTagsLength(tagsFrom(text)),
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            controlAffinity: ListTileControlAffinity.leading,
            title: const Text('This video is made for kids'),
            value: choices.madeForKids,
            onChanged: (value) =>
                notifier.change((c) => c.copyWith(madeForKids: value == true)),
          ),
        ],
        PublishPlatform.instagram => [
          field(
            'Caption',
            'caption',
            texts.caption,
            maxInstagramCaption,
            lines: 5,
            hint: 'Hashtags belong in the caption',
          ),
          gap,
          Text('Cover: ${timestamp(plan.coverMs)}', style: muted),
          const SizedBox(height: 6),
          _Still(e, plan.coverMs),
          const SizedBox(height: 6),
          OutlinedButton(
            onPressed: () =>
                notifier.change((c) => c.copyWith(coverMs: e.position)),
            child: const Text(
              'Use the picture at the playhead',
              textAlign: TextAlign.center,
            ),
          ),
        ],
        PublishPlatform.linkedIn => [
          field(
            'Title on the video',
            'title',
            texts.linkedInTitle,
            maxLinkedInTitle,
          ),
          gap,
          field(
            'Text of the post',
            'text',
            texts.linkedInPost,
            maxLinkedInText,
            lines: 5,
          ),
          gap,
          Text('Who can see it', style: muted),
          const SizedBox(height: 4),
          controls.choices(
            choices.audience,
            _audiences,
            (value) => notifier.change((c) => c.copyWith(audience: value)),
          ),
        ],
      },
      if (plan.problem case final problem?) ...[
        gap,
        Text(problem, style: warning),
      ],
      const SizedBox(height: 10),
      if (texts.isOwn(platform))
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: () {
              FocusScope.of(context).unfocus();
              _write(platform, null);
            },
            child: const Text("Use the project's text again"),
          ),
        )
      else
        Text(
          'Comes from the Project tab until you change it here. Your changes '
          'are only for ${platform.label}.',
          style: muted,
        ),
    ];
  }

  static const _audiences = {
    LinkedInAudience.anyone: 'Anyone',
    LinkedInAudience.connections: 'My connections only',
  };

  Widget _check(PublishPlan plan, _Status status, bool chosen) {
    final texts = plan.texts;
    final choices = plan.choices;
    final movie = plan.movie;
    final estimate = movie == null ? null : e.exportEstimate(movie);
    List<Widget> part(String name, String value) => [
      const SizedBox(height: 10),
      Text(name, style: muted),
      const SizedBox(height: 2),
      SelectableText(
        value.trim().isEmpty ? '—' : value.trim(),
        style: const TextStyle(fontSize: 12, height: 1.4),
      ),
    ];
    return _frame([
      Row(
        children: [
          _tick(plan.platform, chosen),
          BrandLogo(brandOf(plan.platform), size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              [plan.platform.label, ?status.name].join(' · '),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
      if (!chosen) ...[
        const SizedBox(height: 6),
        Text('Not uploaded there.', style: muted),
      ] else ...[
        if (status.published) ...[
          const SizedBox(height: 8),
          Text(
            'The video is already there. This makes a second one.',
            style: warning,
          ),
        ],
        if (plan.problem case final problem?) ...[
          const SizedBox(height: 8),
          Text(problem, style: warning),
        ],
        const SizedBox(height: 10),
        if (plan.platform == PublishPlatform.instagram)
          _Still(e, plan.coverMs)
        else if (e.hasCustomThumbnail)
          ProjectPicture(e, key: ValueKey('${e.id}-${e.thumbnailVersion}'))
        else
          Text('Thumbnail: ${plan.platform.label} picks one.', style: muted),
        ...switch (plan.platform) {
          PublishPlatform.youTube => [
            ...part('Title', texts.youTubeTitle),
            ...part('Description', texts.youTubeAbout),
            ...part('Tags', texts.youTubeTags.join(', ')),
            ..._visibility(choices),
            ...part('Made for kids', choices.madeForKids ? 'Yes' : 'No'),
          ],
          PublishPlatform.instagram => [
            ...part('Caption', texts.caption),
            ...part('Who can see it', 'Everyone who can see your account'),
          ],
          PublishPlatform.linkedIn => [
            ...part('Title on the video', texts.linkedInTitle),
            ...part('Text of the post', texts.linkedInPost),
            ...part('Who can see it', _audiences[choices.audience]!),
          ],
        },
        if (estimate != null) ...[
          ...part(
            'Video',
            '${timestamp(estimate['durationMs'])} · '
                '${estimate['widthPx']} × ${estimate['heightPx']} · '
                '≈ ${(estimate['estimatedBytes'] / 1000000).toStringAsFixed(1)} MB',
          ),
          if (plan.platform == PublishPlatform.instagram &&
              estimate['widthPx'] >= estimate['heightPx']) ...[
            const SizedBox(height: 6),
            Text(
              'This video is not upright. Reels are 9:16, so it will look small '
              'on a phone.',
              style: warning,
            ),
          ],
        ],
      ],
    ]);
  }
}

/// A text that follows its value from outside while nobody types in it.
class _TextField extends StatefulWidget {
  const _TextField({
    required this.label,
    required this.value,
    required this.max,
    required this.lines,
    required this.onChanged,
    this.hint,
    this.count,
    super.key,
  });
  final String label, value;
  final int max, lines;
  final String? hint;

  /// How the platform counts. Otherwise the characters.
  final int Function(String)? count;
  final ValueChanged<String> onChanged;

  @override
  State<_TextField> createState() => _TextFieldState();
}

class _TextFieldState extends State<_TextField> {
  late final text = TextEditingController(text: widget.value);
  final focus = FocusNode();

  @override
  void didUpdateWidget(_TextField old) {
    super.didUpdateWidget(old);
    if (!focus.hasFocus && widget.value != old.value) text.text = widget.value;
  }

  @override
  void dispose() {
    text.dispose();
    focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final length = widget.count?.call(text.text) ?? text.text.trim().length;
    final colors = Theme.of(context).colorScheme;
    return TextField(
      controller: text,
      focusNode: focus,
      minLines: widget.lines,
      maxLines: widget.lines == 1 ? 1 : widget.lines + 5,
      style: const TextStyle(fontSize: 12, height: 1.4),
      onChanged: widget.onChanged,
      decoration: InputDecoration(
        labelText: widget.label,
        alignLabelWithHint: true,
        helperText: ['$length of ${widget.max}', ?widget.hint].join(' · '),
        helperMaxLines: 2,
        helperStyle: length > widget.max
            ? TextStyle(color: colors.legible(warn))
            : null,
      ),
    );
  }
}

/// The finished picture of the video at one time.
class _Still extends StatefulWidget {
  const _Still(this.editor, this.timeMs);
  final EditorController editor;
  final int timeMs;

  @override
  State<_Still> createState() => _StillState();
}

class _StillState extends State<_Still> {
  late Future<Uint8List?> image = _load();

  Future<Uint8List?> _load() async {
    final e = widget.editor;
    try {
      final frames = await e.api.sampleFrames(
        e.id,
        jsonEncode(e.edit),
        'composite',
        [widget.timeMs],
        480,
        480,
        false,
        .8,
        false,
      );
      return frames.firstOrNull?.image;
    } catch (_) {
      // The cover is still the right one; only its picture is missing here.
      return null;
    }
  }

  @override
  void didUpdateWidget(_Still old) {
    super.didUpdateWidget(old);
    if (old.timeMs != widget.timeMs || old.editor != widget.editor) {
      image = _load();
    }
  }

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(8),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 200),
      child: AspectRatio(
        aspectRatio:
            (widget.editor.layout['width'] as num) /
            (widget.editor.layout['height'] as num),
        child: ColoredBox(
          color: Colors.black,
          child: FutureBuilder(
            future: image,
            builder: (_, snapshot) => switch (snapshot.data) {
              final bytes? => Image.memory(
                bytes,
                fit: BoxFit.contain,
                gaplessPlayback: true,
              ),
              _ => const SizedBox.expand(),
            },
          ),
        ),
      ),
    ),
  );
}
