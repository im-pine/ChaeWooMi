import { hostPatterns, type SiteConfig } from './siteConfig';

/**
 * 외부 사이트 기억 (사용자 결정 2026-12-13: 사이트별 허용).
 * 사용자가 "이 사이트는 항상 읽기"를 허용한 사이트에서, 전에 동기화한 공고 주소로 돌아오면 자동으로 동기화한다.
 * 같은 사이트의 다른 페이지는 읽지 않는다 (WEB-002: 비허용 · 미연동 페이지 자동 수집 금지)
 */

/** 콘텐츠 스크립트 → background: 이 탭을 동기화해도 되는가 (팝업에서 누름 · 기억한 공고) */
export const EXTERNAL_START = 'chaewoomi-external-start';
/** 팝업 → background: 이 탭을 지금 동기화한다 (스크립트를 넣기 직전에 알린다) */
export const EXTERNAL_SYNC = 'chaewoomi-external-sync';
/** `storage.local`에 두는 동기화한 공고 주소 목록 (해시 뺀 주소, 오래된 것부터) */
export const REMEMBERED_KEY = 'rememberedExternal';
export const EXTERNAL_AUTO_SCRIPT_ID = 'chaewoomi-external-auto';
const MAX_REMEMBERED = 300;

/** 해시를 뺀 주소. 같은 공고인지 이 값으로 본다 */
export const pageKey = (url: string) => url.split('#')[0] ?? url;

/** 동기화한 공고 주소를 목록 끝에 넣는다 (같은 주소는 한 번, 오래된 것부터 잊는다) */
export function remember(list: string[], url: string): string[] {
  const key = pageKey(url);
  return [...list.filter((item) => item !== key), key].slice(-MAX_REMEMBERED);
}

/** 그 주소의 사이트 권한 패턴 (`https://careers.example.com/*`). https가 아니면 null */
export function originPattern(url: string): string | null {
  try {
    const parsed = new URL(url);
    return parsed.protocol === 'https:' ? `${parsed.origin}/*` : null;
  } catch {
    return null;
  }
}

/** 허용된 권한 중 사용자가 "항상 읽기"로 허용한 외부 사이트 (지정 사이트 · 선택 권한 전체 패턴은 뺀다) */
export function grantedExternalOrigins(
  granted: string[],
  config: SiteConfig,
  manifestHosts: string[] = [],
): string[] {
  const designated = new Set([...hostPatterns(config), ...manifestHosts]);
  return granted.filter(
    (origin) =>
      origin !== 'https://*/*' && !designated.has(origin) && origin.startsWith('https://'),
  );
}
