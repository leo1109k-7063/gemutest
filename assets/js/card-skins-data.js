import './gemutest-storage.js';
/* =========================================================
   포커 카드 스킨 데이터 (그림자 없음 · 부수 효과 없음)
   ---------------------------------------------------------
   · 카드게임 4종(솔리테어 · 프리셀 · 원카드 · 블랙잭), 상점, 교사 페이지가 함께 씁니다.
   · 실제 모양(CSS)은 assets/css/card-skins.css 에 있습니다.
   · 서버(Supabase) 카탈로그: supabase-working/50_shop_teacher_price_and_card_skins.sql
     아직 SQL 을 실행하지 않았어도 기본 카드(classic)만으로 정상 동작합니다.
   ========================================================= */
import { SUPABASE_URL, SUPABASE_ANON_KEY } from './config.js';

/** 기본 스킨 + 판매 스킨 5종 (id 는 서버 카탈로그 id 와 같아야 합니다) */
export const CARD_SKINS = [
  {
    id: 'classic',
    name: '클래식 화이트',
    desc: '기본 지급 · 지금까지 쓰던 흰 카드',
    price: 0,
    isDefault: true
  },
  {
    id: 'royal',
    name: '로열 골드',
    desc: '아이보리 카드에 금장 이중 테두리, 왕관 문양 뒷면',
    price: 10
  },
  {
    id: 'sakura',
    name: '벚꽃 파스텔',
    desc: '연분홍 물결 앞면과 꽃잎이 흩날리는 뒷면',
    price: 10
  },
  {
    id: 'cyber',
    name: '네온 사이버',
    desc: '검은 카드에 청록·자홍 네온, 격자 회로 뒷면',
    price: 12
  },
  {
    id: 'vintage',
    name: '빈티지 카지노',
    desc: '크림 종이 카드에 짙은 녹색 테이블, 자주색 줄무늬 뒷면',
    price: 12
  },
  {
    id: 'holo',
    name: '홀로그램',
    desc: '무지개 포일이 흐르는 카드와 은은한 무지갯빛 뒷면',
    price: 15
  }
];

export const CARD_SKIN_IDS = CARD_SKINS.map(s => s.id);
export const DEFAULT_CARD_SKIN = 'classic';

const STORAGE_KEY = 'card-skin';
const storageKey = profileId => `card-skin-${profileId}`;

export function getCardSkin(id) {
  return CARD_SKINS.find(s => s.id === id) || CARD_SKINS[0];
}

export function isCardSkin(id) {
  return CARD_SKIN_IDS.includes(id);
}

/** 마지막으로 고른 스킨 (계정별 → 공용 순서) */
export function storedCardSkinId(profileId = null) {
  try {
    if (profileId) {
      const own = GTS.local.getItem(storageKey(profileId));
      if (own && isCardSkin(own)) return own;
    }
    const shared = GTS.local.getItem(STORAGE_KEY);
    if (shared && isCardSkin(shared)) return shared;
  } catch {}
  return DEFAULT_CARD_SKIN;
}

/** 화면에 스킨을 입힙니다. classic 은 클래스를 붙이지 않아 기존 모양 그대로입니다. */
export function applyCardSkin(id, { persist = true, profileId = null } = {}) {
  const skinId = isCardSkin(id) ? id : DEFAULT_CARD_SKIN;
  const root = document.documentElement;

  CARD_SKIN_IDS.forEach(skin => root.classList.remove(`pcskin-${skin}`));
  root.classList.add(`pcskin-${skinId}`);
  root.dataset.pokercard = skinId;

  if (persist) {
    try {
      GTS.local.setItem(STORAGE_KEY, skinId);
      if (profileId) GTS.local.setItem(storageKey(profileId), skinId);
    } catch {}
  }
  return skinId;
}

/** 상점·스킨 창에서 쓰는 작은 카드 미리보기 (앞면 A♥ + 뒷면) */
export function previewHTML(id, width = 58) {
  const skinId = isCardSkin(id) ? id : DEFAULT_CARD_SKIN;
  return `<span class="pcs-prev pcskin-${skinId}" style="--cw:${Number(width) || 58}px" aria-hidden="true">`
    + '<span class="pcs-prev-card"><span class="cg-card-face red up">'
    + '<span class="cg-card-rank">A</span>'
    + '<span class="cg-card-suit">♥</span>'
    + '<span class="cg-card-center">♥</span>'
    + '</span></span>'
    + '<span class="pcs-prev-card"><span class="cg-card-back"></span></span>'
    + '</span>';
}

/* ---------------- 서버 통신 ---------------- */

const rpcUrl = name => `${SUPABASE_URL.replace(/\/$/, '')}/rest/v1/rpc/${name}`;

async function rpc(name, body) {
  let response;
  try {
    response = await fetch(rpcUrl(name), {
      method: 'POST',
      headers: {
        apikey: SUPABASE_ANON_KEY,
        Authorization: `Bearer ${SUPABASE_ANON_KEY}`,
        'Content-Type': 'application/json'
      },
      body: JSON.stringify(body)
    });
  } catch {
    throw new Error('서버에 연결하지 못했어요.');
  }

  const data = await response.json().catch(() => null);

  if (!response.ok) {
    const message = data?.message || data?.details || '';
    if (/Could not find the function/i.test(message)) {
      throw new Error('카드 스킨 SQL(50번)이 아직 적용되지 않았어요.');
    }
    throw new Error(message || '서버 요청에 실패했어요.');
  }
  if (data?.ok === false) {
    throw new Error(data?.message || '요청에 실패했어요.');
  }
  return data;
}

/** 계정 보유 스킨 · 코인 (서버) */
export function fetchCardSkins(profileId) {
  return rpc('get_card_skins', { p_profile_id: profileId });
}

/** 카드 스킨 구매 (서버) */
export function buyCardSkin(profileId, skinId) {
  return rpc('buy_card_skin', {
    p_profile_id: profileId,
    p_skin_id: skinId
  });
}

/** 서버 없이 화면만 그릴 때 쓰는 보유 목록 (기본 스킨만) */
export function fallbackOwned() {
  return new Set(CARD_SKINS.filter(s => s.isDefault).map(s => s.id));
}
