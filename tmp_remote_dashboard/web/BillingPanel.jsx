import React,{useEffect,useState} from 'react';
const projectInitial={title:'',description:'',internalNote:'',status:'planned'};
const states=['planned','in_progress','waiting_customer','on_hold','completed','cancelled'];
export default function BillingPanel({request,token,households}){
 const [status,ST]=useState(null),[accounts,A]=useState([]),[customers,C]=useState([]),[cursor,CU]=useState(null),[projects,P]=useState([]);
 const [household,H]=useState(''),[customer,CS]=useState(''),[mode,M]=useState('household'),[pin,PIN]=useState(''),[ack,ACK]=useState(false),[query,Q]=useState('');
 const [account,AC]=useState(''),[form,F]=useState(projectInitial),[editing,E]=useState(null),[note,N]=useState(''),[noteProject,NP]=useState(''),[visible,V]=useState(true);
 const [busy,B]=useState(false),[error,ERR]=useState(''),[notice,NT]=useState('');
 async function load(){const [s,a,p]=await Promise.all([request('/api/admin/billing/square-status'),request('/api/admin/billing/accounts'),request('/api/admin/billing/projects')]);ST(s);A(a);P(p);}
 useEffect(()=>{let active=true;Promise.all([request('/api/admin/billing/square-status'),request('/api/admin/billing/accounts'),request('/api/admin/billing/projects')]).then(([s,a,p])=>{if(active){ST(s);A(a);P(p);}}).catch(e=>{if(active)ERR(e.message);});return()=>{active=false;};},[token]);
 async function act(work,message){B(true);ERR('');NT('');try{await work();await load();NT(message);}catch(e){ERR(e.message);}finally{B(false);}}
 async function customersLoad(more=false){await act(async()=>{const data=await request('/api/admin/billing/customers'+(more&&cursor?'?cursor='+encodeURIComponent(cursor):''));C(old=>more?[...new Map([...old,...data.customers].map(c=>[c.id,c])).values()]:data.customers);CU(data.cursor);},'Customer list loaded. Search filters the loaded list only.');}
 async function link(e){e.preventDefault();if(!window.confirm('Link this exact Square customer to the household? This controls financial access on enrolled household devices. Relinking to a different customer archives the old link/projects rather than exposing them to the new customer.'))return;
  await act(async()=>{const result=await request('/api/admin/billing/accounts',{method:'POST',body:JSON.stringify({householdId:household,customerId:customer,accessMode:mode,pin:mode==='pin'?pin:undefined,accessAcknowledged:ack})});AC(result.id);PIN('');ACK(false);},'Customer linked. No invoice was sent and no payment was charged.');}
 async function project(e){e.preventDefault();await act(async()=>{await request(editing?`/api/admin/billing/projects/${editing.id}`:`/api/admin/billing/accounts/${account}/projects`,{method:'POST',body:JSON.stringify({...form,...(editing?{revision:editing.revision}:{})})});F(projectInitial);E(null);},'Project saved. Payment and project completion are independent.');}
 async function update(e){e.preventDefault();await act(async()=>{await request(`/api/admin/billing/projects/${noteProject}/updates`,{method:'POST',body:JSON.stringify({body:note,customerVisible:visible})});N('');},'Project update saved.');}
 const filtered=customers.filter(c=>`${c.name} ${c.email??''} ${c.id}`.toLowerCase().includes(query.toLowerCase()));
 return <div className="page-stack billing-workspace">
  <section className="stats billing-stats">
    <article className="panel stat"><span>Active household links</span><strong>{status===null?'—':accounts.filter(a=>a.active).length}</strong></article>
    <article className="panel stat"><span>Open projects</span><strong>{status===null?'—':projects.filter(p=>!['completed','cancelled'].includes(p.status)).length}</strong></article>
    <article className="panel stat"><span>Square connection</span><strong className="text-value">{status===null?'Checking':status.connected?'Connected':'Unavailable'}</strong></article>
    <article className="panel stat"><span>Payment processor</span><strong className="text-value">Square</strong></article>
  </section>
  <div className="billing-toolbar"><p>Customer links, billing access and project updates in one workspace.</p><button className="secondary" disabled={busy} onClick={()=>act(async()=>{},'Accounts refreshed.')}>Refresh accounts</button></div>
  {error&&<div className="error" role="alert">{error}</div>}{notice&&<p className="notice" role="status">{notice}</p>}
  <div className="billing-grid"><div className="page-stack">
    <section className="panel">  <h3>Linked accounts</h3>{!accounts.length&&<p>No customer links yet.</p>}{accounts.map(a=><article className="device-card" key={a.id}><h4>{a.householdName} — {a.customerName}</h4><p>{a.environment} / {a.accessMode} / {a.active?'active':'archived'}</p>
   {a.active&&<button disabled={busy} className="secondary" onClick={()=>{if(window.confirm('Disable billing access for this household link?'))act(()=>request(`/api/admin/billing/accounts/${a.id}/disable`,{method:'POST',body:'{}'}),'Billing link disabled.');}}>Disable billing access</button>}</article>)}
<details className="action-disclosure"><summary>Link customer / change access policy</summary><div className="disclosure-content">  <button disabled={busy||!status?.connected} onClick={()=>customersLoad(false)}>Load Square customers</button>{cursor&&<button disabled={busy} onClick={()=>customersLoad(true)}>Load more customers</button>}
  <label>Search loaded customers<input value={query} onChange={e=>Q(e.target.value)} maxLength={320}/></label>
  <form onSubmit={link}>
   <label>Household<select required value={household} disabled={busy} onChange={e=>H(e.target.value)}><option value="">Choose household</option>{households.map(h=><option key={h.id} value={h.id}>{h.name}</option>)}</select></label>
   <label>Existing Square customer<select required value={customer} disabled={busy} onChange={e=>CS(e.target.value)}><option value="">Choose verified customer</option>{filtered.map(c=><option key={c.id} value={c.id}>{c.name} / {c.email??'no email'} / {c.id}</option>)}</select></label>
   <label>Billing access<select value={mode} disabled={busy} onChange={e=>M(e.target.value)}><option value="household">All profiles on enrolled household devices</option><option value="pin">Require account PIN</option></select></label>
   {mode==='pin'&&<label>New account PIN (6–12 digits)<input value={pin} type="password" autoComplete="new-password" inputMode="numeric" pattern="[0-9]{6,12}" required onChange={e=>PIN(e.target.value)}/></label>}
   <label className="ack-option"><input type="checkbox" checked={ack} onChange={e=>ACK(e.target.checked)} required disabled={busy}/>I approve the selected household/device access. Local media profiles alone are not authenticated people.</label>
   <button disabled={busy||!status?.connected||!ack}>Save customer link / access policy</button>
  </form>
</div></details></section>
    <section className="panel">  <h3>Projects</h3>{!projects.length&&<p>No projects added.</p>}{projects.map(p=><article className="device-card" key={p.id}><h4>{p.title} — {p.status.replaceAll('_',' ')}</h4><p>{p.householdName} / {p.customerName}</p><p style={{whiteSpace:'pre-wrap'}}>{p.description}</p><button disabled={busy} className="secondary" onClick={()=>{E(p);F({title:p.title,description:p.description,internalNote:p.internalNote,status:p.status});}}>Edit project</button><button disabled={busy} className="secondary" onClick={()=>NP(p.id)}>Add progress update</button></article>)}
<details className="action-disclosure" open={editing?true:undefined}><summary>{editing?'Edit selected project':'Create a project'}</summary><div className="disclosure-content">  <h3>{editing?'Edit project':'Add project to an account'}</h3><form onSubmit={project}>
   {!editing&&<label>Customer account<select required value={account} disabled={busy} onChange={e=>AC(e.target.value)}><option value="">Choose linked account</option>{accounts.filter(a=>a.active).map(a=><option key={a.id} value={a.id}>{a.householdName} / {a.customerName}</option>)}</select></label>}
   <label>Project title<input required maxLength={120} value={form.title} onChange={e=>F(f=>({...f,title:e.target.value}))} disabled={busy}/></label>
   <label>Customer-visible description<textarea maxLength={12000} value={form.description} onChange={e=>F(f=>({...f,description:e.target.value}))} disabled={busy}/></label>
   <label>Internal note (never returned by the customer API)<textarea maxLength={12000} value={form.internalNote} onChange={e=>F(f=>({...f,internalNote:e.target.value}))} disabled={busy}/></label>
   <label>Status<select value={form.status} onChange={e=>F(f=>({...f,status:e.target.value}))} disabled={busy}>{states.map(s=><option key={s} value={s}>{s.replaceAll('_',' ')}</option>)}</select></label>
   <button disabled={busy||(!editing&&!account)}>Save project</button>{editing&&<button type="button" disabled={busy} className="secondary" onClick={()=>{E(null);F(projectInitial);}}>Cancel edit</button>}
  </form>
</div></details></section>
    <section className="panel"><details className="action-disclosure" open={noteProject?true:undefined}><summary>Add project progress update</summary><div className="disclosure-content">  <h3>Project progress update</h3><form onSubmit={update}><label>Project<select required value={noteProject} onChange={e=>NP(e.target.value)} disabled={busy}><option value="">Choose project</option>{projects.map(p=><option key={p.id} value={p.id}>{p.title} / {p.householdName}</option>)}</select></label>
   <textarea required maxLength={12000} value={note} onChange={e=>N(e.target.value)} disabled={busy}/><label className="ack-option"><input type="checkbox" checked={visible} onChange={e=>V(e.target.checked)} disabled={busy}/>Visible to customer (uncheck for internal-only update)</label><button disabled={busy||!noteProject}>Save progress update</button></form>
</div></details></section>
  </div><aside className="page-stack billing-rail"><section className="panel"><h2>Square connection</h2><span className={'connection-pill '+(status?.connected?'connected':'')}>{status?.connected?'Connected':'Not verified'}</span><p>{status?.connected?`Environment: ${status.environment}`:status?.error??'Checking connection…'}</p>{status?.connected&&<p className="identifier">Seller: {status.merchantId}</p>}</section>
  <section className="panel"><h2>Customer access</h2><p>Each active household link determines which Square customer information enrolled devices may see.</p><p>Access mode is shown on each link. Review the household and customer before saving a new policy.</p></section>
  <section className="panel"><h2>Payments stay on Square</h2><p>This dashboard does not automatically charge, refund, or send invoices.</p><p>Project completion and invoice payment are independent.</p><p>Invoice balances and payment activity are not available through this admin panel's existing API. They are not fabricated here.</p></section></aside></div>
 </div>;
}
