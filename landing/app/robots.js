import {siteUrl} from './site.mjs';

// Crawlers read robots.txt only at a domain root, so this takes effect with a custom domain.
export const dynamic='force-static';
export default function robots(){return {rules:{userAgent:'*',allow:'/'},sitemap:siteUrl+'/sitemap.xml'}}
