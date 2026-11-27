import React,{useEffect,useState} from 'react';
const empty={title:'',url:'',icon:'web',enabled:false};
export default function WebAppsPanel({request,token}){
 const [apps,A]=useState([]),[devices,D]=useState([]),[form,F]=useState(empty),[editing,E]=useState(null);
 const [selected,S]=useState(''),[targets,T]=useState([]),[assignEnabled,AE]=useState(true);
 const [busy,B]=useState(false),[error,ERR]=useState(''),[notice,N]=useState('');
 async function load(){const [a,d]=await Promise.all([request('/api/admin/web-apps'),request('/api/admin/devices')]);A(a);D(d.filter(x=>!x.revoked_at));}
 useEffect(()=>{let alive=true;Promise.all([request('/api/admin/web-apps'),request('/api/admin/devices')]).then(([a,d])=>{if(alive){A(a);D(d.filter(x=>!x.revoked_at));}}).catch(e=>{if(alive)ERR(e.message);});return()=>{alive=false;};},[token]);
 async function act(work,message){B(true);ERR('');N('');try{await work();await load();N(message);}catch(e){ERR(e.message);}finally{B(false);}}
 function change(e){const {name,value,checked,type}=e.target;F(old=>({...old,[name]:type==='checkbox'?checked:value}));}
 async function save(e){e.preventDefault();await act(async()=>{
  const body={...form,title:form.title.trim(),url:form.url.trim(),...(editing?{revision:editing.revision}:{})};
  const result=await request(editing?`/api/admin/web-apps/${editing.id}`:'/api/admin/web-apps',{method:'POST',body:JSON.stringify(body)});
  S(result.id);E(null);F(empty);
 },'Web app saved. No browser was opened and no devices were assigned.');}
 async function assign(e){e.preventDefault();if(!selected||!targets.length)return;
  if(!window.confirm(`${assignEnabled?'Enable':'Disable'} this web-app assignment for ${targets.length} selected device(s)? This only controls a tile; it does not open a browser automatically.`))return;
  await act(async()=>{await request(`/api/admin/web-apps/${selected}/assign`,{method:'POST',body:JSON.stringify({deviceIds:targets,enabled:assignEnabled})});T([]);},'Selected assignments updated. The app must also be globally enabled to appear on a device.');
 }
 return <section className="panel" id="managed-web-apps">
  <h2>Managed web apps</h2>
  <p>Configure named website tiles and explicitly target devices. These are not native-program installations. A compatible Millitop client is required.</p>
  {error&&<div role="alert" className="error">{error}</div>}{notice&&<p role="status">{notice}</p>}
  <button className="secondary" disabled={busy} onClick={()=>act(async()=>{},'Web apps refreshed.')}>Refresh web apps</button>
  <h3>{editing?'Edit web app':'Add web app'}</h3>
  <form onSubmit={save} className="web-app-form">
   <label>Name<input name="title" value={form.title} onChange={change} required maxLength={80} disabled={busy}/></label>
   <label>Website URL<input name="url" type="url" value={form.url} onChange={change} required maxLength={2048} placeholder="https://example.com" disabled={busy}/></label>
   <label>Icon<select name="icon" value={form.icon} onChange={change} disabled={busy}><option value="web">Website</option><option value="emby">Emby</option><option value="jellyfin">Jellyfin</option></select></label>
   <label className="ack-option"><input name="enabled" type="checkbox" checked={form.enabled} onChange={change} disabled={busy}/>Globally enabled (still requires device assignment)</label>
   <p>Use HTTPS, or HTTP for a local network host. Do not put passwords or tokens in URLs. Sign in through the browser. Edits use revision checks to avoid overwriting another administrator's changes.</p>
   <button disabled={busy}>{editing?'Save revision':'Create web app'}</button>
   {editing&&<button type="button" className="secondary" disabled={busy} onClick={()=>{E(null);F(empty);}}>Cancel edit</button>}
  </form>
  <h3>Configured apps</h3>{!apps.length&&<p>No managed web apps configured.</p>}
  {apps.map(app=><article className="device-card" key={app.id}>
   <h4>{app.title} - {app.enabled?'enabled':'disabled'} - revision {app.revision}</h4><p><code>{app.url}</code></p>
   <p>{app.assignments?.filter(x=>x.enabled).length??0} enabled device assignment(s)</p>
   <button type="button" className="secondary" disabled={busy} onClick={()=>{E(app);F({title:app.title,url:app.url,icon:app.icon,enabled:app.enabled});}}>Edit</button>
  </article>)}
  <h3>Device assignments</h3>
  <form onSubmit={assign}>
   <label>Web app<select required value={selected} onChange={e=>S(e.target.value)} disabled={busy}><option value="">Choose an app</option>{apps.map(app=><option key={app.id} value={app.id}>{app.title} ({app.enabled?'enabled':'disabled'})</option>)}</select></label>
   <fieldset disabled={busy}><legend>Select devices explicitly</legend>{devices.map(device=><label className="ack-option" key={device.id}>
    <input type="checkbox" checked={targets.includes(device.id)} disabled={!targets.includes(device.id)&&targets.length>=100} onChange={e=>T(old=>e.target.checked?[...old,device.id]:old.filter(id=>id!==device.id))}/>{device.name} / {device.household_name}
   </label>)}</fieldset>
   <label className="ack-option"><input type="checkbox" checked={assignEnabled} onChange={e=>AE(e.target.checked)} disabled={busy}/>Assignment enabled (uncheck to revoke selected assignments)</label>
   <button disabled={busy||!selected||!targets.length}>Apply to selected devices</button>
  </form>
 </section>;
}
