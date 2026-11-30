import type { JobPageMessage } from './protocol';

/**
 * 공고를 식별하는 데 필요한 주소 쿼리만 남긴다. 나머지(세션 · 추적 · 토큰)는 지운다.
 * 이름은 대소문자를 가리지 않는다 — 잡코리아 지원 완료 화면은 `gNo`로 온다 (실측: 방문 기록 13건 모두 공고 번호와 같음)
 */
export const POSTING_QUERY_KEYS = ['rec_idx', 'gno', 'gi_no'];

const SENSITIVE_PATTERNS: RegExp[] = [
  /\beyJ[\w-]+\.[\w-]+\.[\w-]+/g, // JWT
  /[\w.+-]+@[\w-]+(\.[\w-]+)+/g, // 이메일
  /\b01[016789][-\s]?\d{3,4}[-\s]?\d{4}\b/g, // 휴대전화
  /\b[A-Za-z0-9_-]{32,}\b/g, // 긴 토큰 · 키
];

const MAX_COMPANY_LENGTH = 100;
const MAX_COMPANIES = 5;
const MAX_TITLE_LENGTH = 200;
/** 공고 원문 상한. Chrome → 호스트 메시지는 더 크게 되지만 요청에 붙이기 알맞은 길이로 자른다 */
const MAX_TEXT_LENGTH = 20_000;

/** 주소에서 허용한 쿼리만 남기고 계정 정보 · 해시를 지운다 */
export function sanitizeUrl(raw: string): string {
  const url = new URL(raw);
  url.username = '';
  url.password = '';
  url.hash = '';
  for (const key of [...url.searchParams.keys()]) {
    if (!POSTING_QUERY_KEYS.includes(key.toLowerCase())) url.searchParams.delete(key);
  }
  return url.toString();
}

/** 외부 사이트 주소에서 지울 쿼리 이름 (로그인 · 추적) */
const SENSITIVE_QUERY = /token|session|auth|key|sig|secret|password|code|email|utm_|^ref|clid/i;
const MAX_QUERY_VALUE = 64;

/**
 * 외부 사이트 주소: 공고 번호가 어떤 쿼리로 오는지 몰라 지정 사이트처럼 허용 목록으로 거를 수 없다.
 * 로그인 · 추적 쿼리와 토큰처럼 긴 값만 지운다
 */
export function sanitizeExternalUrl(raw: string): string {
  const url = new URL(raw);
  url.username = '';
  url.password = '';
  url.hash = '';
  for (const [key, value] of [...url.searchParams]) {
    const unsafe =
      SENSITIVE_QUERY.test(key) ||
      value.length > MAX_QUERY_VALUE ||
      redactSensitive(value) !== value;
    if (unsafe) url.searchParams.delete(key);
  }
  return url.toString();
}

/** 글자에서 토큰 · 이메일 · 전화번호 모양을 가린다 */
export function redactSensitive(text: string): string {
  return SENSITIVE_PATTERNS.reduce((result, pattern) => result.replace(pattern, '[제외]'), text);
}

/**
 * 공고 메시지를 앱으로 보내기 전에 거른다 (SEC-002).
 * 정해진 필드만 새 객체로 옮기므로 페이지에서 딸려 온 다른 값(쿠키 · 폼 값 등)은 남지 않는다.
 */
export function sanitizeJobPage(message: JobPageMessage): JobPageMessage {
  const companies = message.companies
    .map((name) => redactSensitive(name).trim().slice(0, MAX_COMPANY_LENGTH))
    .filter(Boolean)
    .slice(0, MAX_COMPANIES);
  const title = message.title ? redactSensitive(message.title).slice(0, MAX_TITLE_LENGTH) : '';
  const text = message.postingText
    ? redactSensitive(message.postingText).slice(0, MAX_TEXT_LENGTH)
    : '';
  return {
    type: 'jobPage',
    site: message.site,
    url: sanitizeUrl(message.url),
    companies,
    ...(title ? { title } : {}),
    ...(text ? { postingText: text } : {}),
  };
}
