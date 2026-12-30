import {Inter} from 'next/font/google';
import './style.css';
import {basePath,description,siteUrl} from './site.mjs';

// The same family as the Flutter app; Next serves it from the site itself.
const inter=Inter({subsets:['latin'],variable:'--font-inter'});

const title='RECedit — Free tutorial recorder and video editor';
const image={url:siteUrl+'/share.jpg',type:'image/jpeg',width:1200,height:630,alt:'RECedit logo and the words Record it. Edit it. above the timeline editor.'};

export const metadata={
  metadataBase:new URL(siteUrl+'/'),
  title,
  description,
  alternates:{canonical:siteUrl+'/'},
  openGraph:{type:'website',siteName:'RECedit',url:siteUrl+'/',title,description,images:[image]},
  twitter:{card:'summary_large_image',title,description,images:[image]},
  // Icon paths get neither metadataBase nor basePath from Next.
  icons:{icon:[{url:basePath+'/favicon.png',sizes:'64x64',type:'image/png'},{url:basePath+'/icon-192.png',sizes:'192x192',type:'image/png'}],apple:basePath+'/icon-192.png'},
};
export default function Layout({children}) {return <html lang="en" className={inter.variable}><body>{children}</body></html>}
