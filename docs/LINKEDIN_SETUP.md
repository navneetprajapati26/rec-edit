# Post to LinkedIn: setup

> **Status (2 January 2027):** works. A real account was connected and a first video was posted from the Mac app.
> It is merged, but not in a released version yet (newest: v1.4.0).

You do this once, and it is free. It works in the Mac app only, and for your **own profile**, not for a company Page.
The app shows the same steps in **Settings → LinkedIn**.

RECedit has no server. Your Mac sends the video straight to LinkedIn, and LinkedIn wants to know which app is
asking. So you make a small "app" in your own LinkedIn account.

LinkedIn changes its menus often, so a name can differ a little from this guide.

## Part 1: have a LinkedIn Page

LinkedIn asks for a Page when you make an app. It only says who the app belongs to. Your videos go to your own
profile, not to this Page. Skip this part if you already manage a Page.

1. On a computer, sign in to <https://www.linkedin.com> and click **For Business** at the top right.
2. Click **Create a Company Page** and choose **Company**.
3. Type a name, for example the name of your channel, and fill in the fields marked as needed.
4. Tick the box that says you may act for this Page, and press **Create page**.

You are now the Page's super admin, which part 2 needs. An app stays with its Page for good, so choose the right one.

## Part 2: make the LinkedIn app

1. Open <https://www.linkedin.com/developers/apps/new>, with the same LinkedIn account.
2. **App name:** for example `My Video Uploader`.
3. **LinkedIn Page:** type the name of your Page and choose it.
4. **Privacy policy URL:** leave it empty if the form allows that. Otherwise give the address of a page of your own.
5. **App logo:** upload any square picture, for example your channel's.
6. Accept the terms and press **Create app**.

Then connect the app to the Page:

1. In the app, open **Settings** and press **Verify** next to the Page.
2. Press **Generate URL**, then **Copy URL**, and open that address in your browser.
3. Approve it. The address works for 30 days.

Then add the two permissions. Open **Products** and request both:

| Product | Why RECedit needs it |
| --- | --- |
| **Share on LinkedIn** | To post a video to your profile (`w_member_social`) |
| **Sign In with LinkedIn using OpenID Connect** | To know whose profile it is, and to show your name (`openid`, `profile`) |

LinkedIn calls both open to all developers. Do not request any other product: company Pages and advertising need a
review.

**Check this before you go on:** open **Auth**, refresh the page and look at **OAuth 2.0 scopes**. All three must be there:
`openid`, `profile` and `w_member_social`. If you see only `w_member_social`, the second product is missing and the
sign-in will fail.

## Part 3: allow RECedit's address

After you sign in, LinkedIn sends your browser back to RECedit on the same Mac.

1. In the app, open **Auth** and find **Authorized redirect URLs for your app**.
2. Press the pencil, then **Add redirect URL**, and type exactly this, with the last slash:

   ```text
   http://localhost:47811/
   ```

3. Press **Update**.

LinkedIn's documentation asks for an `https` address, but this one worked on 2 January 2027.

The **Client ID** and **Client Secret** are on the same **Auth** page. Treat the secret like a password: never put it
in a chat, a screenshot or this repository. RECedit asks for both in a Mac window and keeps them in the Keychain.

## Part 4: connect RECedit

1. Open <https://www.linkedin.com/developers/apps>, your app, and then **Auth**.
2. In RECedit, open **Settings → LinkedIn** and press **Add LinkedIn app…**. Paste the **Client ID** and the
   **Client Secret**, and press **Save**.
3. Press **Connect LinkedIn**. Your browser opens. Sign in and press **Allow**.
4. Go back to RECedit. It says **LinkedIn is connected**, with your name and the day the connection ends.

## Posting a video

1. Open the project, choose the **Publish** tab, tick LinkedIn and press the arrow beside it.
2. Check the title and the text, and choose who can see it: anyone, or your connections only. A change here is only
   for LinkedIn.
3. Press **Check before uploading**, look at everything that goes out, and press **Upload to LinkedIn**. RECedit makes
   the video, sends it, waits until LinkedIn has prepared it, and then posts it. You can keep working meanwhile, but
   leave RECedit open. A message with the link appears when it is done.

