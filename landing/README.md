# RECedit website

The public landing page for RECedit, built with Next.js. It is always exported as
static files, so there is no server to run and no `npm start`.

- Landing page: https://recedit.xyz/
- Web app: https://recedit.xyz/app/ (the Flutter project in the [repository root](../README.md))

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
| `PAGES_BASE_PATH` | Path the site is served under. Leave empty at a domain root. | empty |
| `SITE_URL` | Full public URL including the path, used for canonical, social and sitemap links. `http` becomes `https`. Defaults to the custom domain. | `https://recedit.xyz` |

```sh
SITE_URL=https://recedit.xyz npm run build
```

## Deployment

A push to `master` runs [pages.yml](../.github/workflows/pages.yml). It builds this
page and the Flutter app, puts the app in `app/`, and publishes both through the
`web-build` branch. The workflow takes both settings from the repository's GitHub Pages configuration. Do not edit `web-build`
by hand, and do not add a page or folder named `app` to the export: that path is
reserved for the Flutter app.

## Custom domain

`recedit.xyz` is set in the GitHub Pages settings. Its DNS is at Spaceship: four `A`
records on `@` to GitHub Pages (185.199.108.153 to 185.199.111.153) and a `www`
`CNAME` to `navneetprajapati26.github.io`. Keep Enforce HTTPS on, because browser
recording needs it. After changing the domain, run the workflow again so the site is
built for the new path.

Browser recordings belong to the site origin: those made on the old GitHub address do
not appear on this domain.

More detail: [DEVELOPMENT.md](DEVELOPMENT.md) and [CHANGELOG.md](CHANGELOG.md).
