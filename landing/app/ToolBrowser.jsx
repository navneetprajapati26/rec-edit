'use client';
import {useState} from 'react';
import tools from './tools.json';

export default function ToolBrowser(){
  const [query,setQuery]=useState('');
  const results=tools.filter(tool=>tool.join(' ').toLowerCase().includes(query.trim().toLowerCase()));
  return <details className="registry"><summary>Browse all {tools.length} MCP tools</summary>
    <label>Search by tool, action or permission<input type="search" value={query} placeholder="Try silence, layout or export" onChange={e=>setQuery(e.target.value)}/></label>
    <p aria-live="polite">{results.length} matching tools</p>
    <div className="results" tabIndex="0" aria-label="Matching tools">{results.map(([name,description,permissions])=><article key={name}><code>{name}</code><p>{description}</p><small>Permissions</small> {permissions}</article>)}</div>
  </details>;
}
