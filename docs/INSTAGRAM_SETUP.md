# Upload to Instagram: setup

> **Status (2 January 2027):** released in v1.4.0. Connecting
> and publishing a Reel work with a real account. RECedit shows the same steps in **Settings → Instagram**.

You do this once, and it is free. Mac app only.

RECedit has no server. Your Mac sends the video straight to Meta, the company behind Instagram, and Meta
wants to know which app is asking. So you make a small "app" in your own Meta account.

You need:

- an Instagram **professional** account (Business or Creator). A personal account cannot be used.
- a **Facebook Page** connected to it. Instagram's login without a Page takes a video only from a public web
  address, which would need a server.

Meta changes its menus often, so a name can differ a little from this guide.

## Part 1: make a Facebook Page

Skip this if you already have one.

1. On a computer, sign in to Facebook and open <https://www.facebook.com/pages/create>.
2. Type a **Page name**, for example the name of your channel.
3. Choose a **Category**, for example *Video creator*.
4. Press **Create Page**. The picture and the other details can wait.

## Part 2: connect Instagram to the Page

In the Instagram app on your phone:

1. Open your profile and press **Edit profile**.
2. Scroll to **Public business information**. On a Creator account it is called **Profile information**.
3. Press **Page**, then **Connect or create**.
4. Sign in to Facebook and choose your Page. You need full control of it.

If you do not find it there, use Facebook on a computer:

1. Click your picture at the top right, then **See all profiles**, and choose your Page.
2. Click the Page's picture, then **Settings & privacy → Settings**.
3. Open **Linked accounts → Instagram** and press **Connect account**. If you do not see it, switch to the Page
   first, then open <https://www.facebook.com/settings/?tab=linked_instagram>.

The Page is connected when this screen shows your Instagram account. Seeing the Page and Instagram together in
**Accounts Centre** is not enough.

## Part 3: make the Meta app

1. With the **same Facebook account**, open <https://developers.facebook.com/async/registration>. Read and accept
   the terms, then confirm your phone number and email.
2. Open <https://developers.facebook.com/apps/creation/>. Type a name, for example `My Video Uploader`, and your
   email, and press **Next**.
3. **Use case:** choose **Other**. **App type:** choose **Business**.
4. **Business portfolio:** choose **I don't want to connect a business portfolio yet**.
5. Press **Next** until **Go to dashboard** appears, and press it.
6. In the dashboard find **Instagram**, press **Set up**, and choose **API setup with Facebook login**.
7. Add **Facebook Login** too, and leave its settings as they are.

Leave the app in **Development mode** and do not ask for App Review. Your own account does not need it.

The **App ID** and **App secret** are under **Settings → Basic**. Treat the secret like a password: never put it
in a chat, a screenshot or this repository.

## Part 4: connect RECedit

1. In RECedit, open **Settings → Instagram** and press **Add Meta app…**. Paste the App ID and App secret. They stay
   in the Mac's Keychain.
2. Press **Connect Instagram**. Your browser opens. If it says **Switching accounts**, press **Continue**: you sign
   in with your own profile, not as the Page.
3. If it asks **Continue as…?**, press **Edit settings**, not *Continue*. *Continue* repeats the old choice.
4. **Pages:** choose **Opt in to current Pages only**, tick your Page, and press **Continue**.
5. **Instagram accounts:** choose **Opt in to current Instagram accounts only**, tick your account, and press
   **Continue**.
6. Leave all permissions on (`instagram_basic`, `instagram_content_publish`, `pages_show_list`,
   `pages_read_engagement`) and press **Save**.
7. Go back to RECedit. It says **Instagram is connected**.

## Publish a Reel

1. Open a project, choose the **Publish** tab, tick Instagram and press the arrow beside it.
2. Check the caption. It starts with the project's title, description and first five tags. A change here is only
   for Instagram.
3. The cover is the first picture. To use another one, move the playhead there and press **Use the picture at the
   playhead**.
4. Press **Check before uploading**, look at everything that goes out, and press **Upload to Instagram**. The Reel is
   public at once. You can keep working, but leave RECedit open. You can cancel until Instagram has prepared the video.

A message with the link appears when the Reel is there. The project keeps that link and hides the tick of
Instagram, so that it is not published twice by mistake. **⋯ → Publish again…** still makes a second Reel. AI clients
(MCP) can write the caption but cannot publish.

## What Instagram accepts

| | Limit |
| --- | --- |
| Length | 3 seconds to 15 minutes |
| File | MP4 or MOV, up to 300 MB |
| Picture | Up to 1920 pixels wide, 23 to 60 frames per second, 9:16 is best |
| Caption | 2,200 characters, 30 hashtags, 20 @-mentions |
| Cover | A frame of the video. Your own picture would need a public web address |
| Posts | 100 in 24 hours |

- RECedit lowers the size, frame rate or bitrate by itself when a video would not fit.
- **No private upload** was found in Meta's documentation. Treat every upload as a public post.
- **No scheduling** was found either. A Reel goes out when you press the button.

## When something goes wrong

| Problem | What to do |
| --- | --- |
| **Page** is missing in Edit profile | The account may still be personal: **Settings → Account type and tools → Switch to professional account**. Then connect it from Facebook, as in part 2. |
| Your Page is not in the list | Sign in with the Facebook account that has full control of the Page. |
| Instagram cannot be connected | It may belong to another business portfolio. It can be in only one, the same as the Page. |
| **Create App** does not open | Finish the developer registration first (part 3, step 1). |
| “Facebook showed RECedit no Page” | Connect again, press **Edit settings**, and tick the Page and the Instagram account yourself (part 4). If you did and it still says this, press **Connect Instagram** once more. |
| “The Page was found, but not its Instagram account” | Connect Instagram to the Page (part 2), and tick the Instagram account too (part 4). |
| The browser never asks for a Page | Facebook remembers the old answer. With your own profile, open **Settings → Business integrations** and remove your Meta app there. The Page and Instagram stay. Then connect again. |
| “Facebook had already used this sign-in” | Press **Connect Instagram** again. Every try gets a new code. |
| You showed the App secret to someone | Reset it under **Settings → Basic**. |

## Not certain yet

These need a try with a real account:

- Whether everybody sees a Reel sent in Development mode. Meta says that only people with a role in the app see such
  posts, but the first Reel sent this way was liked and commented on by other people. If nobody sees yours, switch
  the app to **Live**, which may ask for more, such as a privacy policy address.
- How long the connection lasts. RECedit keeps the Page's token, which should have no end date. When Meta ends it,
  RECedit asks you to connect again.

## Sources

Read on 2 January 2027:
[publishing](https://developers.facebook.com/documentation/instagram-platform/content-publishing.md),
[limits](https://developers.facebook.com/documentation/instagram-platform/instagram-graph-api/reference/ig-user/media.md),
[access](https://developers.facebook.com/documentation/instagram-platform/overview.md),
[making the app](https://developers.facebook.com/documentation/instagram-platform/create-an-instagram-app.md),
[app modes](https://developers.facebook.com/docs/development/build-and-test/app-modes/),
[connecting a Page](https://www.facebook.com/business/help/898752960195806). Part 1 was not checked against a
Meta help page.
