// Read at build time. "/" and "" both mean the site sits at the domain root.
const path=(process.env.PAGES_BASE_PATH||'').trim().replace(/^\/+|\/+$/g,'');
export const basePath=path?'/'+path:'';

// The full public URL. It already includes the base path, so never add basePath to it.
export const siteUrl=(process.env.SITE_URL||'').trim().replace(/\/+$/,'')||'https://navneetprajapati26.github.io/rec-edit';

export const github='https://github.com/navneetprajapati26/rec-edit';
export const description='Record your screen, camera and voice, cut the take on a timeline and export tutorials, full-length videos, reels and shorts. Free, open-source studio for macOS and the browser.';
