import Shot,{Crop} from './Shot';
import SiteNav from './SiteNav';
import StudioTour from './StudioTour';
import ToolBrowser from './ToolBrowser';
import PlatformLogos,{allPlatforms} from './PlatformLogos';
import {basePath,description,developer,download,github,release,siteUrl} from './site.mjs';

// The Flutter web app is deployed beside this page, so it needs a plain link, not next/link.
const appUrl=basePath+'/app/';
const jsonLd={'@context':'https://schema.org','@type':'SoftwareApplication',name:'RECedit',description,url:siteUrl+'/',image:siteUrl+'/share.jpg',screenshot:siteUrl+'/shots/editor.webp',applicationCategory:'MultimediaApplication',operatingSystem:'macOS, Android, Web browser',softwareVersion:release,isAccessibleForFree:true,offers:{'@type':'Offer',price:'0',priceCurrency:'USD'},sameAs:github};

// Canvas size, then the screen and camera boxes [x, y, width, height] of the app's built-in layouts.
const formats=[
  ['Tutorials','16:9',1920,1080,[6,8,1632,1064],[1646,810,262,262],'Show your screen, keep your face in the corner and talk people through it.',['youtube','linkedin']],
  ['Full-length videos','16:9',1920,1080,[0,0,1920,1080],[1590,750,300,300],'Record a whole lesson, demo or walkthrough, then cut the pauses and mistakes.',['youtube','facebook']],
  ['Reels & Shorts','9:16',1080,1920,[24,40,1032,1180],[24,1244,1032,616],'Stack your screen above your camera and fill a phone from edge to edge.',['instagram','youtubeshorts','facebook']],
  ['Social posts','1:1 or 4:5',1080,1080,[24,24,1032,680],[24,728,1032,328],'Turn one good moment into a square or portrait clip for the feed.',['instagram','linkedin','facebook','x']]
];
const box=([x,y,w,h],width,height)=>({left:x/width*100+'%',top:y/height*100+'%',width:w/width*100+'%',height:h/height*100+'%'});

const facts=[
  ['Free','Open source under the MIT licence, with no account'],
  ['Local','Recordings and exports stay on your device, unless you upload them'],
  ['Three places','Your Mac, your browser and Android'],
  ['Undoable','Edits never change the original recording'],
];

const extras=[
  ['Teleprompter','Write a script, set the text size and speed, and read it over the preview. It stays out of the recording.'],
  ['Separate sources','Screen, camera and microphone are recorded as their own tracks, so you can rearrange them later.'],
  ['Shortcuts','Split, mark in and out, undo and export without leaving the keyboard.'],
];

// Crop name, title, text and alternative text of the three steps of publishing.
const publishing=[
  ['publish-choose','Tick where it goes','One platform or all three. Nothing is ticked for you, and RECedit shows where the video already is, with its link.','Publish tab with YouTube, Instagram and LinkedIn ticked and a YouTube video scheduled'],
  ['publish-check','See what goes out','The picture, every word and who can see it, for each platform, before anything leaves your Mac.','Check page with the cover, caption and size of an Instagram Reel'],
  ['publish-running','Keep working','The uploads run side by side in the background. When one is done, a message brings you its link.','YouTube at 64 percent, Instagram at 38 percent and LinkedIn waiting for its turn'],
];

const publishingMore=[
  ['Words for each place','A title and tags for YouTube, a caption for Instagram, a post for LinkedIn. Each starts from your project and changes on its own.'],
  ['Now, later or only you','Keep a YouTube video private, make it public at once, or choose the day and time. A Reel and a LinkedIn post appear at once.'],
  ['Your accounts, no middleman','Your Mac talks straight to each platform. There is no RECedit server, and the keys stay in your Keychain.'],
];

