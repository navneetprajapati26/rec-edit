# RECedit website

The public landing page for RECedit, built with Next.js. It is always exported as
static files, so there is no server to run and no `npm start`.

- Landing page: https://navneetprajapati26.github.io/rec-edit/
- Web app: https://navneetprajapati26.github.io/rec-edit/app/ (the Flutter project in the [repository root](../README.md))

## Run locally

Run these inside `landing/`:

```sh
npm ci
npm run dev     # http://localhost:3000
npm run build   # static files in out/
```

This serves only the landing page. The Start recording buttons link to `app/`,
which gives a 404 locally: the Flutter app is added only when the site is
deployed.

## Build settings

| Variable | Meaning | On GitHub Pages |
| --- | --- | --- |
| `PAGES_BASE_PATH` | Path the site is served under. Leave empty at a domain root. | `/rec-edit` |
| `SITE_URL` | Full public URL including the path, used for canonical, social and sitemap links. Defaults to the GitHub Pages address. | `https://navneetprajapati26.github.io/rec-edit` |

```sh
PAGES_BASE_PATH=/rec-edit SITE_URL=https://navneetprajapati26.github.io/rec-edit npm run build
```

## Deployment

A push to `master` runs [pages.yml](../.github/workflows/pages.yml). It builds this
page and the Flutter app, puts the app in `app/`, and publishes both through the
`web-build` branch. The workflow takes both settings from the repository's GitHub Pages configuration. Do not edit `web-build`
by hand, and do not add a page or folder named `app` to the export: that path is
reserved for the Flutter app.

## Moving to a custom domain

The domain is not set up yet. Set it in the GitHub Pages settings, wait for the
certificate and turn on Enforce HTTPS. Then run the workflow again so it builds with
the new path and an `https` address. For a build by hand at
a domain root, leave `PAGES_BASE_PATH` empty and set `SITE_URL` to the new address.
Also update the addresses written in the README files.

`robots.txt` starts to work only then, because crawlers read it only at a domain
root. Browser recordings belong to the site origin: a new domain will not show recordings made
on the old one, so users must export them first.

More detail: [DEVELOPMENT.md](DEVELOPMENT.md) and [CHANGELOG.md](CHANGELOG.md).
