import StudioStage from './StudioStage';
import ToolBrowser from './ToolBrowser';
import {basePath,description,github,siteUrl} from './site.mjs';

// The Flutter web app is deployed beside this page, so it needs a plain link, not next/link.
const appUrl=basePath+'/app/';
const jsonLd={'@context':'https://schema.org','@type':'SoftwareApplication',name:'RECedit',description,url:siteUrl+'/',image:siteUrl+'/og.jpg',applicationCategory:'MultimediaApplication',operatingSystem:'macOS, Web browser',isAccessibleForFree:true,offers:{'@type':'Offer',price:'0',priceCurrency:'USD'},sameAs:github};
const views = [
  ['Recording setup','Frame the lesson.', 'Arrange the screen and camera, select a microphone, and preview your tutorial layout before recording.', 'workspace.jpg',1440,873],
  ['Timeline editor','Cut your tutorial.', 'Trim clips on the timeline and preview how your slides and camera fit together in a vertical video.', 'editor.webp',2940,1858],
  ['Recording library','Pick up where you left off.', 'Find your recordings, reopen a project, and keep the original footage while you trim and export your edit.', 'library.jpg',1440,873]
];
export default function Home(){return <>
<script type="application/ld+json" dangerouslySetInnerHTML={{__html:JSON.stringify(jsonLd).replace(/</g,'\\u003c')}}/>
<header><a href="#" aria-label="RECedit home"><picture><source media="(prefers-color-scheme: dark)" srcSet="./Logo_for_dark.svg"/><img width="84" height="42" src="./logo_for_light.svg" alt="RECedit"/></picture></a><nav><a href="#studio">Studio</a><a href="#mcp">MCP tools</a><a href={github}>GitHub ↗</a></nav><a className="button start" href={appUrl}>Start recording</a></header>
<main><section className="hero"><div className="copy"><small><i/> Open-source tutorial studio</small><h1>Record it.<br/><em>Edit it.</em></h1><p>Your screen, camera, and voice in one workspace. Make the cut and export your next tutorial.</p><div className="actions"><a className="button start" href={appUrl}>Start recording</a><a className="button ghost" href="#studio">Explore the studio <span>↓</span></a></div><p className="note">Runs in a desktop browser such as Chrome or Edge, with nothing to install. Or build it on your Mac.</p></div><div className="poster" aria-hidden="true"><div className="rings"/><div className="frame"><div className="rec">● REC</div><div className="play">▶</div><div className="track">{Array.from({length:48},(_,i)=><b key={i} style={{height:(10+Math.abs(Math.sin(i*2.3)*Math.cos(i*.24))*52)+'px'}}/>)}</div></div></div></section>
<div id="studio">{views.slice(0,2).map(view=><StudioStage key={view[3]} view={view}/>)}{views.slice(2).map(([label,title,body,file,width,height])=><section className="feature" key={file}><div><small>{label}</small><h2>{title}</h2><p>{body}</p></div><a href={'./'+file} aria-label={'View full-size '+label}><img src={'./'+file} width={width} height={height} loading="lazy" alt={'RECedit — '+label}/></a></section>)}</div>
<section className="workbench"><small>Inside the workbench</small><h2>One take. Many cuts.</h2><div className="grid">{[
['Layered capture','Record a display, an application window or, on the web, a browser tab alongside your webcam and microphone. Each source stays separate for editing. On macOS they also share one clock.'],
['Layouts & presets','Start with a 1080p tutorial canvas. Fit the screen, crop the camera, round the corners and save the arrangement. Switch to a vertical or square canvas for shorter lessons.'],
['Multi-clip timeline','Split a take, remove a section or group clips to move them together. Adjust microphone levels while preserving the source recording.'],
['Reusable assets','Organize recordings and imported video in project folders. Reserve a visual slot for a script beat, copy its prompt and bring the finished clip back into the edit.'],
['Local library','Keep projects on your Mac or in a library you choose. On the web they stay in browser storage by default, so clearing site data removes them. Reopen legacy flattened recordings for timeline cuts, audio edits and export.'],
['MP4 export','Preview the retained sections, then render the edited layout and synchronized sound on your device. On the web you get MP4 when the browser can encode H.264 and AAC at the size you choose, and WebM otherwise.']
].map(([heading,body])=><article key={heading}><h3>{heading}</h3><p>{body}</p></article>)}</div></section>
<section id="mcp" className="console"><small>Model Context Protocol</small><h2>Edit with a local client.</h2><p>Connect an MCP client to RECedit to inspect a timeline, compare frames or propose a batch of edits. The optional server starts disabled. Enable it in RECedit, connect over loopback with a bearer token and choose which projects the client can access. In the browser, run the small Dart bridge from the repository on your computer and pair it with a one-time code. The app shows the exact command in Settings → MCP integration.</p>
<blockquote>“Find pauses longer than two seconds. Keep the time I spend typing. Show me the proposed cuts.”</blockquote>
<p>The client can request silence analysis and sample frames around each pause. Image extraction and webcam access require their own permissions. In Ask mode, review the proposal in RECedit before applying it. Undo the accepted batch in one step.</p>
<ToolBrowser/><nav><a href={github+'/blob/HEAD/docs/phase_6/README.md'}>Mac connection guide ↗</a><a href={github+'/blob/HEAD/MCP_EXAMPLES.md'}>Editing prompts ↗</a><a href={github+'/blob/HEAD/MCP_TOOLS.md'}>Schemas & examples ↗</a></nav></section>
<section className="source"><small>Open source</small><h2>Inside RECedit.</h2><p>Explore the Flutter workspace, follow a recording into the native Swift media pipeline or the JavaScript browser engine, or build the studio on your Mac.</p><a className="button" href={github}>Explore on GitHub ↗</a></section></main><footer>RECedit <a href="#">Back to top ↑</a></footer></>}
