import React,{useEffect,useRef,useState} from 'react';
const date=v=>v?new Date(v).toLocaleString():'Pending';
function publicationId(){
  const b=crypto.getRandomValues(new Uint8Array(16));b[6]=(b[6]&15)|64;b[8]=(b[8]&63)|128;
  const h=Array.from(b,v=>v.toString(16).padStart(2,'0')).join('');
  return `${h.slice(0,8)}-${h.slice(8,12)}-${h.slice(12,16)}-${h.slice(16,20)}-${h.slice(20)}`;
}
export default function MessagesPanel({request,households,token}){
  const [title,T]=useState(''),[body,B]=useState(''),[audience,A]=useState(''),[ack,K]=useState(false);
  const [rows,R]=useState([]),[detail,D]=useState(null),[error,E]=useState(''),[busy,W]=useState(false),[notice,N]=useState('');
  const pending=useRef(null);
  const changed=setter=>event=>{setter(event.target.type==='checkbox'?event.target.checked:event.target.value);pending.current=null;N('');};
  async function load(){R(await request('/api/admin/messages'));}
  useEffect(()=>{
    let active=true;
    const refresh=async()=>{try{const data=await request('/api/admin/messages');if(active)R(data);}catch(e){if(active)E(e.message);}};
    refresh();const timer=setInterval(refresh,10000);return()=>{active=false;clearInterval(timer);};
  },[token]);
  async function publish(event){
    event.preventDefault();
    if(!window.confirm('Publish this message to the selected currently enrolled devices?'))return;
    W(true);E('');N('');
    try{
      pending.current??=publicationId();
      const result=await request('/api/admin/messages',{method:'POST',body:JSON.stringify({title,body,requiresAck:ack,householdId:audience||null,requestId:pending.current})});
      T('');B('');K(false);pending.current=null;
      N(result.alreadyPublished?'This publication was already saved.':`Published to ${result.recipients} enrolled devices.`);
      await load();
    }catch(e){E(e.message);}finally{W(false);}
  }
  async function receipts(message){
    try{E('');D({message,rows:await request(`/api/admin/messages/${message.id}/receipts`)});}catch(e){E(e.message);}
  }
  return <section className="panel"><h2>Messages & newsletters</h2>
    <p>Recipients are the devices enrolled at publication time. Devices enrolled later do not receive this publication automatically.</p>
    {error&&<div role="alert" className="error">{error}</div>}{notice&&<p role="status">{notice}</p>}
    <form onSubmit={publish}>
      <label>Audience<select value={audience} onChange={changed(A)}><option value="">All active households</option>{households.map(h=><option key={h.id} value={h.id}>{h.name}</option>)}</select></label>
      <label>Title<input required maxLength={200} value={title} onChange={changed(T)}/></label>
      <label>Message<textarea required rows={7} maxLength={30000} value={body} onChange={changed(B)}/></label>
      <label className="ack-option"><input type="checkbox" checked={ack} onChange={changed(K)}/> Require an explicit acknowledgement</label>
      <button disabled={busy}>{busy?'Publishing…':'Publish message'}</button>
    </form>
    <h3>Published messages</h3>
    {!rows.length&&<p>No published messages yet.</p>}
    {rows.map(m=><article className="device-card" key={m.revision_id}><h3>{m.title}</h3><p>{date(m.published_at)} · {m.requires_ack?'Acknowledgement required':'Informational'}</p><p>{m.recipients} recipients · {m.delivered} delivered · {m.opened} opened · {m.acknowledged} acknowledged</p><button className="secondary" onClick={()=>receipts(m)}>View / refresh receipts</button></article>)}
    {detail&&<div className="receipt-panel"><h3>Receipts: {detail.message.title}</h3><div className="table-scroll"><table><thead><tr><th>Device</th><th>Delivered</th><th>Opened</th><th>Acknowledged</th><th>Local profile ID</th></tr></thead><tbody>{detail.rows.map(r=><tr key={r.id}><td>{r.device_name}<br/><small>{r.household_name}</small></td><td>{date(r.delivered_at)}</td><td>{date(r.opened_at)}</td><td>{date(r.acknowledged_at)}</td><td>{r.acknowledged_profile_id||'—'}</td></tr>)}</tbody></table></div><button className="secondary" onClick={()=>receipts(detail.message)}>Refresh these receipts</button><button className="secondary" onClick={()=>D(null)}>Close receipts</button></div>}
  </section>;
}
