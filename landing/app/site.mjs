// Read at build time. "/" and "" both mean the site sits at the domain root.
const path=(process.env.PAGES_BASE_PATH||'').trim().replace(/^\/+|\/+$/g,'');
export const basePath=path?'/'+path:'';

// The full public URL. It already includes the base path, so never add basePath to it.
// Always https: GitHub Pages reports http until Enforce HTTPS is on.
export const siteUrl=(process.env.SITE_URL||'').trim().replace(/\/+$/,'').replace(/^http:/,'https:')||'https://recedit.xyz';

export const github='https://github.com/navneetprajapati26/rec-edit';
export const developer='https://navneet.asyncapps.com/';
export const description='Record your screen, camera and voice, cut the take on a timeline and publish tutorials, full-length videos, reels and shorts. Free, open-source studio for macOS, Android and the browser.';

// The download buttons use this version. Raise it, and check the sizes on the page, after each release.
export const release='1.5.0';
export const download=file=>`${github}/releases/download/v${release}/RECedit-${release}-${file}`;
