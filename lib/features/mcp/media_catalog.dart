import 'catalog.dart';

/// Tools that bring media into a project from the approved folder, or speak text.
const mediaToolNames = <String>{
  'list_import_files',
  'import_files',
  'list_voices',
  'create_voice_clip',
};

const mediaToolDescriptions = <String, String>{
  'list_import_files': 'List the video, audio and image files in the import folder the user approved in Settings. Paths are relative to that folder: pass them to import_files. Filter with query (part of the path) and kind, and page with offset and limit. When no folder is approved, available is false and reason says what the user must do.',
  'import_files': 'Copy 1-20 files from the approved import folder into the project assets, one after another. Use the relative paths from list_import_files; the originals are not changed. Also the simplest way to add your own voice audio: save it in that folder, then import it here with origin ai_generated. imported and failed report each file, so one bad file does not lose the others. Set placeAtMs to also put the audio files on an audio track, back to back from that time, with optional volume and trackName; each is one undo step. Placement applies immediately (no preview). Video and images are only added to the assets: place them with add_clip_to_timeline and the returned asset id. Send large files in small groups.',
  'list_voices': 'List the voices installed on this Mac for create_voice_clip, with id, name, language (such as en-US or hi-IN) and quality (standard, enhanced or premium). language filters by prefix: hi matches hi-IN.',
  'create_voice_clip': 'Speak text with a voice installed on this Mac, offline, and save it as an audio asset. Use it to add narration or a background voice. Choose voiceId from list_voices, or give only language. With placeAtMs it is also put on an audio track (trackName, default "Voice"), in one undo step; without it, it is only added to the assets. Applies immediately (no preview). To use voice audio you made yourself, do not call this: use import_files, or upload it with begin_visual_upload, append_visual_chunk and commit_asset_upload (audio/mp4, audio/mpeg or audio/wav).',
};

const _filePath = {'type': 'string', 'minLength': 1, 'maxLength': 1024};
const _speechText = {'type': 'string', 'minLength': 1, 'maxLength': 5000};
const _voiceId = {'type': 'string', 'minLength': 1, 'maxLength': 256};
const _language = {
  'type': 'string',
  'minLength': 2,
  'maxLength': 35,
  'description': 'Language code, such as en-US or hi-IN.',
};
final _placement = <String, dynamic>{
  'placeAtMs': {
    ...time,
    'description': 'Timeline position in edited milliseconds. Leave out to only add to the assets.',
  },
  'volume': number(0, 1),
  'trackName': {
    ...v2Label,
    'description': 'Audio track to use. It is added when it does not exist.',
  },
  'revision': time,
};

Spec mediaToolSchema(String name) => switch (name) {
  'list_import_files' => fields(
    {
      'projectId': string,
      'query': string,
      'kind': choice(['video', 'audio', 'image']),
      'offset': intField(0, 1000000),
      'limit': intField(1, 100),
    },
    ['projectId'],
  ),
  'import_files' => fields(
    {
      'projectId': string,
      'files': array(
        fields({'path': _filePath, 'label': v2Label}, ['path']),
        20,
      ),
      'origin': choice(['imported', 'ai_generated']),
      ..._placement,
    },
    ['projectId', 'files'],
  ),
  'list_voices' => fields(
    {'projectId': string, 'language': _language},
    ['projectId'],
  ),
  'create_voice_clip' => fields(
    {
      'projectId': string,
      'text': _speechText,
      'voiceId': _voiceId,
      'language': _language,
      'rate': number(.5, 2),
      'pitch': number(.5, 2),
      'label': v2Label,
      ..._placement,
    },
    ['projectId', 'text'],
  ),
  _ => throw ArgumentError.value(name, 'name', 'Not a media tool'),
};

/// Fields a response can hold, besides projectId and revision.
Spec mediaResponseFields(String name) {
  const list = {'type': 'array'},
      object = {'type': 'object'},
      integer = {'type': 'integer'},
      text = {'type': 'string'};
  return switch (name) {
    'list_import_files' => {
      'available': flag,
      'reason': text,
      'folder': text,
      'total': integer,
      'files': list,
    },
    'import_files' => {'imported': list, 'failed': list},
    'list_voices' => {
      'available': flag,
      'reason': text,
      'total': integer,
      'voices': list,
    },
    'create_voice_clip' => {
      'asset': object,
      'clip': object,
      'durationMs': integer,
      'placementError': text,
    },
    _ => const {},
  };
}

/// Every permission the tool can ask for. Placing on the timeline adds 2.
Set<int> mediaToolRights(String name) => switch (name) {
  'import_files' || 'create_voice_clip' => {2, 22},
  _ => {22},
};
