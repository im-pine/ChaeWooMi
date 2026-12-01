import { applyButtons, coversCardZone, isMainApplyButton } from './applyButton';
import { isCompletePage } from './completion';
import { extractPosting, extractSection } from './extract';
import {
  currentSection,
  isRelayPage,
  postingSections,
  sectionTitle,
  sectionWithNumber,
  withPostingNumber,
  type SectionLookup,
} from './postingSections';
import type { JobPageMessage } from './protocol';
import { sanitizeJobPage, sanitizeUrl } from './sanitize';
import { postingKey } from './tabPages';
import { domainSite, postingSite, type SiteConfig } from './siteConfig';

/** 페이지를 한 번 읽은 결과 */
/**
 * `documentUrl`: 이어 붙는 페이지에서 구역으로 읽었을 때 그 문서 주소 (공고 주소는 구역 번호로 바뀌므로,
 * background가 탭 주소와 같은 문서인지 볼 때 쓴다)
 */
export type PageRead =
  | { kind: 'posting'; page: JobPageMessage; externalUrl?: string; documentUrl?: string }
  | { kind: 'left' };

/** 콘텐츠 스크립트가 background에 보내는 것 */
export type PageReport = PageRead | { kind: 'applyButton'; covering: boolean } | CompletionSignal;

/**
 * 지원 완료 화면을 본 순간의 기록. 어느 공고인지 background가 추측하지 않게 화면에서 바로 읽어 싣는다.
 * `page`: 그때 맨 바깥 페이지가 공고면 그 공고 (다른 사이트 프레임에서는 읽을 수 없어 null)
 */
export type CompletionSignal = {
  kind: 'complete';
  site: string;
  frameUrl: string;
  page: JobPageMessage | null;
};

/** background → 콘텐츠 스크립트: 지금 페이지를 다시 읽어라 (카드의 "지원 이력 확인" 버튼) */
export const RESCAN = 'chaewoomi-rescan';

/** 회사명이 나타날 때까지 기다리는 최대 시간 (사람인은 본문을 나중에 불러옴) */
export const WAIT_FOR_COMPANY_MS = 5000;

/**
 * 지금 페이지를 한 번 읽는다. 공고가 아니면 left, 공고면 거른 공고 정보.
 * 회사명 후보가 비어도 보낸다 → 앱이 수동 카드 (WEB-007)
 */
export function readPage(
  doc: Document,
  url: string,
  config: SiteConfig,
  lookup: SectionLookup = currentSection(doc, url),
): PageRead {
  const site = postingSite(url, config);
  if (!site) return { kind: 'left' };
  // 공고가 이어 붙는 페이지(사람인 스크롤)는 지금 공고 구역만 읽고, 주소의 번호도 그 공고로 바꾼다.
  // 그 구역이 아직 없으면 회사를 비워 보내지 않게 한다 (isReadyToReport가 기다린다)
  const section = lookup.kind === 'section' ? lookup.section : null;
  const extraction =
    lookup.kind === 'waiting'
      ? { candidates: [], title: null, postingText: null }
      : section
        ? extractSection(section.element, site, sectionTitle(section))
        : extractPosting(doc, site);
  const page: JobPageMessage = {
    type: 'jobPage',
    site: site.id,
    url: section ? withPostingNumber(url, section.postingNumber) : url,
    companies: extraction.candidates.map((candidate) => candidate.name),
    ...(extraction.title ? { title: extraction.title } : {}),
    ...(extraction.postingText ? { postingText: extraction.postingText } : {}),
  };
  return {
    kind: 'posting',
    page: sanitizeJobPage(page),
    ...(lookup.kind === 'none' ? {} : { documentUrl: url }),
  };
}

/**
 * 보낼 만큼 읽었는가: 공고가 아니거나 회사를 읽었다.
 * 이어 붙는 페이지(사람인 스크롤)는 지금 공고 구역에서 읽었을 때만 — 구역을 불러오기 전에는 첫 주소의 공고 값
 * (`og:title` · 떠 있는 머리)만 있어 그걸로 보내지 않는다 (실측)
 */
export function isReadyToReport(read: PageRead, doc: Document, url: string): boolean {
  if (read.kind === 'left') return true;
  if (read.page.companies.length === 0) return false;
  return (
    currentSection(doc, url).kind !== 'waiting' &&
    (!isRelayPage(url) || postingSections(doc).length > 0)
  );
}

/** 보이는 지원 버튼 중 하나라도 카드 자리를 가리는가 */
export function applyButtonCovering(
  doc: Document,
  url: string,
  config: SiteConfig,
  viewport: { width: number; height: number },
) {
  const site = postingSite(url, config);
  if (!site) return false;
  return applyButtons(doc, site).some((button) => {
    const rect = button.getBoundingClientRect();
    return isMainApplyButton(rect) && coversCardZone(rect, viewport);
  });
}

/** 설정 사이트의 지원 완료 화면인가 (HIS-017). 공고 주소가 아니어도 도메인이 맞으면 본다 */
export function completeOnPage(doc: Document, url: string, config: SiteConfig): boolean {
  const site = domainSite(url, config);
  return site ? isCompletePage(doc, url, site) : false;
}

/** 지원 완료를 본 프레임의 기록을 만든다. `top`은 읽을 수 있을 때의 맨 바깥 페이지 */
export function completionSignal(
  frameUrl: string,
  top: { doc: Document; url: string } | null,
  config: SiteConfig,
): CompletionSignal {
  // 완료 화면의 공고 번호와 같은 구역이 있으면 그 공고를 읽는다 (다른 구역의 지원 버튼을 눌렀어도 맞게)
  const number = postingKey(frameUrl);
  const section = top && number ? sectionWithNumber(top.doc, number) : null;
  const read = top
    ? readPage(top.doc, top.url, config, section ? { kind: 'section', section } : undefined)
    : null;
  return {
    kind: 'complete',
    site: domainSite(frameUrl, config)?.id ?? '',
    frameUrl: sanitizeUrl(frameUrl),
    page: read?.kind === 'posting' ? read.page : null,
  };
}
