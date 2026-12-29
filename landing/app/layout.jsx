import './style.css';
import {basePath,description,siteUrl} from './site.mjs';

const title='RECedit — Free tutorial recorder and video editor';
const image={url:siteUrl+'/og.jpg',width:1200,height:630,alt:'RECedit — Record it. Edit it. The timeline editor with a vertical tutorial open.'};

export const metadata={
  metadataBase:new URL(siteUrl+'/'),
  title,
  description,
  alternates:{canonical:siteUrl+'/'},
  openGraph:{type:'website',siteName:'RECedit',url:siteUrl+'/',title,description,images:[image]},
  twitter:{card:'summary_large_image',title,description,images:[image]},
  // Icon paths get neither metadataBase nor basePath from Next.
  icons:{icon:[{url:basePath+'/favicon.png',sizes:'16x16',type:'image/png'},{url:basePath+'/icon-192.png',sizes:'192x192',type:'image/png'}],apple:basePath+'/icon-192.png'},
};
export default function Layout({children}) {return <html lang="en"><body>{children}</body></html>}
