// Optional feed bridge. Server only. No keys in the repo or browser.
// ACX_FEED_PROVIDER = naver (권장, 키 불필요) | yahoo (키 불필요·브라우저 UA 필요) | twelvedata | generic
//  - naver:  국내 m.stock.naver.com /api/stock/{code}/basic, 해외 api.stock.naver.com /stock/{ticker}.{O|N}/basic
//  - yahoo:  query1.finance.yahoo.com /v8/finance/chart/{ticker[.KS]}  ※ UA를 브라우저 문자열로 보내지 않으면 429
//  - twelvedata: ACX_PROVIDER_KEY 필요 (KRX는 유료 플랜)
//  - generic: ACX_PROVIDER_URL 이 {price:number,observed_at:string} 를 ?symbol=&exchange= 로 돌려줘야 함
// 모든 제공처는 "관측 시각"을 함께 줘야 한다. 수신 시각으로 대체하지 않는다.
const env=(k:string)=>Deno.env.get(k)||'';
const UA=env('ACX_PROVIDER_UA')||'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36';
const symbols=[{symbol:'HSEX',ticker:'005930',exchange:'KRX'},{symbol:'SKTC',ticker:'000660',exchange:'KRX'},{symbol:'ADLT',ticker:'AAPL',exchange:'NASDAQ'}];
const json=(data:unknown,status=200)=>new Response(JSON.stringify(data),{status,headers:{'content-type':'application/json'}});
const num=(v:unknown)=>Number(String(v??'').replace(/,/g,'').trim());
// 네이버 해외 종목 코드: 나스닥 .O, 뉴욕 .N, 아멕스 .A
const naverTicker=(t:{ticker:string,exchange:string})=>t.exchange==='KRX'?t.ticker:t.ticker+(t.exchange==='NYSE'?'.N':t.exchange==='AMEX'?'.A':'.O');
async function getQuote(t:{symbol:string,ticker:string,exchange:string}){
 const provider=env('ACX_FEED_PROVIDER');let url:URL;const headers:Record<string,string>={};let price:number;let time:Date;let source=provider;
 if(provider==='naver'){
  url=new URL(t.exchange==='KRX'?`https://m.stock.naver.com/api/stock/${t.ticker}/basic`:`https://api.stock.naver.com/stock/${naverTicker(t)}/basic`);
  headers['user-agent']=UA;headers['accept']='application/json';
  const response=await fetch(url,{headers,signal:AbortSignal.timeout(10000)});if(!response.ok)throw new Error(`Provider HTTP ${response.status}`);
  const d=await response.json() as {closePrice?:unknown,localTradedAt?:string};
  price=num(d.closePrice);time=new Date(d.localTradedAt??'');source=t.exchange==='KRX'?'naver:m.stock:basic':'naver:api.stock:basic';
 }else if(provider==='yahoo'){
  url=new URL(`https://query1.finance.yahoo.com/v8/finance/chart/${t.ticker}${t.exchange==='KRX'?'.KS':''}`);
  url.searchParams.set('interval','1m');url.searchParams.set('range','1d');
  headers['user-agent']=UA;headers['accept']='application/json';
  const response=await fetch(url,{headers,signal:AbortSignal.timeout(10000)});if(!response.ok)throw new Error(`Provider HTTP ${response.status}`);
  const d=await response.json() as {chart?:{result?:[{meta?:{regularMarketPrice?:number,regularMarketTime?:number}}]}};
  const meta=d.chart?.result?.[0]?.meta;price=num(meta?.regularMarketPrice);time=new Date(Number(meta?.regularMarketTime)*1000);source='yahoo:chart:v8';
 }else if(provider==='twelvedata'){
  const key=env('ACX_PROVIDER_KEY');if(!key)throw new Error('Provider key not configured');url=new URL('https://api.twelvedata.com/quote');url.searchParams.set('symbol',t.ticker);url.searchParams.set('exchange',t.exchange);url.searchParams.set('apikey',key);
  const response=await fetch(url,{headers,signal:AbortSignal.timeout(10000)});if(!response.ok)throw new Error(`Provider HTTP ${response.status}`);const d=await response.json();if(d.status==='error')throw new Error('Provider returned error');
  price=Number(d.close);time=new Date(Number(d.timestamp)*1000);
 }else if(provider==='generic'){
  url=new URL(env('ACX_PROVIDER_URL'));if(url.protocol!=='https:')throw new Error('HTTPS provider required');url.searchParams.set('symbol',t.ticker);url.searchParams.set('exchange',t.exchange);if(env('ACX_PROVIDER_KEY'))headers.Authorization=`Bearer ${env('ACX_PROVIDER_KEY')}`;
  const response=await fetch(url,{headers,signal:AbortSignal.timeout(10000)});if(!response.ok)throw new Error(`Provider HTTP ${response.status}`);const d=await response.json();if(d.status==='error')throw new Error('Provider returned error');
  price=Number(d.price);time=new Date(d.observed_at);
 }else throw new Error('Provider not configured');
 // Provider observation timestamp required; fetch time is not a substitute.
 if(!Number.isFinite(price)||price<=0||!Number.isFinite(time.valueOf())||time.valueOf()>Date.now()+300000)throw new Error('Invalid quote or observation timestamp');
 return{price,observed:time.toISOString(),source};
}
Deno.serve(async(req)=>{
 if(req.method!=='POST')return json({error:'POST required'},405);
 const secret=env('ACX_FEED_SECRET');if(!secret||req.headers.get('x-acx-feed-secret')!==secret)return json({error:'Unauthorized'},401);
 const url=env('SUPABASE_URL'),key=env('SUPABASE_SERVICE_ROLE_KEY');if(!url||!key)return json({error:'Server configuration missing'},503);
 const result=await Promise.all(symbols.map(async(t)=>{try{const q=await getQuote(t);const r=await fetch(`${url}/rest/v1/rpc/acx_feed_service`,{method:'POST',headers:{apikey:key,Authorization:`Bearer ${key}`,'Content-Type':'application/json'},body:JSON.stringify({p_symbol:t.symbol,p_price:q.price,p_observed:q.observed,p_source:q.source}),signal:AbortSignal.timeout(10000)});if(!r.ok)throw new Error(`Database HTTP ${r.status}`);return{symbol:t.symbol,updated:await r.json()};}catch(e){return{symbol:t.symbol,error:e instanceof Error?e.message:'Feed failed'};}}));
 return json({results:result},result.every(x=>'error' in x)?502:200);
});
