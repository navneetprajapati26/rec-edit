# Upload to YouTube: setup

You do this once. It takes about five minutes and is free. Mac app only. The same guide, with buttons
for the Google pages, is in RECedit under **Settings → YouTube**.

RECedit has no server. Your Mac sends the video straight to YouTube, and Google wants to know which
app is asking. So you make a small "app" in your own Google account and give its file to RECedit.

## Part 1: get the file from Google

1. Open <https://console.cloud.google.com/auth/overview/personal>. The page is called *Personal mode
   onboarding*. Sign in with the **same Google account as your YouTube channel**.
2. **Select project:** keep **Create a new project**. Google names it `personal-mode-app`.
3. **Application type:** choose **Desktop app**.
4. Accept the terms and press **Continue**.
5. Press **Download JSON** before you close the window. Google shows the complete file only once.

Personal mode needs no review, shows no warning screen, and the connection does not end after 7 days.
Only your own account can use it.

## Part 2: turn YouTube on

1. Open <https://console.cloud.google.com/apis/library/youtube.googleapis.com>.
2. The top of the page must show `personal-mode-app`. If it says **Select a project** or shows another
   name, click it and choose `personal-mode-app`.
3. Press **Enable**.

## Part 3: connect RECedit

1. In RECedit, open **Settings → YouTube**, press **Choose file…** and pick the JSON file.
2. Press **Connect YouTube**. Your browser opens. Choose the same account. If
   Google shows boxes to tick, tick all of them: for uploads, for showing your channel, and for
   changing the time of a scheduled video. Google's text for the last one also names deleting videos, because
   it has no smaller access; RECedit never deletes anything. Without that box only **Change time** is missing.
3. Go back to RECedit. It says **YouTube is connected**, for all your projects.
4. You can now delete the JSON file; RECedit keeps its content in the Keychain.

## Every upload after that

1. Open a project and choose the **Publish** tab. Tick YouTube; nothing is ticked at first.
2. Press the arrow beside YouTube for its title, description and tags. Who can see it is
   on the card itself and on the check page. The texts come from the
   **Project** tab until you change them here; a change here is only for YouTube.
3. Press **Check before uploading**. The page shows exactly what goes out. Then press **Upload to YouTube**.

You can tick Instagram and LinkedIn too and send the video to all of them with one click. Each platform can still be
unticked on the check page. The upload runs while
you work on. Keep RECedit open; a message with the link appears when it is done.

RECedit renders the whole video and sends it. **Private** is chosen at first, so nobody else sees a
test. The size and quality are those of the export dialog (1080p at first).

- **Public at once:** choose **Public** before you press Upload.
- **Scheduled:** choose **Scheduled** and a time. The video is private until then. YouTube publishes it, so
  your Mac may be off.
- **Thumbnail:** if the project has its own thumbnail, it is sent too, without losing
  quality (WebP becomes PNG). Otherwise YouTube picks one.

## After the upload

- The **Publish** tab shows **Already on YouTube** with the link, or **Scheduled on YouTube** with the time.
  Such a project cannot be ticked by mistake; **⋯ → Upload again…** still makes a second video. For a video from before
  this was possible, press **Already on YouTube? Add its link**.
- **Use this thumbnail on YouTube**, below the thumbnail in the **Project** tab, replaces the thumbnail of that video.
- The home page has a **YouTube** button while YouTube is connected. It shows your channel, its link,
  subscribers and views, the scheduled videos and the 50 newest uploads. **Edit project** opens the project of
  a video, if RECedit knows its link.
- **Change time**, on that page and in the Publish tab, moves a scheduled video.
- If **Settings → YouTube** says **Connect again**, your connection is from before one of these things existed.
  Press it once and tick every box.

## When something goes wrong

| Message or problem | What to do |
| --- | --- |
| "YouTube Data API v3 is off" | Do part 2 again, with the right project. Wait a few minutes. |
| "This file is for a web application" | Create a new client of the type **Desktop app**. |
| Google shows `client_user_mismatch` | Sign in with the account that made the project. |
| "This Google account has no YouTube channel" | Create a channel on youtube.com first. |
| "used today's YouTube uploads" | One Google project may upload about 100 videos a day. Try tomorrow. |
| The video is longer than 15 minutes | Verify your phone number at <https://www.youtube.com/verify>. |
| "YouTube does not allow this thumbnail" | Verify your phone number at <https://www.youtube.com/verify>. The video must be on your channel. |
| macOS asks for the Keychain password after an update | Type your Mac password and choose **Always Allow**. RECedit asks for its own saved connection. |
| You lost the JSON file | Delete the client on Google's **Clients** page and create a new one. |

To stop the access, press **Disconnect** in **Settings → YouTube**, or remove it at
<https://myaccount.google.com/connections>.

Keep the JSON file private and never put it in this repository.

## Good to know

- Everyone who uses RECedit needs their own file for now. One shared **Connect YouTube** button for all
  users needs a privacy policy and Google's review.
  A Personal project cannot be changed into that later.
- If the Personal mode page does not open: create a project, press **Get started** at
  <https://console.cloud.google.com/auth/overview>, choose **External**, then press **Publish app** on the
  **Audience** page (in *Testing* the connection ends after 7 days). Create a **Desktop app** client on the
  **Clients** page. Google then shows an "unverified app" warning: press **Advanced** and continue.
- What you change on YouTube itself reaches the project's card the next time you open the YouTube page.
- Not possible yet: playlists, and changing the title, description or visibility of an uploaded video.
