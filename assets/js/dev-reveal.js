import './gemutest-storage.js';
// 개발자 디버그 — 상대 패·배치 공개 설정
// 개발자 계정(authVersion 2 + is_developer === true) 이면서, 개발자 센터에서
// 그 계정의 옵션을 켜 두었을 때만 공개합니다. 일반 계정·비로그인 상태에서는
// localStorage 에 값이 남아 있어도 절대 공개하지 않습니다.
import { getSession, getBankToken } from './game-api.js';
import { testCenter } from './test-center-api.js?v=65';
let serverDebug=null;
if(getBankToken()) { try { serverDebug=await testCenter('debug_status'); } catch {} }
const loadedProfile=getSession()?.id;
export function isTesterDebugGame(game){return Boolean(serverDebug && !serverDebug.developer && loadedProfile===getSession()?.id && serverDebug.debug.includes(game));}

/** 게임별 localStorage 설정 키 앞부분 (뒤에 계정 id 또는 닉네임이 붙습니다) */
export const DEV_REVEAL_SETTINGS = {
  rummikub: 'rummikub-show-cpu-hand:',
  onecard: 'onecard-show-cpu-hand:',
  blackjack: 'blackjack-show-dealer-hand:',
  battleship: 'battleship-show-enemy-ships:'
};

/** 현재 저장된 프로필이 개발자 계정인지 확인합니다. */
export function isDeveloperAccount(profile = getSession()) {
  return Boolean(
    profile &&
    profile.authVersion === 2 &&
    profile.is_developer === true
  );
}

/**
 * 한 게임의 설정 키 목록(계정 id·닉네임)을 만듭니다.
 * 두 값에 모두 저장해 두어 닉네임이 바뀌어도 설정이 유지됩니다.
 */
export function devRevealKeys(game, profile) {
  const prefix = DEV_REVEAL_SETTINGS[game];

  if (!prefix || !profile) return [];

  const identifiers = [profile.id, profile.nickname]
    .filter(value =>
      value !== null &&
      value !== undefined &&
      String(value).trim() !== ''
    )
    .map(value => String(value));

  return [...new Set(identifiers)].map(identifier => prefix + identifier);
}

/**
 * 해당 게임에서 상대 패·배치를 공개해도 되는지 확인합니다.
 * 개발자 계정이 아니면 저장된 값과 관계없이 항상 false 입니다.
 */
export function isDevRevealEnabled(game, profile = getSession()) {
  if (profile?.id===loadedProfile && serverDebug?.debug.includes(game)) return true;
  if (!isDeveloperAccount(profile)) return false;

  const keys = devRevealKeys(game, profile);

  if (!keys.length) return false;

  try {
    return keys.some(key => GTS.local.getItem(key) === 'true');
  } catch (error) {
    console.error('개발자 디버그 설정을 읽지 못했습니다:', error);

    return false;
  }
}

/** 디버그 공개를 켠 상태를 알려 주는 배지를 표시하거나 숨깁니다. */
export function setDevRevealBadge(visible, id = 'dev-reveal-badge') {
  if (typeof document === 'undefined') return;

  const badge = document.getElementById(id);

  if (badge) badge.hidden = !visible;
}
