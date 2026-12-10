// Optional feed bridge. Server only. No keys in the repo or browser.
// ACX_FEED_PROVIDER=twelvedata or generic. Enable only when the provider permits this use.
// Generic endpoint must return {price:number,observed_at:string} for ?symbol=... .
const env=(k:string)=>Deno.env.get(k)||'';
const symbols=[{symbol:'HSEX',ticker:'005930',exchange:'KRX'},{symbol:'SKTC',ticker:'000660',exchange:'KRX'},{symbol:'ADLT',ticker:'AAPL',exchange:'NASDAQ'}];
const json=(data:unknown,status=200)=>new Response(JSON.stringify(data),{status,headers:{'content-type':'application/json'}});
async function getQuote(t:{symbol:string,ticker:string,exchange:string}){
 const provider=env('ACX_FEED_PROVIDER');let url:URL;const headers:Record<string,string>={};
 if(provider==='twelvedata'){
  const key=env('ACX_PROVIDER_KEY');if(!key)throw new Error('Provider key not configured');url=new URL('https://api.twelvedata.com/quote');url.searchParams.set('symbol',t.ticker);url.searchParams.set('exchange',t.exchange);url.searchParams.set('apikey',key);
 }else if(provider==='generic'){
  url=new URL(env('ACX_PROVIDER_URL'));if(url.protocol!=='https:')throw new Error('HTTPS provider required');url.searchParams.set('symbol',t.ticker);url.searchParams.set('exchange',t.exchange);if(env('ACX_PROVIDER_KEY'))headers.Authorization=`Bearer ${env('ACX_PROVIDER_KEY')}`;
 }else throw new Error('Provider not configured');
 const response=await fetch(url,{headers,signal:AbortSignal.timeout(10000)});if(!response.ok)throw new Error(`Provider HTTP ${response.status}`);const d=await response.json();if(d.status==='error')throw new Error('Provider returned error');
 const price=Number(provider==='twelvedata'?d.close:d.price);const time=provider==='twelvedata'?new Date(Number(d.timestamp)*1000):new Date(d.observed_at);
 // Provider observation timestamp required; fetch time is not a substitute.
 if(!Number.isFinite(price)||price<=0||!Number.isFinite(time.valueOf())||time.valueOf()>Date.now()+300000)throw new Error('Invalid quote or observation timestamp');
 return{price,observed:time.toISOString(),source:provider};
}
Deno.serve(async(req)=>{
 if(req.method!=='POST')return json({error:'POST required'},405);
 const secret=env('ACX_FEED_SECRET');if(!secret||req.headers.get('x-acx-feed-secret')!==secret)return json({error:'Unauthorized'},401);
 const url=env('SUPABASE_URL'),key=env('SUPABASE_SERVICE_ROLE_KEY');if(!url||!key)return json({error:'Server configuration missing'},503);
 const result=await Promise.all(symbols.map(async(t)=>{try{const q=await getQuote(t);const r=await fetch(`${url}/rest/v1/rpc/acx_feed_service`,{method:'POST',headers:{apikey:key,Authorization:`Bearer ${key}`,'Content-Type':'application/json'},body:JSON.stringify({p_symbol:t.symbol,p_price:q.price,p_observed:q.observed,p_source:q.source}),signal:AbortSignal.timeout(10000)});if(!r.ok)throw new Error(`Database HTTP ${r.status}`);return{symbol:t.symbol,updated:await r.json()};}catch(e){return{symbol:t.symbol,error:e instanceof Error?e.message:'Feed failed'};}}));
 return json({results:result},result.every(x=>'error' in x)?502:200);
});
