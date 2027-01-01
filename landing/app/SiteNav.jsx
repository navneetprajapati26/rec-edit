'use client';
import {useEffect,useRef,useState} from 'react';

const links=[['#studio','Studio'],['#features','Features'],['#youtube','YouTube'],['#phone','Phone camera'],['#mcp','Edit with AI'],['#download','Download']];

// On wide screens the links sit in the header. On narrow ones the button opens them as a menu.
export default function SiteNav(){
  const [open,setOpen]=useState(false);
  const button=useRef(null);
  const nav=useRef(null);
  useEffect(()=>{
    if(!open)return;
    const onKey=event=>{if(event.key==='Escape'){setOpen(false);button.current.focus()}};
    const onPress=event=>{if(!nav.current.contains(event.target)&&!button.current.contains(event.target))setOpen(false)};
    document.addEventListener('keydown',onKey);
    document.addEventListener('pointerdown',onPress);
    return()=>{document.removeEventListener('keydown',onKey);document.removeEventListener('pointerdown',onPress)};
  },[open]);
  return <>
    <button ref={button} type="button" className="menuButton" aria-label="Menu" aria-expanded={open} aria-controls="site-nav" onClick={()=>setOpen(!open)}><span/><span/></button>
    <nav ref={nav} id="site-nav" aria-label="Main" className={open?'open':undefined}>{links.map(([href,label])=><a key={href} href={href} onClick={()=>setOpen(false)}>{label}</a>)}</nav>
  </>;
}
