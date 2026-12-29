'use client';
import {useState} from 'react';
import {categories,toolCount} from './toolCategories.mjs';

export default function ToolBrowser(){
  const [selected,setSelected]=useState(0);
  const [query,setQuery]=useState('');
  const search=query.trim().toLowerCase();
  // A search looks through every category; without one, only the selected category shows.
  const groups=categories.map((category,index)=>({...category,index,matches:search?category.tools.filter(tool=>[category.title,...Object.values(tool)].join(' ').replaceAll('_',' ').toLowerCase().includes(search.replaceAll('_',' '))):category.tools}));
  const found=groups.reduce((sum,group)=>sum+group.matches.length,0);
  return <div className="registry">
    <h3>What can it do?</h3>
    <p>{toolCount} tools in {categories.length} groups. Pick a group to see what you can ask for.</p>
    <label>Search all tools<input type="search" value={query} placeholder="Try silence, webcam or export" onChange={e=>setQuery(e.target.value)}/></label>
    <div className="toolLayout">
      <div className="toolGroups" role="group" aria-label="Tool groups">{categories.map((category,index)=><button key={category.title} type="button" aria-pressed={!search&&index===selected} onClick={()=>{setSelected(index);setQuery('');}}>{category.title}<span>{category.tools.length}</span></button>)}</div>
      <div className="toolPanel">
        <p className="found" aria-live="polite">{search?`${found} matching ${found===1?'tool':'tools'}`:''}</p>
        {groups.map(group=><section key={group.title} hidden={search?!group.matches.length:group.index!==selected}>
          <h4>{group.title}</h4><p>{group.body}</p>
          <p className="ask"><b>Try asking</b> “{group.prompt}”</p>
          <div className="results" tabIndex="0" role="group" aria-label={group.title+' tools'}>{group.matches.map(({name,label,description,permission})=><article key={name}><h5>{label}</h5><code>{name}</code>{description&&<p>{description}</p>}<p className="permission"><b>Permission</b> {permission}</p></article>)}</div>
        </section>)}
      </div>
    </div>
  </div>;
}
