import '../gemutest-storage.js';
/* =========================================================
   landing/rewards.js — 코인·XP 지급, 기체 보유/구매 (Supabase RPC 51번)
   ========================================================= */
import { SUPABASE_URL, SUPABASE_ANON_KEY } from '../config.js';

const URL_BASE = SUPABASE_URL.replace(/\/$/, '');

export function getProfile() {
  try {
    const p = JSON.parse(GTS.local.getItem('arcade-profile') || 'null');
    return p && p.nickname ? p : null;
  } catch { return null; }
}

function saveCoins(coins) {
  const p = getProfile();
  if (!p) return;
  p.coins = Number(coins);
  GTS.local.setItem('arcade-profile', JSON.stringify(p));
}

async function rpc(name, body) {
  let response;
  try {
    response = await fetch(`${URL_BASE}/rest/v1/rpc/${name}`, {
      method: 'POST',
      headers: {
        apikey: SUPABASE_ANON_KEY,
        Authorization: `Bearer ${SUPABASE_ANON_KEY}`,
        'Content-Type': 'application/json'
      },
      body: JSON.stringify(body)
    });
  } catch (e) {
    return { ok: false, offline: true, message: '서버에 연결할 수 없습니다.' };
  }
  const data = await response.json().catch(() => null);
  if (!response.ok) {
    const message = data?.message || data?.details || data?.hint || '서버 요청에 실패했습니다.';
    return { ok: false, http: response.status, message, missing: response.status === 404 || /Could not find the function|schema cache/i.test(message) };
  }
  return data || { ok: false, message: '빈 응답' };
}

/** 로그인한 계정의 기체 목록·코인. 실패하면 A220만 있는 게스트 모드. */
export async function fetchHangar() {
  const profile = getProfile();
  if (!profile) return { ok: false, guest: true, coins: 0, aircraft: [], message: '로그인하면 다른 기체를 살 수 있어요.' };
  const data = await rpc('get_aircraft_catalog', { p_nickname: profile.nickname });
  if (!data?.ok) return { ok: false, guest: false, coins: Number(profile.coins) || 0, aircraft: [], message: data?.message || '기체 목록을 불러오지 못했습니다.', missing: data?.missing };
  return data;
}

export async function buyAircraft(aircraftId) {
  const profile = getProfile();
  if (!profile) return { ok: false, message: '로그인이 필요합니다.' };
  const data = await rpc('buy_aircraft', { p_nickname: profile.nickname, p_aircraft_id: aircraftId });
  if (data?.ok && data.coins != null) saveCoins(data.coins);
  return data;
}

/** 착륙(또는 실패) 보상. 서버가 난이도·점수로 코인/XP를 계산합니다. */
export async function claimLandingReward({ score, difficulty, aircraftId, airport, runway, outcome, matchId, gate }) {
  const profile = getProfile();
  if (!profile) return { ok: false, guest: true, message: '로그인하면 코인과 XP를 받을 수 있어요.' };
  const data = await rpc('claim_landing3d_reward', {
    p_nickname: profile.nickname,
    p_score: Math.max(0, Math.min(100, Math.round(score))),
    p_difficulty: difficulty,
    p_aircraft_id: aircraftId,
    p_airport: airport,
    p_runway: runway,
    p_outcome: outcome,
    p_match_id: matchId,
    p_gate: gate || null
  });
  if (data?.ok && data.coins != null) saveCoins(data.coins);
  return data;
}

/** 실패/복행 등 XP만 받는 경우 (51번 SQL이 없으면 조용히 무시) */
export async function claimAttemptXP({ difficulty, outcome, matchId }) {
  return claimLandingReward({ score: 0, difficulty, aircraftId: 'a220', airport: '', runway: '', outcome, matchId });
}

export function newMatchId() {
  if (crypto?.randomUUID) return crypto.randomUUID();
  return `${Date.now()}-${Math.random().toString(36).slice(2)}-landing3d`;
}
