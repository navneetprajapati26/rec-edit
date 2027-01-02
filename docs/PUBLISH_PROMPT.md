# Build prompt: the Publish tab

Status: built and merged, not released yet. What was built is described at the end of
[HISTORY.md](HISTORY.md); this file keeps the research and the rules behind it.

## Goal

One place in the editor, next to Assets and Project, that answers two questions:

1. **Where is this video already?** YouTube, Instagram, LinkedIn: each with its link.
2. **Send it to the rest.** Choose one, two or all three, give each its own text, check exactly what
   goes out, and press one button.

Uploads run in the background. The user keeps editing, opens another project or goes home. When an
upload is done, a card with the link appears wherever they are.

## What others do, and what we take from it

| Seen in | Pattern | Here |
| --- | --- | --- |
| [Buffer](https://support.buffer.com/en-us/articles/how-do-i-schedule-posts-for-multiple-social-channels-at-the-same-time-XNPoSegb1W) | Pick channels first; one separate text box per network; a preview of each | One card per platform with a tick and its own fields |
| [Postiz](https://docs.postiz.com/general/composer/global-vs-per-channel.md) | Each channel follows the shared text until it is changed; going back is one click | A field follows the Project tab until it is changed here; "Use the project's text" goes back |
| [Hootsuite](https://advisor.canadalife.com/Sign-Up/creating-content-hootsuite) (described by a customer) | The preview of each network names its own problem | The problem stands in the card it belongs to |
| [Nielsen Norman Group](https://www.nngroup.com/articles/confirmation-dialog/) | Confirm only what cannot be undone, and say exactly what will happen | The check page replaces a dialog. It shows every word, and the button names the platforms |
| [Filestack](https://blog.filestack.com/uploading-multiple-files-concurrency-queues/) | Each upload has its own state; one failure stops nothing else; only the failed one is repeated | One bar, one Cancel and one error per platform |

Apps cut off long texts behind "more", at places that no platform documents. So no made-up cut-off is
shown, only the real limits.

## Screens

**List.** A card per platform: tick, logo, name, and one line of state (account, not connected,
link, step and percent, or error). The arrow opens its fields:

- YouTube: title, description, tags, made for kids. Who can see it (private, public at once, unlisted or at a chosen
  time) is on the card itself and on the check page.
- Instagram: caption, cover.
- LinkedIn: title on the video, text, audience.

A platform that already has the video has no tick, so nothing is sent twice by mistake. "Upload again…"
in its menu brings the tick back with a warning. Nothing is ticked at first: the user picks each platform,
and can still untick it on the check page (the user's decision after seeing the first version).

**Check.** "Check before uploading" replaces the list, in the same panel. It shows for each chosen
platform the account, the picture, every text in full, who can see it, and the size of the movie. It
warns that Instagram and LinkedIn show the post at once. Then "Back" or "Upload to …".

**Finished.** A card in the corner of the window, above every screen: what is where, the link, Open and
Copy link. It stays until it is closed. A failure shows its reason the same way.

## Rules

- No dialog for an upload. No blocked editor: the movie is made from a snapshot of the project, taken
  at the click. Later edits do not change it.
- Movies are made one after the other, because each needs the whole encoder. Sending overlaps with the
  next movie. An upload that waits for its turn says so and can be cancelled at once.
- One upload per platform at a time, for the whole app.
- Quitting while something is uploading asks first. The Mac does not fall asleep during an upload.
- Texts are saved in the project (`publishTexts` in `project.json`), atomically like all metadata. An
  absent field follows the project. A copied project keeps them; a link to a published video is not copied.
- MCP: `update_publish_texts` writes the texts of each platform, previews first and uses the permissions of
  `update_project_metadata`. `get_project_metadata` returns what each platform would get. No tool can publish.
- Everything else in `AGENTS.md` stays: the user's own accounts, no servers, tokens only in the Keychain.

## Done when

- Three uploads started with one click each finish, fail or stop without touching the others.
- The editor works while they run, and closing the project does not stop them.
- The texts survive closing the project, and MCP and the panel see the same ones.
- The panel works at its smallest width of 160 pixels.
- Tests cover the above on both sides, and the setup guides name the new place.
