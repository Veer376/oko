import { useEffect, useMemo, useState } from 'react';
import { BookOpen, Check, CircleAlert, Code2, Copy, Search, ShieldCheck } from 'lucide-react';
import { apiCatalog, apiGroups, type ApiEntry, type ApiGroup, type ApiStatus, type InstalledRuntimeStatus } from './api-catalog';

const label: Record<ApiStatus, string> = {
  available: 'Implemented', conditional: 'Guarded', refused: 'Refused', absent: 'Not installed',
};

function ApiDetail({ api }: { api: ApiEntry }) {
  const [copied, setCopied] = useState('');
  const copy = (text: string, key: string) => {
    void navigator.clipboard.writeText(text).then(() => setCopied(key)).catch(() => setCopied(''));
  };
  return <article className="api-detail" aria-label={`API documentation: ${api.id}`}>
    <div className="api-detail-top">
      <div><span className="api-eyebrow">{api.group}</span><h2>{api.id}</h2></div>
      <span className={`api-state api-${api.status}`}>{label[api.status]}</span>
    </div>
    <p className="api-summary">{api.summary}</p>
    <div className="api-section-heading"><h3>Signature</h3><button type="button" onClick={() => copy(api.signature,'signature')} aria-label="Copy signature"><Copy size={14}/>{copied==='signature'?'Copied':'Copy'}</button></div>
    <pre className="api-code"><code>{api.signature}</code></pre>
    <div className="api-props">
      <div><h3>Arguments</h3><p>{api.args}</p></div>
      <div><h3>Returns</h3><p>{api.returns}</p></div>
    </div>
    <div className="api-section-heading"><h3>Example</h3><button type="button" onClick={() => copy(api.example,'example')} aria-label="Copy example"><Copy size={14}/>{copied==='example'?'Copied':'Copy'}</button></div>
    <pre className="api-code"><code>{api.example}</code></pre>
    <div className="api-warning"><CircleAlert size={17}/><p>{api.caveat}</p></div>
    <div className="api-source"><Code2 size={14}/><span>Source contract</span><code>{api.source}</code></div>
  </article>;
}

export function ApiExplorer() {
  const [runtime, setRuntime] = useState<InstalledRuntimeStatus | null>(null);
  useEffect(() => {
    const abort = new AbortController();
    void fetch('/api/runtime-status', { credentials:'same-origin', cache:'no-store', signal:abort.signal })
      .then(response => { if (!response.ok) throw new Error('No runtime status'); return response.json() as Promise<InstalledRuntimeStatus>; })
      .then(setRuntime).catch(() => {});
    return () => abort.abort();
  }, []);
  const [query, setQuery] = useState('');
  const [group, setGroup] = useState<ApiGroup | 'All'>('All');
  const [status, setStatus] = useState<ApiStatus | 'All'>('All');
  const [selectedId, setSelectedId] = useState('cua.getApp');
  const matches = useMemo(() => {
    const needle = query.trim().toLowerCase();
    return apiCatalog.filter(api =>
      (group === 'All' || api.group === group) &&
      (status === 'All' || api.status === status) &&
      (!needle || [api.id, api.signature, api.summary, api.args, api.caveat].some(v => v.toLowerCase().includes(needle))));
  }, [query, group, status]);
  const selected = matches.find(api => api.id === selectedId) ?? matches[0];
  const counts = {
    total: apiCatalog.length,
    implemented: apiCatalog.filter(api => api.status === 'available').length,
    guarded: apiCatalog.filter(api => api.status === 'conditional').length,
    unavailable: apiCatalog.filter(api => api.status === 'absent' || api.status === 'refused').length,
  };
  return <div className="api-page">
    <div className="api-header"><div className="api-title-line"><BookOpen size={23}/><div><span className="api-eyebrow">DEVELOPER TOOLS / CAPABILITIES</span><h1>API Explorer</h1></div></div>
      <p>Browse method signatures, constraints, examples and source ownership for the current P5 native-only Computer Use implementation.</p>
    </div>
    <div className="api-provenance"><ShieldCheck size={17}/><div><strong>Source catalog, not a live installed-runtime probe.</strong><p>This documents the checked-out ComputerUse implementation. A signed app may still run an earlier release. “Implemented” does not guarantee that a driver, permission, or browser connection is ready.</p></div></div>
    <div className="api-install-status" aria-label="Installed backend comparison">
      <div><span>Installed runtime release</span><strong>{runtime?.installed ? runtime.release : runtime ? 'Not verified' : 'Checking…'}</strong></div>
      <div><span>Installed ↔ compiled checkout</span><strong>{runtime?.sourceArtifactMatch === true ? 'Binary match' : runtime?.sourceArtifactMatch === false ? 'Different build' : 'Unverified'}</strong></div>
      <div><span>Native driver origin</span><strong>{runtime?.nativeDriverFork === true ? 'Veer376/cua' : 'Unverified'}</strong></div>
      {runtime && <p>{runtime.note}</p>}
    </div>
    <div className="api-stats" aria-label="API counts">
      <div><strong>{counts.total}</strong><span>Catalog entries</span></div>
      <div><strong>{counts.implemented}</strong><span>Implemented</span></div>
      <div><strong>{counts.guarded}</strong><span>Guarded</span></div>
      <div><strong>{counts.unavailable}</strong><span>Unavailable</span></div>
    </div>
    <div className="api-browser">
      <section className="api-list" aria-label="API browser">
        <div className="api-filter-controls">
          <label className="api-search"><Search size={16}/><input aria-label="Search APIs" value={query} onChange={event=>setQuery(event.target.value)} placeholder="Search methods, parameters, capabilities…" /></label>
          <div className="api-selectors"><label>Category<select aria-label="Category" value={group} onChange={event=>setGroup(event.target.value as ApiGroup|'All')}><option value="All">All categories</option>{apiGroups.map(name=><option key={name} value={name}>{name}</option>)}</select></label>
            <label>Availability<select aria-label="Availability" value={status} onChange={event=>setStatus(event.target.value as ApiStatus|'All')}><option value="All">All states</option>{(Object.keys(label) as ApiStatus[]).map(key=><option key={key} value={key}>{label[key]}</option>)}</select></label></div>
        </div>
        <div className="api-list-count">{matches.length} matching {matches.length===1?'method':'methods'}</div>
        <div className="api-results">
          {matches.map(api=><button type="button" key={api.id} className={`api-result ${selected?.id===api.id?'api-selected':''}`} onClick={()=>setSelectedId(api.id)} aria-current={selected?.id===api.id?'true':undefined}>
            <span className="api-result-name">{api.id}</span><span className={`api-dot api-${api.status}`} aria-label={label[api.status]}/>
            <span className="api-result-meta">{api.group} · {label[api.status]}</span>
          </button>)}
          {matches.length===0&&<p className="api-empty">No APIs match these filters. Try another category or term.</p>}
        </div>
      </section>
      {selected?<ApiDetail key={selected.id} api={selected}/>:<section className="api-detail api-empty"><Check size={18}/>Select or search for an API.</section>}
    </div>
  </div>;
}
