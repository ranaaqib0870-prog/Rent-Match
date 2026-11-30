import React,{useEffect,useRef,useState} from 'react';

const mapUrl=(lat,lng)=>`https://www.openstreetmap.org/?mlat=${lat}&mlon=${lng}#map=17/${lat}/${lng}`;
const coordText=p=>p?.latitude!=null&&p?.longitude!=null?`${Number(p.latitude).toFixed(5)}, ${Number(p.longitude).toFixed(5)}`:'';
const fileExt=f=>(f?.name?.split('.').pop()||'jpg').toLowerCase().replace(/[^a-z0-9]/g,'')||'jpg';

export default function SafetyCenter({mode='jobs',db,session,provider,mine,admin,t,notify,fail,load}){
 const [docs,setDocs]=useState(null),[adminDocs,setAdminDocs]=useState([]),[alerts,setAlerts]=useState([]),[customerInputs,setCustomerInputs]=useState({}),[gps,setGps]=useState({}),[otpCodes,setOtpCodes]=useState({}),[otpInputs,setOtpInputs]=useState({}),[live,setLive]=useState({}),[liveLocations,setLiveLocations]=useState({}),[customerLocations,setCustomerLocations]=useState({}),[cnic,setCnic]=useState(''),[files,setFiles]=useState({front:null,back:null,selfie:null}),[reviewNotes,setReviewNotes]=useState({}),[busy,setBusy]=useState(false);
 const watches=useRef({});
 const heartbeats=useRef({});
 const jobs=(mine||[]).filter(j=>j.customer_id===session?.user?.id||j.assigned_provider_id===session?.user?.id);
 const active=jobs.filter(j=>['accepted','in_progress'].includes(j.status));
 const msg=(a,b)=>t(a,b);
 const loadSafety=async()=>{
  if(!session)return;
  const {data:own}=await db.from('provider_verification_documents').select('*').eq('user_id',session.user.id).maybeSingle();
  setDocs(own||null);
  if(admin){
   const [{data:d,error:de},{data:a,error:ae}]=await Promise.all([
    db.from('provider_verification_documents').select('*,profiles(full_name,phone,home_area)').order('submitted_at',{ascending:false}),
    db.from('job_safety_alerts').select('*,service_requests(title,area,customer_id,assigned_provider_id,status)').order('created_at',{ascending:false}).limit(100)
   ]);
   if(de)throw de;if(ae)throw ae;
   const enriched=await Promise.all((d||[]).map(async row=>{
    const paths={};
    for(const key of ['cnic_front_path','cnic_back_path','selfie_path']){
     const {data:signed}=await db.storage.from('provider-verification-private').createSignedUrl(row[key],300);
     paths[key]=signed?.signedUrl||null;
    }
    return {...row,signed:paths};
   }));
   setAdminDocs(enriched);setAlerts(a||[]);
  }
  const ids=jobs.map(j=>j.id);
  if(ids.length){
   const [{data:pl,error:ple},{data:cl,error:cle}]=await Promise.all([
    db.from('provider_live_locations').select('*').in('request_id',ids),
    db.from('customer_request_locations').select('*').in('request_id',ids)
   ]);
   if(ple&&ple.code!=='PGRST116')throw ple;if(cle&&cle.code!=='PGRST116')throw cle;
   const byId={};(pl||[]).forEach(x=>byId[x.request_id]=x);setLiveLocations(byId);
   const byCustomer={};(cl||[]).forEach(x=>byCustomer[x.request_id]=x);setCustomerLocations(byCustomer);
  }
 };
 useEffect(()=>{loadSafety().catch(fail);const timer=setInterval(()=>loadSafety().catch(()=>{}),20000);return()=>{clearInterval(timer);Object.entries(watches.current).forEach(([requestId,id])=>{navigator.geolocation?.clearWatch(id);db.from('provider_live_locations').update({sharing_enabled:false,updated_at:new Date().toISOString()}).eq('request_id',requestId).eq('provider_id',session?.user?.id);});Object.values(heartbeats.current).forEach(id=>clearInterval(id));watches.current={};heartbeats.current={};};},[session?.user?.id,admin,jobs.map(j=>j.id+':'+j.status).join('|')]);
 const captureGps=jobId=>{
  if(!navigator.geolocation){fail(new Error(msg('اس ڈیوائس پر GPS دستیاب نہیں۔','GPS is not available on this device.')));return;}
  setGps(p=>({...p,[jobId]:'loading'}));
  navigator.geolocation.getCurrentPosition(pos=>{
   const point={latitude:pos.coords.latitude,longitude:pos.coords.longitude};
   setGps(p=>({...p,[jobId]:point}));
   setCustomerInputs(p=>({...p,[jobId]:{...p[jobId],latitude:point.latitude,longitude:point.longitude}}));
  },e=>{setGps(p=>({...p,[jobId]:'error'}));fail(new Error(e.message||msg('لوکیشن کی اجازت دیں۔','Please allow location access.')));},{enableHighAccuracy:true,timeout:15000,maximumAge:0});
 };
 const saveCustomerLocation=async job=>{
  const value=customerInputs[job.id]||{};
  if(!value.address?.trim())throw new Error(msg('گھر/کام کا مکمل پتہ درج کریں۔','Enter the full service address.'));
  setBusy(true);
  try{
   const {error}=await db.from('customer_request_locations').upsert({request_id:job.id,customer_id:session.user.id,latitude:value.latitude??null,longitude:value.longitude??null,address_details:value.address.trim(),updated_at:new Date().toISOString()},{onConflict:'request_id'});
   if(error)throw error;
   notify(msg('آپ کا نجی پتہ محفوظ ہو گیا۔ یہ صرف آپ اور مقررہ پرووائیڈر دیکھ سکتے ہیں۔','Your private address is saved. Only you and the assigned provider can view it.'));
   await loadSafety();
  }catch(e){fail(e)}finally{setBusy(false)}
 };
 const uploadVerification=async e=>{
  e.preventDefault();
  if(!/^\d{5}-\d{7}-\d$/.test(cnic))return fail(new Error(msg('درست CNIC نمبر درج کریں۔','Enter a valid CNIC number.')));
  if(!files.front||!files.back||!files.selfie)return fail(new Error(msg('CNIC کے دونوں رخ اور اپنی Selfie اپ لوڈ کریں۔','Upload both CNIC sides and your selfie.')));
  setBusy(true);
  try{
   const paths={};
   for(const [key,file] of Object.entries(files)){
    if(!['image/jpeg','image/png','image/webp'].includes(file.type))throw new Error(msg('صرف JPG، PNG یا WebP تصویر اپ لوڈ کریں۔','Only JPG, PNG or WebP images are allowed.'));
    if(file.size>8*1024*1024)throw new Error(msg('ہر تصویر 8MB سے کم ہونی چاہیے۔','Each image must be smaller than 8 MB.'));
    const path=`${session.user.id}/${key}-${Date.now()}.${fileExt(file)}`;
    const {error}=await db.storage.from('provider-verification-private').upload(path,file,{upsert:false,contentType:file.type});
    if(error)throw error;paths[key]=path;
   }
   const {error}=await db.from('provider_verification_documents').upsert({user_id:session.user.id,cnic_number:cnic,cnic_front_path:paths.front,cnic_back_path:paths.back,selfie_path:paths.selfie,review_status:'pending',reviewed_at:null,reviewed_by:null,review_note:null},{onConflict:'user_id'});
   if(error)throw error;
   notify(msg('شناختی دستاویزات محفوظ ہو گئیں۔ Admin کی منظوری تک آپ Verified نہیں ہوں گے۔','Identity documents uploaded. You remain unverified until admin approval.'));
   setCnic('');setFiles({front:null,back:null,selfie:null});await loadSafety();
  }catch(e){fail(e)}finally{setBusy(false)}
 };
 const reviewDocuments=async(row,status)=>{
  setBusy(true);
  try{
   const {error}=await db.from('provider_verification_documents').update({review_status:status,reviewed_at:new Date().toISOString(),reviewed_by:session.user.id,review_note:reviewNotes[row.user_id]||null}).eq('user_id',row.user_id);
   if(error)throw error;
   const {error:pe}=await db.from('provider_profiles').update({verification_status:status==='approved'?'verified':'rejected',updated_at:new Date().toISOString()}).eq('user_id',row.user_id);
   if(pe)throw pe;
   notify(msg(status==='approved'?'دستاویزات منظور اور Provider Verified ہو گیا۔':'دستاویزات مسترد کر دی گئیں۔',status==='approved'?'Documents approved and provider marked Verified.':'Documents rejected.'));
   await load();await loadSafety();
  }catch(e){fail(e)}finally{setBusy(false)}
 };
 const toggleLive=async job=>{
  if(watches.current[job.id]!=null){
   navigator.geolocation.clearWatch(watches.current[job.id]);delete watches.current[job.id];
   if(heartbeats.current[job.id]){clearInterval(heartbeats.current[job.id]);delete heartbeats.current[job.id];}
   const {error}=await db.from('provider_live_locations').update({sharing_enabled:false,updated_at:new Date().toISOString()}).eq('request_id',job.id);
   if(error)fail(error);else notify(msg('Live Location بند کر دی گئی۔','Live location sharing stopped.'));
   setLive(p=>({...p,[job.id]:false}));return;
  }
  if(!navigator.geolocation)return fail(new Error(msg('GPS دستیاب نہیں۔','GPS is not available.')));
  const start=async pos=>{
   const point={request_id:job.id,provider_id:session.user.id,latitude:pos.coords.latitude,longitude:pos.coords.longitude,sharing_enabled:true,updated_at:new Date().toISOString()};
   const {error}=await db.from('provider_live_locations').upsert(point,{onConflict:'request_id'});
   if(error){fail(error);return;}
   setLive(p=>({...p,[job.id]:true}));
  };
  const id=navigator.geolocation.watchPosition(pos=>start(pos).catch(fail),e=>fail(new Error(e.message||'GPS error')),{enableHighAccuracy:true,maximumAge:10000,timeout:20000});
  watches.current[job.id]=id;
  heartbeats.current[job.id]=setInterval(()=>navigator.geolocation.getCurrentPosition(pos=>start(pos).catch(fail),()=>{}, {enableHighAccuracy:true,maximumAge:10000,timeout:15000}),15000);
  setLive(p=>({...p,[job.id]:true}));
  notify(msg('Live Location شیئر ہو رہی ہے۔ کام ختم ہونے پر بند کریں۔','Live location is being shared. Stop it when the job ends.'));
 };
 const generateOtp=async(job,phase)=>{
  setBusy(true);
  try{const {data,error}=await db.rpc('generate_job_safety_otp',{p_request_id:job.id,p_phase:phase});if(error)throw error;setOtpCodes(p=>({...p,[job.id+':'+phase]:data}));notify(msg('OTP تیار ہے۔ اسے صرف متعلقہ Provider کو خود بتائیں۔','OTP generated. Share it verbally only with the assigned provider.'));}
  catch(e){fail(e)}finally{setBusy(false)}
 };
 const verifyOtp=async(job,phase)=>{
  setBusy(true);
  try{const {data,error}=await db.rpc('verify_job_safety_otp',{p_request_id:job.id,p_phase:phase,p_code:otpInputs[job.id+':'+phase]||''});if(error)throw error;if(!data)throw new Error(msg('OTP درست نہیں۔ دوبارہ چیک کریں۔','Incorrect OTP. Please check and try again.'));notify(msg('OTP تصدیق ہو گئی اور کام کی حالت تبدیل ہو گئی۔','OTP verified and job status updated.'));setOtpInputs(p=>({...p,[job.id+':'+phase]:''}));await load();await loadSafety();}
  catch(e){fail(e)}finally{setBusy(false)}
 };
 const sendSos=async job=>{
  const details=window.prompt(msg('ایمرجنسی کی مختصر تفصیل لکھیں (اختیاری):','Brief emergency details (optional):'),'');
  setBusy(true);
  try{
   let locationNote='';
   if(navigator.geolocation){
    const point=await new Promise(resolve=>navigator.geolocation.getCurrentPosition(
     p=>resolve(`\nGPS: ${p.coords.latitude.toFixed(6)}, ${p.coords.longitude.toFixed(6)}`),
     ()=>resolve(''),{enableHighAccuracy:true,timeout:7000,maximumAge:15000}
    ));
    locationNote=point;
   }
   const {error}=await db.from('job_safety_alerts').insert({request_id:job.id,reporter_id:session.user.id,details:[details||'',locationNote].filter(Boolean).join('\n').trim()||null,status:'open'});
   if(error)throw error;
   notify(msg('SOS Admin کو بھیج دیا گیا ہے۔ فوری خطرے میں مقامی ایمرجنسی سروس سے بھی رابطہ کریں۔','SOS sent to the app admin. For immediate danger, also contact local emergency services.'));
   await loadSafety();
  }catch(e){fail(e)}finally{setBusy(false)}
 };
 const updateAlert=async(alert,status)=>{
  const {error}=await db.from('job_safety_alerts').update({status,resolved_at:status==='resolved'?new Date().toISOString():null}).eq('id',alert.id);
  if(error)fail(error);else{notify(msg('SOS ریکارڈ اپ ڈیٹ ہو گیا۔','Safety alert updated.'));await loadSafety();}
 };
 const fileField=(key,label)=><label className="safety-field">{label}<input required type="file" accept="image/jpeg,image/png,image/webp" onChange={e=>setFiles(p=>({...p,[key]:e.target.files?.[0]||null}))}/>{files[key]&&<small>{files[key].name}</small>}</label>;
 return <section className="safety-center">
  {mode==='provider'&&<div className="sectionhead"><div><span className="eyebrow">{msg('پرووائیڈر شناخت اور تحفظ','PROVIDER IDENTITY & SECURITY')}</span><h2>{msg('شناختی تصدیق','Identity verification')}</h2></div><button className="ghost" onClick={()=>loadSafety().catch(fail)}>↻ {msg('ریفریش','Refresh')}</button></div>}
  {!session&&<p className="empty">{msg('حفاظتی فیچرز استعمال کرنے کے لیے لاگ اِن کریں۔','Sign in to use safety features.')}</p>}
  {session&&mode==='provider'&&<div className="panel safety-privacy"><b>🔒 {msg('آپ کی پرائیویسی','Your privacy')}</b><p>{msg('Customer کا مکمل پتہ صرف Customer اور مقررہ Provider دیکھ سکتے ہیں۔ Provider کی Live Location صرف متعلقہ Customer کو دکھائی جاتی ہے اور ایک منٹ سے پرانی Location خود بخود چھپ جاتی ہے۔','A customer’s full address is visible only to that customer and the assigned provider. Provider live location is visible only to the matching customer and is hidden when older than one minute.')}</p></div>}
  {session&&mode==='provider'&&<section className="panel safety-kyc"><h3>{msg('Provider شناخت کی تصدیق','Provider identity verification')}</h3><p>{msg('کام قبول کرنے سے پہلے CNIC کے دونوں رخ اور اپنی Selfie اپ لوڈ کریں۔ تصاویر نجی محفوظ اسٹوریج میں رہیں گی اور صرف آپ اور Admin دیکھ سکیں گے۔','Before accepting jobs, upload both sides of your CNIC and a selfie. Files are stored privately and visible only to you and the admin.')}</p><p className="statusline">{msg('دستاویزات کی حالت:','Document status:')} <b>{docs?.review_status||msg('جمع نہیں ہوئیں','Not submitted')}</b> · {msg('Provider حالت:','Provider status:')} <b>{provider?.verification_status||'—'}</b></p>
   {docs?.review_status!=='approved'&&<form className="formgrid" onSubmit={uploadVerification}>
    <label>{msg('CNIC نمبر','CNIC number')}<input required inputMode="numeric" placeholder="12345-1234567-1" value={cnic} onChange={e=>setCnic(e.target.value)}/></label>
    {fileField('front',msg('CNIC سامنے کی تصویر','CNIC front image'))}{fileField('back',msg('CNIC پچھلی تصویر','CNIC back image'))}{fileField('selfie',msg('آپ کی Selfie','Your selfie'))}
    <button className="primary wide" disabled={busy}>{busy?'…':msg('شناختی دستاویزات اپ لوڈ کریں','Upload identity documents')}</button>
   </form>}
   {docs?.review_status==='approved'&&<p className="safety-success">✓ {msg('آپ کی شناختی دستاویزات Admin نے منظور کر دی ہیں۔','Your identity documents were approved by admin.')}</p>}
  </section>}
  {session&&mode==='jobs'&&<section><h3>{msg('کام کی حفاظتی تصدیق','Job safety verification')}</h3>{jobs.length===0?<p className="empty">{msg('ابھی کوئی کام موجود نہیں۔','No jobs available yet.')}</p>:jobs.map(job=>{
   const customer=job.customer_id===session.user.id,assigned=job.assigned_provider_id===session.user.id,loc=customerLocations[job.id],providerLoc=liveLocations[job.id],phase=job.status==='accepted'?'start':'completion';
   return <article className="job safety-job" key={job.id}>
    <div className="jobtop"><h3>{job.title}</h3><span className={'status '+job.status}>{job.status}</span></div>
    <p>{job.area} · {customer?msg('آپ Customer ہیں','You are the customer'):msg('آپ مقررہ Provider ہیں','You are the assigned provider')}</p>
    {customer&&<div className="safety-block"><b>📍 {msg('کام کا مکمل پتہ (نجی)','Full service address (private)')}</b><textarea rows="2" placeholder={msg('گھر نمبر، گلی، محلہ اور قریبی نشانی','House number, street, neighbourhood and landmark')} value={customerInputs[job.id]?.address??loc?.address_details??''} onChange={e=>setCustomerInputs(p=>({...p,[job.id]:{...p[job.id],address:e.target.value,latitude:p[job.id]?.latitude??loc?.latitude,longitude:p[job.id]?.longitude??loc?.longitude}}))}/><div className="actions"><button type="button" className="outline small" onClick={()=>captureGps(job.id)}>{gps[job.id]==='loading'?'…':'◎ '+msg('GPS لوکیشن حاصل کریں','Get GPS location')}</button><button type="button" className="primary small" disabled={busy} onClick={()=>saveCustomerLocation(job).catch(fail)}>{msg('نجی پتہ محفوظ کریں','Save private address')}</button></div>{(customerInputs[job.id]?.latitude??loc?.latitude)!=null&&<small>{coordText({latitude:customerInputs[job.id]?.latitude??loc?.latitude,longitude:customerInputs[job.id]?.longitude??loc?.longitude})}</small>}</div>}
    {assigned&&loc&&<div className="safety-block"><b>📍 {msg('Customer کا نجی پتہ','Customer private address')}</b><p>{loc.address_details||job.area}</p>{loc.latitude!=null&&<a target="_blank" rel="noreferrer" href={mapUrl(loc.latitude,loc.longitude)}>{msg('نقشے پر کھولیں','Open map')} ↗</a>}</div>}
    {assigned&&['accepted','in_progress'].includes(job.status)&&<div className="safety-block"><b>🛰️ {msg('Provider Live Location','Provider live location')}</b><p>{msg('یہ صرف متعلقہ Customer کو نظر آئے گی۔ GPS اجازت اور کھلا ہوا App ضروری ہے۔','Visible only to the matching customer. GPS permission and an open app are required.')}</p><button className={live[job.id]?'danger small':'outline small'} onClick={()=>toggleLive(job)}>{live[job.id]?msg('Live Location بند کریں','Stop live location'):msg('Live Location شیئر کریں','Share live location')}</button></div>}
    {customer&&providerLoc?.sharing_enabled&&providerLoc.updated_at&&Date.now()-new Date(providerLoc.updated_at).getTime()<60000&&<div className="safety-block"><b>🛰️ {msg('Provider کی تازہ لوکیشن','Provider latest location')}</b><p>{coordText(providerLoc)} · {msg('تازہ','Fresh')}</p><a target="_blank" rel="noreferrer" href={mapUrl(providerLoc.latitude,providerLoc.longitude)}>{msg('نقشے پر دیکھیں','View on map')} ↗</a></div>}
    {customer&&['accepted','in_progress'].includes(job.status)&&<div className="safety-block"><b>🔐 {msg(phase==='start'?'کام شروع کرنے کا OTP':'کام مکمل کرنے کا OTP',phase==='start'?'Job start OTP':'Job completion OTP')}</b><p>{msg('OTP صرف متعلقہ Provider کو خود بتائیں۔ App اسے SMS نہیں بھیجتا۔','Share this OTP verbally only with the assigned provider. The app does not send SMS.')}</p><button className="outline small" disabled={busy} onClick={()=>generateOtp(job,phase)}>{msg('OTP بنائیں','Generate OTP')}</button>{otpCodes[job.id+':'+phase]&&<strong className="safety-otp">{otpCodes[job.id+':'+phase]}</strong>}</div>}
    {assigned&&['accepted','in_progress'].includes(job.status)&&<div className="safety-block"><b>🔐 {msg(job.status==='accepted'?'کام شروع کرنے کا OTP درج کریں':'کام مکمل کرنے کا OTP درج کریں',job.status==='accepted'?'Enter job start OTP':'Enter job completion OTP')}</b><div className="actions"><input inputMode="numeric" maxLength="6" placeholder="000000" value={otpInputs[job.id+':'+phase]||''} onChange={e=>setOtpInputs(p=>({...p,[job.id+':'+phase]:e.target.value.replace(/\D/g,'').slice(0,6)}))}/><button className="primary small" disabled={busy} onClick={()=>verifyOtp(job,phase)}>{msg('OTP تصدیق کریں','Verify OTP')}</button></div></div>}
    {['accepted','in_progress'].includes(job.status)&&<div className="safety-block safety-emergency"><b>🚨 {msg('Emergency SOS','ایمرجنسی SOS')}</b><p>{msg('خطرے یا ہنگامی صورتحال میں Admin کو الرٹ بھیجیں۔ یہ خودکار پولیس یا ایمبولینس سروس نہیں ہے۔','Send an alert to the app admin in an emergency. This is not an automatic police or ambulance dispatch service.')}</p><button className="danger small" disabled={busy} onClick={()=>sendSos(job)}>SOS</button></div>}
   </article>;
  })}</section>}
  {admin&&mode==='admin'&&<section className="panel safety-admin"><h3>🛡️ {msg('شناختی دستاویزات کی Admin Review','Admin identity document review')}</h3>{adminDocs.length?adminDocs.map(row=><article className="safety-review" key={row.user_id}><b>{row.profiles?.full_name||row.user_id}</b><p>{row.profiles?.phone||''} · CNIC: {row.cnic_number} · {row.review_status}</p><div className="actions">{Object.entries({cnic_front_path:msg('CNIC سامنے','CNIC front'),cnic_back_path:msg('CNIC پیچھے','CNIC back'),selfie_path:msg('Selfie','Selfie')}).map(([key,label])=>row.signed?.[key]&&<a key={key} target="_blank" rel="noreferrer" href={row.signed[key]}>{label} ↗</a>)}</div><textarea rows="2" placeholder={msg('Review note (optional)','Review note (optional)')} value={reviewNotes[row.user_id]||''} onChange={e=>setReviewNotes(p=>({...p,[row.user_id]:e.target.value}))}/>{row.review_status==='pending'&&<div className="actions"><button className="primary small" disabled={busy} onClick={()=>reviewDocuments(row,'approved')}>{msg('منظور کریں','Approve')}</button><button className="danger small" disabled={busy} onClick={()=>reviewDocuments(row,'rejected')}>{msg('مسترد کریں','Reject')}</button></div>}</article>):<p className="empty">{msg('کوئی دستاویز زیرِ review نہیں۔','No identity documents awaiting review.')}</p>}</section>}
  {admin&&<section className="panel safety-admin"><h3>🚨 {msg('Emergency SOS Alerts','ایمرجنسی SOS الرٹس')}</h3>{alerts.length?alerts.map(a=><article className="safety-review" key={a.id}><b>{a.service_requests?.title||a.request_id}</b><p>{a.details||msg('تفصیل نہیں دی گئی','No details provided')} · {a.status}</p><small>{new Date(a.created_at).toLocaleString()}</small>{a.status!=='resolved'&&<div className="actions"><button className="outline small" onClick={()=>updateAlert(a,'acknowledged')}>{msg('موصول ہونے کی تصدیق','Acknowledge')}</button><button className="primary small" onClick={()=>updateAlert(a,'resolved')}>{msg('حل شدہ','Resolve')}</button></div>}</article>):<p className="empty">{msg('کوئی SOS الرٹ نہیں۔','No SOS alerts.')}</p>}</section>}
 </section>;
}
