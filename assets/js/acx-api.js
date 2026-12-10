import {SUPABASE_URL,SUPABASE_ANON_KEY} from './config.js';
import {getBankToken,getSession,loginAccount,saveSession,saveBankToken} from './game-api.js?v=20261208bank1';
export async function rpc(name,args={}){const token=getBankToken();if(!token)throw new Error('BANK_AUTH_REQUIRED');const r=await fetch(`${SUPABASE_URL.replace(/\/$/,'')}/rest/v1/rpc/${name}`,{method:'POST',headers:{apikey:SUPABASE_ANON_KEY,Authorization:`Bearer ${SUPABASE_ANON_KEY}`,'Content-Type':'application/json'},body:JSON.stringify({p_token:token,...args})});const d=await r.json().catch(()=>null);if(!r.ok||d?.ok===false)throw new Error(d?.message||`요청 오류 ${r.status}`);return d;}
export function coinToSilver(v){const s=String(v).trim().replace(/(\.\d{3})0+$/,'$1');if(!/^-?\d+(?:\.\d{1,3})?$/.test(s))throw new Error('금액은 소수점 셋째 자리까지 입력하세요.');const neg=s.startsWith('-'),[whole,f='']=s.replace(/^-/,'').split('.');return (neg?-1n:1n)*(BigInt(whole)*1000n+BigInt(f.padEnd(3,'0')));}
export function silverToCoin(v){const n=BigInt(v);const a=n<0n?-n:n;return `${n<0n?'-':''}${a/1000n}${a%1000n?'.'+String(a%1000n).padStart(3,'0').replace(/0+$/,''):''}`;}
export function money(v){try{const n=BigInt(v),a=n<0n?-n:n,c=a/1000n,s=a%1000n;return `${n<0n?'−':''}${c?c.toLocaleString('ko-KR')+'코인':''}${c&&s?' ':''}${s?s.toLocaleString('ko-KR')+'실버':c?'':'0코인'}`;}catch{return '—';}}
export const coinMoney=v=>{try{return money(coinToSilver(v));}catch{return '—';}};
export const safeNum=v=>Number(v)||0;
export const getCash=()=>rpc('gemu_silver_cash');
export const silverMove=(kind,amount,id,recipient)=>rpc('gemu_silver_move',{p_kind:kind,p_silver:String(amount),p_request_id:id,p_recipient:recipient?.id??null,p_recipient_nickname:recipient?.nickname??null});
export const view=(symbol,period)=>rpc('acx_view',{p_symbol:symbol,p_period:period});
export const order=(symbol,side,kind,price,qty,id)=>rpc('acx_order',{p_symbol:symbol,p_side:side,p_kind:kind,p_price:price,p_qty:qty,p_request:id});
export const cancel=id=>rpc('acx_cancel',{p_order:id});
export const watch=(symbol,enabled)=>rpc('acx_watch_set',{p_symbol:symbol,p_enabled:enabled});
export const admin=(action,data={})=>rpc('acx_admin',{p_action:action,p_data:data});
export async function unlock(password){const p=getSession();if(!p?.id)throw new Error('홈에서 로그인하세요.');const r=await loginAccount(p.nickname,password);if(r.profile?.id!==p.id||!r.bank_token)throw new Error('계정 인증 실패');saveSession({...p,...r.profile,authVersion:2});saveBankToken(p.id,r.bank_token);return r;}
export const errors={BANK_AUTH_REQUIRED:'은행 인증이 필요합니다.',ACX_NO_FUNDS:'은행 통장 잔고가 부족합니다.',ACX_NO_SHARES:'매도 가능한 주식이 부족합니다.',ACX_BAD_ORDER:'주문 수량 또는 금액을 확인하세요.',ACX_PRICE_LIMIT:'상한가·하한가 범위 내의 가격을 입력하세요.',ACX_HALTED:'시장이 중단되었거나 종목 거래가 정지되었습니다.',ACX_CLOSED:'현재 휴장 중입니다.',ACX_DEV_ONLY:'개발자 권한이 필요합니다.',ACX_ORDER_LIMIT:'미체결 주문은 30개까지 가능합니다.',ACX_REQUEST_MISMATCH:'동일 요청 번호의 주문 내용이 다릅니다.',ACX_DELIST_NOTICE_REQUIRED:'거래정지 후 상장폐지 공지를 1시간 이상 공개해야 합니다.',ACX_SPLIT_FRACTION:'주식 수 또는 가격이 분할 비율에 맞지 않습니다.'};
export const errorText=e=>errors[e.message]||e.message||'처리 실패';
export function ping(kind){if(getBankToken()&&!document.hidden)rpc('acx_activity_ping',{p_kind:kind}).catch(()=>{});}
export function track(kind){ping(kind);setInterval(()=>ping(kind),300000);document.addEventListener('visibilitychange',()=>{if(!document.hidden)ping(kind);});}
