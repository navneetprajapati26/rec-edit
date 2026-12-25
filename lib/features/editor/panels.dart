import 'package:material_ui/material_ui.dart';

import '../library/workspace.dart';
import 'editor_controller.dart';
import 'edit_model.dart';
import 'commands.dart';

class Monitor extends StatelessWidget {
  const Monitor(
    this.view,
    this.child,
    this.refresh, {
    super.key,
    this.full = false,
  });
  final Workbench view;
  final Widget child;
  final VoidCallback refresh;
  final bool full;
  @override
  Widget build(BuildContext context) {
    final pan = view.tool == 'Pan';
    return ColoredBox(
      color: appBackground,
      child: Column(
        children: [
          if (!full)
            PanelBar(
              'Program',
              actions: [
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
              ],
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
  const SourceBrowser(this.e, this.w, this.open, {super.key});
  final EditorController e;
  final Workspace w;
  final ValueChanged<String> open;
  @override
  State<SourceBrowser> createState() => _SourceBrowserState();
}

class _SourceBrowserState extends State<SourceBrowser> {
  String query = '';
  @override
  Widget build(BuildContext context) {
    final e = widget.e, w = widget.w;
    return Material(
      color: panel,
      child: Column(
        children: [
          PanelBar(
            'Project',
            actions: [
              tool('Collapse sources', Icons.chevron_left, () {
                e.view.browser = false;
                e.refresh();
              }),
            ],
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(8),
              children: [
                AspectRatio(
                  aspectRatio: 16 / 9,
                  child: Thumbnail(e.api, e.id, key: ValueKey(e.id)),
                ),
                const SizedBox(height: 6),
                Text(
                  e.project['name'],
                  style: panelTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  '${e.project["width"] ?? "—"} × ${e.project["height"] ?? "—"}   ·   ${e.project["fps"]} fps',
                  style: const TextStyle(color: muted, fontSize: 11),
                ),
                const SizedBox(height: 10),
                for (final name in [
                  'screen',
                  if (!e.project['flattened']) 'camera',
                  if (e.project['channels'] > 0) 'audio',
                ])
                  ListTile(
                    leading: Icon(
                      name == 'screen'
                          ? Icons.desktop_mac
                          : name == 'audio'
                          ? Icons.graphic_eq
                          : Icons.videocam_outlined,
                      size: 16,
                    ),
                    title: Text(
                      name == 'camera'
                          ? 'Webcam'
                          : name == 'audio'
                          ? 'Microphone'
                          : 'Display',
                    ),
                    selected: e.view.track == name,
                    onTap: () {
                      e.view.track = name;
                      e.showSilence = name == 'audio';
                      e.select(
                        name == 'audio' || e.project['flattened']
                            ? 'layout'
                            : name,
                      );
                    },
                  ),
                if (!e.project['flattened'])
                  ExpansionTile(
                    title: const Text('Layout presets'),
                    children: [
                      for (final name in w.presets.keys)
                        Draggable<String>(
                          data: name,
                          feedback: Material(
                            child: Padding(
                              padding: const EdgeInsets.all(8),
                              child: Text(name),
                            ),
                          ),
                          child: ListTile(
                            title: Text(name),
                            onTap: () => e.change(
                              (s) => s['layout'] = clone(w.presets[name]!),
                            ),
                          ),
                        ),
                    ],
                  ),
                const Divider(),
                const SizedBox(height: 8),
                TextField(
                  onChanged: (v) => setState(() => query = v),
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search, size: 16),
                    hintText: 'Find projects',
                  ),
                ),
                for (final p in w.projects.where(
                  (p) =>
                      p['trash'] == false &&
                      p['status'] == 'ready' &&
                      p['name'].toString().toLowerCase().contains(
                        query.toLowerCase(),
                      ),
                ))
                  ListTile(
                    title: Text(
                      p['name'],
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(timestamp(p['duration']), style: timeStyle),
                    selected: p['id'] == e.id,
                    onTap: p['id'] == e.id ? null : () => widget.open(p['id']),
                  ),
              ],
            ),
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
          color: e.view.track == key ? elevated : secondary,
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
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: textPrimary,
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
                color: locked ? warn : muted,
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
                color: hidden ? muted : textPrimary,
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
            Expanded(
              flex: 56,
              child: row('screen', 'Screen', accent),
            ),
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