const questions=[
  ['Is RECedit really free?','Yes. It is open source under the MIT licence. There is no account, subscription or watermark.'],
  ['Where do my recordings go?','They stay with you. On a Mac they are in the app’s library, or in a folder you choose. In the browser they are in the browser’s own storage, so clearing site data removes them: export anything you want to keep. The Mac app can also send a finished video to your own YouTube channel or Instagram account, and soon to LinkedIn, only when you connect it and press the button.'],
  ['Which browser should I use?','A desktop browser such as Chrome or Edge. You get MP4 when the browser can encode H.264 and AAC at the size you choose, and WebM otherwise.'],
  ['Why does macOS block the first launch?','The Mac app is not notarized by Apple yet. Open System Settings → Privacy & Security and choose Open Anyway. You only do this once.'],
  ['Does an AI see my videos?','Not unless you connect one. MCP starts turned off and you choose the projects. A connected assistant can receive the still frames, transcripts and project details you allow, but never your raw recordings.'],
];

export default function Home(){return <>
<script type="application/ld+json" dangerouslySetInnerHTML={{__html:JSON.stringify(jsonLd).replace(/</g,'\\u003c')}}/>
<header>
  <a href="#" aria-label="RECedit home"><picture><source media="(prefers-color-scheme: dark)" srcSet="./Logo_for_dark.svg"/><img width="84" height="42" src="./logo_for_light.svg" alt="RECedit"/></picture></a>
  <SiteNav/>
  <a className="button start" href={appUrl}>Start recording</a>
</header>
<main>

<section className="hero">
  <small><i/> Free, open-source tutorial studio</small>
  <h1><span>Record.</span> <span>Edit.</span> <em>Publish.</em></h1>
  <div className="heroRow">
    <p>Your screen, camera and voice in one workspace. Cut tutorials, reels and shorts from the same recording, then send them to your channels.</p>
    <div className="heroActions">
      <a className="button start" href={appUrl}><svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="12" cy="12" r="10"/><circle cx="12" cy="12" r="4.5" fill="currentColor" stroke="none"/></svg>Start recording</a>
      <a className="button ghost" href="#download"><svg viewBox="0 0 24 24" aria-hidden="true"><path d="M12 3v12m-5-5 5 5 5-5M4 20h16"/></svg>Get the app</a>
      <p className="note">Record in Chrome or Edge on a computer,<br/>with nothing to install.</p>
    </div>
  </div>
  <div className="poster">
    <div className="rings" aria-hidden="true"/>
    <div className="frame"><Shot name="editor" alt="The RECedit editor in dark theme: project clips, a vertical video with a slide above the camera, layout controls and a two-track timeline" loading="eager" fetchPriority="high"/><p className="chat" aria-hidden="true">Cut the pauses and make it a reel</p><Crop name="notice" width={760} height={300} className="toast" alt="Message in the app: Your video is on YouTube, with its link"/></div>
    <div className="posterFoot"><p className="pitch">You’re the creator. <a href="#mcp">Edit with AI in RECedit. <span aria-hidden="true">↓</span></a></p><PlatformLogos names={allPlatforms} label="Make videos for these platforms" className="bubbles"/></div>
  </div>
  <dl className="facts">{facts.map(([name,text])=><div key={name}><dt>{name}</dt><dd>{text}</dd></div>)}</dl>
</section>

<section id="formats" className="block">
  <div className="intro"><div><small>What you can make</small><h2>Reels, shorts or the full lesson.</h2></div><p>Pick a layout, make your cut and export the file. Then upload it wherever your audience is, or publish it straight from the Mac app.</p></div>
  <div className="formatGrid" role="group" aria-label="Video formats" tabIndex="0">{formats.map(([title,ratio,width,height,screen,camera,body,names])=><article key={title}><div className="canvasStage" aria-hidden="true"><div className={width>height?'canvas wide':'canvas'} style={{aspectRatio:width+'/'+height}}><span style={box(screen,width,height)}/><span className="cam" style={box(camera,width,height)}/></div></div><h3>{title}</h3><b className="ratio">{ratio}</b><p>{body}</p><PlatformLogos names={names} label={title+' work well on'}/></article>)}</div>
</section>

<section id="studio" className="panel studio">
  <div className="intro"><div><small>Inside the studio</small><h2>From setup to export.</h2></div><p>Six steps, one window. Choose a step, then move closer to see how it works.</p></div>
  <StudioTour/>
</section>

<section id="publish" className="panel publish">
  <div className="intro"><div><small>New: the Publish tab</small><h2>One edit. Every feed.</h2></div><p>Finish the cut, then send it to YouTube, Instagram and LinkedIn from the editor. No export, no browser tabs, no copying the same text three times.</p></div>
  <ol className="publishSteps">{publishing.map(([file,title,body,alt])=><li key={file}><div className="sheet"><Crop name={file} width={680} height={1500} alt={alt}/>{file==='publish-running'&&<Crop name="notice" width={760} height={300} className="notice" alt="Message: Your video is on YouTube, with its link"/>}</div><h3>{title}</h3><p>{body}</p></li>)}</ol>
  <div className="extras">{publishingMore.map(([name,text])=><article key={name}><h3>{name}</h3><p>{text}</p></article>)}</div>
  <p className="fine">Mac app only. Version {release} uploads to YouTube and Instagram; the Publish tab and LinkedIn come with the next version. You connect each platform once, with a free app or client of your own: <a href={github+'/blob/HEAD/docs/YOUTUBE_SETUP.md'}>YouTube guide ↗</a> <a href={github+'/blob/HEAD/docs/INSTAGRAM_SETUP.md'}>Instagram guide ↗</a> <a href={github+'/blob/HEAD/docs/LINKEDIN_SETUP.md'}>LinkedIn guide ↗</a></p>
</section>

<section id="features" className="block">
  <div className="intro"><div><small>Made for tutorials</small><h2>One take. Many cuts.</h2></div><p>The original recording is never touched, so you can try a cut, undo it and try again.</p></div>
  <div className="bento">
    <article className="tile wide night"><div><h3>A timeline that keeps up</h3><p>Split a take, drag clips past each other and group the ones that belong together. Add tracks for overlays and music.</p></div><Crop name="timeline" width={2480} height={406} className="bleed" alt="Timeline with six overlay clips above a camera take"/></article>
    <article className="tile orange"><div><h3>Pauses, gone</h3><p>Find the silent parts, review them and cut them together.</p></div><Crop name="silence" width={624} height={956} className="peek" alt="Remove Silence panel with Conservative, Balanced and Aggressive presets"/></article>
    <article className="tile peach"><div><h3>Drag it into place</h3><p>Move and resize the camera right on the picture.</p></div><Crop name="frame" width={645} height={806} className="peek low" alt="Vertical video with resize handles around the camera"/></article>
    <article className="tile soft"><div><h3>Layouts to start from</h3><p>Use a built-in preset, or save your own for the next lesson.</p></div><Crop name="presets" width={900} height={656} className="peek side" alt="Layout presets, including Circular Webcam Overlay and Mobile Reels / Shorts"/></article>
    <article className="tile soft"><div><h3>Media in one place</h3><p>Sort recordings and imported clips into folders, then drop them at the playhead.</p></div><Crop name="assets" width={624} height={700} className="peek" alt="Asset folder with four short clips"/></article>
    <article className="tile orange"><div><h3>Words that travel</h3><p>Write the title, description and tags beside the edit. They go out with the video.</p></div><Crop name="publish-text" width={680} height={1320} className="peek" alt="YouTube card with its schedule, title, description and tags"/></article>
    <article className="tile night"><div><h3>Export on your terms</h3><p>Set the size, frame rate and quality, then render locally.</p></div><Crop name="export" width={1536} height={1464} className="peek side" alt="Export dialog set to 1080p, H.264 and 30 frames per second"/></article>
  </div>
  <div className="extras">{extras.map(([name,text])=><article key={name}><h3>{name}</h3><p>{text}</p></article>)}</div>
</section>

<section id="phone" className="panel phone">
  <div className="phoneText"><small>Phone camera</small><h2>Your phone is the camera.</h2><p>The camera in your pocket can be better than the one in your laptop. Use it in the Mac app, or in Chrome on your computer.</p>
    <ol><li><b>Choose “Use phone as camera”</b> on your computer to show a code.</li><li><b>Tap “Use as webcam”</b> in RECedit on your Android phone.</li><li><b>Scan the code once.</b> The phone’s picture becomes your camera.</li></ol>
    <p className="fine">The picture goes straight from the phone to the computer over your own network, encrypted. Switch between the front and back camera while you record.</p></div>
  <div className="phoneArt"><Crop name="sources" width={568} height={656} className="sources" alt="Recording sources with the Use phone as camera button"/><div className="handset" aria-hidden="true"><span className="lensDot"/><b className="live"><i/> LIVE</b><span className="person"/></div></div>
</section>

<section id="mcp" className="panel console">
  <div className="intro"><div><small>Model Context Protocol</small><h2>Edit by asking.</h2></div><p>MCP is an open standard that lets an AI assistant use the tools in another app. Connect one that supports it, such as Claude, and describe an edit in plain words. RECedit does the work on your timeline.</p></div>
  <ol className="steps"><li><h3>You ask</h3><p>“Find pauses longer than two seconds. Keep the time I spend typing. Show me the proposed cuts.”</p></li><li><h3>It uses RECedit’s tools</h3><p>The assistant checks for silence, looks at frames around each pause and prepares a list of cuts.</p></li><li><h3>You decide</h3><p>In Ask mode, nothing changes until you accept the proposal. Undo the whole batch in one step.</p></li></ol>
  <div className="connect"><div className="window"><Crop name="mcp" width={1480} height={1220} alt="MCP integration settings with the server turned off and three setup steps"/></div>
    <div><h3>You stay in control</h3><p>MCP is optional and starts turned off. You choose which projects an assistant can open and what it can do. Frames and webcam images need their own permission. It never gets your raw recordings, but the frames, transcripts and project details you allow are sent to the assistant you connect.</p>
    <h3>How to connect</h3><p>Turn it on in Settings → MCP integration. On a Mac, your client connects on the same computer with a private token. In the browser, run the small bridge and pair it with a one-time code. The app shows the exact steps.</p></div></div>
  <ToolBrowser/>
  <nav aria-label="MCP guides"><a href={github+'/blob/HEAD/docs/phase_6/README.md'}>Mac connection guide ↗</a><a href={github+'/blob/HEAD/MCP_EXAMPLES.md'}>Editing prompts ↗</a><a href={github+'/blob/HEAD/MCP_TOOLS.md'}>Schemas & examples ↗</a></nav>
</section>

<section id="download" className="block">
  <div className="intro"><div><small>Version {release}</small><h2>Pick your studio.</h2></div><p>Start in the browser now, or install the app for the full recording setup.</p></div>
  <div className="downloads">
    <article className="tile orange"><h3>Browser</h3><p>Nothing to install. Record and edit in Chrome or Edge on a computer.</p><a className="button" href={appUrl}>Start recording</a></article>
    <article className="tile night"><h3>Mac</h3><p>macOS 14 or later, Apple silicon and Intel. On first launch, choose Open Anyway in Privacy & Security.</p><a className="button" href={download('macos.zip')}>Download for Mac <span>24 MB</span></a></article>
    <article className="tile soft"><h3>Android</h3><p>Android 8 or later. Record and edit on the device, or make it the camera for your computer.</p><a className="button" href={download('android.apk')}>Download APK <span>62 MB</span></a></article>
  </div>
</section>

<section className="block faq"><h2>Good to know.</h2><div>{questions.map(([question,answer])=><details key={question}><summary>{question}</summary><p>{answer}</p></details>)}</div></section>

<section className="panel source"><div className="rings" aria-hidden="true"/><small>Open source</small><h2>Your next lesson starts here.</h2><div className="actions"><a className="button" href={appUrl}>Start recording</a><a className="button ghost" href={github}>Explore on GitHub ↗</a></div></section>

<section className="maker"><div><small>Made by</small><h2>Navneet Prajapati</h2><p>RECedit is designed and built by one developer.</p></div><a className="button" href={developer}>About the developer <span aria-hidden="true">↗</span></a></section>
</main>
<footer><span>RECedit</span><p>Platform names and logos belong to their owners. RECedit is not affiliated with them.</p><a href={developer}>Developer ↗</a><a href={github}>GitHub ↗</a><a href="#">Back to top ↑</a></footer></>}
