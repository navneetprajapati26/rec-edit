'use client';
import {useState} from 'react';

const details = {
  'workspace.jpg': [
    ['Whole workspace', 'Choose a capture source and check the composition before starting a take.', '50% 50%'],
    ['Device inputs', 'Select the camera, microphone and display for this recording.', '0% 27%'],
    ['Layout presets', 'Set the canvas size, corner radius and background around your sources.', '100% 19%'],
  ],
  'editor.webp': [
    ['Whole workspace', 'Review your assets, portrait preview and layered timeline together.', '50% 50%'],
    ['Program monitor', 'See how the slide and camera share a vertical frame.', '55% 29%'],
    ['Timeline', 'Follow the overlay clips and camera take against the same playhead.', '43% 98%'],
  ],
};

export default function StudioStage({view}){
  const [focus,setFocus]=useState(0);
  const [label,title,body,file,width,height]=view;
  const options=details[file];
  return <section className={'studioStage '+(file==='editor.webp'?'cut':'capture')}>
    <div className="stageIntro"><div><small>{label}</small><h2>{title}</h2></div><p>{body}</p></div>
    <div className="stageDeck"><div className="stageBar"><strong>{label} preview</strong><a href={'./'+file}>Full size ↗</a></div>
      <div className="lens"><img src={'./'+file} width={width} height={height} loading="lazy" alt={'RECedit '+label+' — '+options[focus][0]} style={{transformOrigin:options[focus][2],transform:'scale('+(focus?2.3:1)+')'}}/></div>
      <div className="stageControls" aria-label={'Explore '+label}>{options.map(([name],index)=><button key={name} type="button" aria-pressed={focus===index} onClick={()=>setFocus(index)}>{name}</button>)}</div>
      <p className="stageCaption" aria-live="polite">{options[focus][1]}</p>
    </div></section>;
}