- Nothing is on LinkedIn before the last step, and **Cancel** works until then.
- The project's own thumbnail goes along. If LinkedIn does not take it, the video is posted without it and RECedit
  says so.
- Words with `#` become real hashtags. Mentions with `@` stay plain text.
- Afterwards the card shows the link, and LinkedIn has no tick any more. **Post again…** is in its **⋯** menu.

## What LinkedIn accepts

| | Limit |
| --- | --- |
| Length | 3 seconds to 30 minutes for apps. LinkedIn's help page says 15 minutes, so RECedit uses 15 |
| File | MP4, 75 KB to 500 MB |
| Picture | Up to 4096 × 2304, and no side more than 2.4 times the other |
| Text | 3,000 characters in LinkedIn's own editor. The documentation for apps gives no number |
| Posts | 150 requests a day for one person, given for LinkedIn's older way of posting |
| Connection | Ends after 60 days. Then you connect again |

- **No drafts:** an app can only make a published post.
- **No scheduling** was found in the documentation. A post goes out when you press the button.

## When something goes wrong

| Problem | What to do |
| --- | --- |
| LinkedIn does not let you create a Page | Read the reason it shows. New accounts can be limited. Ask somebody who manages a Page to approve your app instead: send them the address from **Verify**. |
| Your Page is not found in the form | Paste the full address of the Page instead of its name. |
| **Verify** was refused or the address is too old | Press **Generate URL** again. The person who opens it must be a super admin of the Page. |
| The browser shows “Bummer, something went wrong. In five seconds, you will be redirected to: localhost” | The address is right, but a permission is missing. Look at **Auth → OAuth 2.0 scopes**. If `openid` and `profile` are not there, open **Products**, press **Request access** next to **Sign In with LinkedIn using OpenID Connect**, refresh **Auth**, and press **Connect LinkedIn** again. You need not enter the Client ID and Secret again. |
| RECedit says “LinkedIn refused the sign-in (…)” | The reason is in the brackets. If it is about a scope, do the same as in the line above. |
| `w_member_social` is missing under **Auth** | Open **Products** and look whether **Share on LinkedIn** was added. |
| “The redirect_uri does not match” | The address in part 3 must be the same, letter for letter, with the last slash. |
| RECedit says that another program uses the address | LinkedIn allows only this one address. Close the other program, or restart the Mac. |
| The connection has ended | Press **Connect LinkedIn** again. Your LinkedIn app stays as it is. |
| “The connection broke while posting” | Look at your profile first. RECedit cannot ask LinkedIn whether the post was made, so it does not try again by itself. |
| You showed the Client Secret to someone | Make a new one on the **Auth** page. In RECedit press **Disconnect**, then **Change LinkedIn app…**. |

## Not certain yet

- LinkedIn has a sign-in made for desktop apps, without a secret, but turns it on only through a LinkedIn contact.
- Whether LinkedIn lets an app like this ask if the video is ready. If not, RECedit tries to post for some minutes.
- Whether **My connections only** works. The newer documentation shows only public posts.
- Whether LinkedIn takes every thumbnail. Its size limit was not found.
- Whether the form insists on a privacy policy address.

## Sources

Read on 2 January 2027:
[making an app](https://www.linkedin.com/help/linkedin/answer/a1667239),
[connecting it to a Page](https://www.linkedin.com/help/linkedin/answer/a1665329),
[making a Page](https://www.linkedin.com/help/linkedin/answer/a543852),
[permissions](https://learn.microsoft.com/en-us/linkedin/shared/authentication/getting-access),
[sign-in](https://learn.microsoft.com/en-us/linkedin/shared/authentication/authorization-code-flow),
[sign-in for desktop apps](https://learn.microsoft.com/en-us/linkedin/shared/authentication/authorization-code-flow-native),
[sending a video](https://learn.microsoft.com/en-us/linkedin/marketing/community-management/shares/videos-api),
[posting](https://learn.microsoft.com/en-us/linkedin/marketing/community-management/shares/posts-api),
[daily limit](https://learn.microsoft.com/en-us/linkedin/consumer/integrations/self-serve/share-on-linkedin),
[15 minutes](https://www.linkedin.com/help/linkedin/answer/a548372). The names of some buttons on the **Auth** and **Products**
pages were not checked against a LinkedIn help page.
