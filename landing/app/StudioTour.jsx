'use client';
import {useState} from 'react';
import Shot from './Shot';

// Each step: screenshot, button label, title, text and its close-ups [label, caption, zoom origin].
const steps=[
  ['setup','Set up','Frame the lesson.','Pick a screen or window, a camera and a microphone. The canvas shows where each one will sit before you record.',[
    ['Sources','Choose the camera, microphone, display or window, or bring in your phone.','0% 70%'],
    ['Layout','Start from a preset, then change the canvas size and the background.','100% 24%']]],
  ['editor','Edit','Cut your take.','Your media, the finished frame and every track share one workspace. Split, move and group clips against the same playhead.',[
    ['Assets','Clips live in project folders. Add one at the playhead or to the end.','0% 32%'],
    ['Preview','See the slide and the camera together, just as they will export.','47% 26%'],
    ['Timeline','Overlay clips sit above the camera take. Mute, lock or hide any track.','62% 100%']]],
  ['silence','Tighten','Lose the pauses.','Choose how strict to be, then set how much breathing room stays around your words. The analysis runs on your device.',[
    ['Controls','Three starting points, and a slider for each value behind them.','100% 24%']]],
  ['project','Arrange','Place everything.','Drag the camera on the canvas or type exact numbers. Keep the thumbnail, title and description with the project.',[
    ['Camera frame','Eight handles on the picture, and exact position and size beside it.','66% 42%'],
    ['Video details','Copy the title and description when you upload.','0% 24%']]],
  ['export','Export','Take the file.','Choose the resolution, codec, frame rate and quality. The video renders on your device and saves where you want it.',[
    ['Settings','Check the source and the edited length before you render.','50% 72%']]],
  ['library','Come back','Pick it up later.','Every project stays in your own library, with its original footage untouched. Search, sort and star the ones you need.',[
    ['Projects','Each card shows its length, clips and assets.','16% 38%']]],
];

export default function StudioTour(){
  const [step,setStep]=useState(1);
  const [focus,setFocus]=useState(0);
  const open=index=>{setStep(index);setFocus(0);};
  return <div className="tour">
    <div className="tourSteps" role="group" aria-label="Studio steps">{steps.map(([file,label],index)=><button key={file} type="button" aria-pressed={index===step} onClick={()=>open(index)}><b>{index+1}</b>{label}</button>)}</div>
    {steps.map(([file,label,title,body,details],index)=>{
      const views=[['Whole window','','50% 50%'],...details];
      const active=index===step?focus:0;
      return <section key={file} hidden={index!==step}>
        <div className="tourText"><h3>{title}</h3><p>{body}</p></div>
        <div className="lens"><Shot name={file} alt={'RECedit in dark theme: '+label.toLowerCase()+' step'} style={{transformOrigin:views[active][2],transform:'scale('+(active?2:1)+')'}}/></div>
        <div className="tourBar"><div className="chips" role="group" aria-label={'Close-ups for '+label}>{views.map(([name],view)=><button key={name} type="button" aria-pressed={active===view} onClick={()=>setFocus(view)}>{name}</button>)}</div>
          <p aria-live="polite">{views[active][1]}</p><a href={'./shots/'+file+'.webp'}>Full size ↗</a></div>
      </section>;
    })}
  </div>;
}
