import './gemutest-storage.js';
import {
  SUPABASE_URL,
  SUPABASE_ANON_KEY
} from './config.js';

const base = `${SUPABASE_URL.replace(/\/$/, '')}/rest/v1/rpc/`;

async function rpc(name, body = {}) {
  if (
    !SUPABASE_URL ||
    !SUPABASE_ANON_KEY ||
    SUPABASE_URL.includes('YOUR_')
  ) {
    throw new Error(
      'assets/js/config.js의 Supabase 설정을 확인해 주세요.'
    );
  }

  let response;

  try {
    response = await fetch(base + name, {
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
    throw new Error(
      data?.message ||
      data?.details ||
      data?.hint ||
      '요청에 실패했어요.'
    );
  }

  if (data?.ok === false) {
    throw new Error(data.message || '요청에 실패했어요.');
  }

  return data;
}

// 가입 제한을 위한 브라우저별 식별값. 사용자가 브라우저 데이터를 지우면
// 바뀔 수 있으므로 강력한 신원 인증 수단으로 사용하지 않습니다.
function getRegistrationDeviceId() {
  const storageKey = 'gemu-registration-device-id-v1';

  try {
    const existing = GTS.local.getItem(storageKey);
    if (existing && /^[A-Za-z0-9-]{16,80}$/.test(existing)) {
      return existing;
    }

    const bytes = new Uint8Array(16);
    crypto.getRandomValues(bytes);
    const newId = Array.from(bytes, b => b.toString(16).padStart(2, '0')).join('');
    GTS.local.setItem(storageKey, newId);
    return newId;
  } catch {
    throw new Error('가입 제한용 브라우저 정보를 저장할 수 없어요. 브라우저 저장소 설정을 확인해 주세요.');
  }
}

// 일반 가입: '비밀번호'
// 관리자 전용 특수 가입: '비밀번호/특수코드' (코드는 서버로만 전송)
export const registerAccount = (nickname, password) => {
  const slash = password.indexOf('/');
  const passwordOnly = slash >= 0 ? password.slice(0, slash) : password;
  const specialCode = slash >= 0 ? password.slice(slash + 1) : '';

  return rpc('gemu_bank_register', {
    p_nickname: nickname,
    p_password: passwordOnly,
    p_owner_code: specialCode,
    p_device_id: getRegistrationDeviceId()
  });
};

export const loginAccount = (nickname, password) =>
  rpc('gemu_bank_login', {
    p_nickname: nickname,
    p_password: password
  });

export const getSettings = () =>
  rpc('get_game_settings');

export const getAnnouncement = () =>
  rpc('get_game_announcement');

export const teacherSaveAnnouncement = (
  code,
  enabled,
  message
) =>
  rpc('teacher_update_announcement', {
    p_code: code,
    p_enabled: enabled,
    p_message: message
  });

/* 건의사항 관련 API */

export const submitSuggestion = (
  nickname,
  category,
  message
) =>
  rpc('submit_game_suggestion', {
    p_nickname: nickname,
    p_category: category,
    p_message: message
  });

export const teacherGetSuggestions = code =>
  rpc('teacher_get_suggestions', {
    p_code: code
  });

export const teacherSetSuggestionResolved = (
  code,
  suggestionId,
  resolved
) =>
  rpc('teacher_set_suggestion_resolved', {
    p_code: code,
    p_suggestion_id: suggestionId,
    p_resolved: resolved
  });

/* 교사 관리 API */

export const teacherGetAccounts = code =>
  rpc('teacher_get_accounts', {
    p_code: code
  });

export const teacherGrantCoins = (
  code,
  nickname,
  amount,
  reason
) =>
  rpc('teacher_grant_coins', {
    p_code: code,
    p_nickname: nickname,
    p_amount: amount,
    p_reason: reason
  });

/* 교사: XP 지급 (52번 SQL) */
export const teacherGrantXp = (
  code,
  nickname,
  amount,
  reason
) =>
  rpc('teacher_grant_xp', {
    p_code: code,
    p_nickname: nickname,
    p_amount: amount,
    p_reason: reason
  });

export const teacherSaveSettings = (
  code,
  omok,
  rummikub
) =>
  rpc('teacher_update_settings', {
    p_code: code,
    p_omok: omok,
    p_rummikub: rummikub
  });

export const teacherSetShortcut = (code, enabled) =>
  rpc('teacher_set_shortcut', {
    p_code: code,
    p_enabled: enabled
  });

export const teacherSetAccountRole = (
  code,
  nickname,
  enabled
) =>
  rpc('teacher_set_account_role', {
    p_code: code,
    p_nickname: nickname,
    p_enabled: enabled
  });

export const developerSetAccount = (
  developerCode,
  nickname,
  enabled
) =>
  rpc('developer_set_account', {
    p_developer_code: developerCode,
    p_nickname: nickname,
    p_enabled: enabled
  });

export const teacherFlagNickname = (
  code,
  nickname
) =>
  rpc('teacher_flag_nickname', {
    p_code: code,
    p_nickname: nickname
  });

export const teacherCreateDeleteChallenge = (
  code,
  nickname
) =>
  rpc('teacher_create_delete_challenge', {
    p_code: code,
    p_nickname: nickname
  });

export const teacherDeleteAccount = (
  code,
  developerCode,
  nickname,
  challenge
) =>
  rpc('teacher_delete_account', {
    p_code: code,
    p_developer_code: developerCode,
    p_nickname: nickname,
    p_challenge: challenge
  });

/* 로그인 세션 */

export function getSession() {
  try {
    return JSON.parse(
      GTS.local.getItem('arcade-profile') || 'null'
    );
  } catch {
    return null;
  }
}

export function saveSession(profile) {
  GTS.local.setItem(
    'arcade-profile',
    JSON.stringify(profile)
  );
}

export function clearSession() {
  const token = getBankToken();
  GTS.local.removeItem('arcade-profile');
  GTS.local.removeItem(BANK_KEY);
  if (token) rpc('gemu_bank_logout', { p_token: token }).catch(() => {});
}

export function requirePassword(password) {
  return /^[A-Za-z0-9]{4,8}$/.test(password);
}

export function requireNickname(nickname) {
  return nickname.length >= 1 && nickname.length <= 16;
}

/**
 * 오목 / 루미큐브 승리 보상 요청
 * 서버에서 코인과 XP를 지급하도록 요청합니다.
 */
export async function awardGameWin(gameName, matchId) {
  if (!['omok', 'rummikub'].includes(gameName)) {
    throw new Error('지원하지 않는 게임입니다.');
  }

  if (!matchId) {
    throw new Error('게임 판 ID가 없습니다.');
  }

  const profile = getSession();

  if (!profile?.nickname) {
    throw new Error('먼저 게임 계정에 로그인해 주세요.');
  }

  const result = await rpc('award_game_win', {
    p_nickname: profile.nickname,
    p_game_name: gameName,
    p_match_id: matchId
  });

  // 서버가 성공을 반환했을 때만 세션에 최신 잔액을 반영합니다.
  if (result.ok) {
    saveSession({
      ...profile,
      coins: result.coins,
      xp: result.xp
    });
  }

  return result;
}

/* ---------- 교사: 상점 가격 관리 (50번 SQL) ---------- */

export const teacherGetShopPrices = code =>
  rpc('teacher_get_shop_prices', {
    p_code: code
  });

export const teacherSetShopPrice = (code, kind, itemId, price) =>
  rpc('teacher_set_shop_price', {
    p_code: code,
    p_kind: kind,
    p_item_id: itemId,
    p_price: price
  });

/* 꾸미기 아이템의 가격·등급·필요 레벨을 한 번에 저장합니다 (52번 SQL).
   null 을 넣은 항목은 지금 값을 그대로 둡니다. */
export const teacherSetAvatarItemMeta = (
  code,
  itemId,
  price,
  rarity,
  minLevel
) =>
  rpc('teacher_set_avatar_item_meta', {
    p_code: code,
    p_item_id: itemId,
    p_price: price,
    p_rarity: rarity,
    p_min_level: minLevel
  });

export const getShopToolPrices = () =>
  rpc('get_shop_tool_prices', {});

/* 은행 인증은 기존 프로필 캐시와 별도로 저장: 게임 보상/상점 저장에 덮이지 않음. */
const BANK_KEY = 'gemu-bank-auth-v1';
export function saveBankToken(id, token) {
  if (id && /^[0-9a-f]{64}$/.test(token || '')) {
    GTS.local.setItem(BANK_KEY, JSON.stringify({ id, token }));
  } else { GTS.local.removeItem(BANK_KEY); }
}
export function getBankToken() {
  try {
    const a = JSON.parse(GTS.local.getItem(BANK_KEY) || 'null');
    return a && a.id === getSession()?.id && /^[0-9a-f]{64}$/.test(a.token) ? a.token : null;
  } catch { return null; }
}
export const getCashStats = nickname => rpc('get_arcade_game_stats', { p_nickname: nickname });
export const getBankState = () => rpc('gemu_bank_state', { p_token: getBankToken() });
export const searchBankUsers = query => rpc('gemu_bank_search', { p_token: getBankToken(), p_query: query });
export const bankMove = (kind, amount, requestId, recipient = null) => rpc('gemu_bank_move', {
  p_token: getBankToken(), p_kind: kind, p_amount: amount, p_request_id: requestId,
  p_recipient: recipient?.id ?? null, p_recipient_nickname: recipient?.nickname ?? null
});
export const formatCoins = value => {
  try { return BigInt(value).toLocaleString('ko-KR'); } catch { return '—'; }
};

// Arcade release notes
export const readArcadeVersion = (logs=false) => rpc("arcade_version_read_20261209", {p_logs:logs});
export const manageArcadeVersion = (code,action,data={}) => rpc("arcade_version_manage_20261209", {p_code:code,p_action:action,p_data:data});

export const getPublicSuggestions = () => rpc('get_public_game_suggestions');
export const teacherSaveSuggestionReply = (code, id, resolved, reply) => rpc('teacher_save_suggestion_reply', {p_code:code,p_suggestion_id:id,p_resolved:resolved,p_reply:reply});
