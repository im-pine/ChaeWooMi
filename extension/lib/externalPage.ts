import { jsonLdCompanies, jsonLdDescription } from './extract';
import type { CompletionSignal } from './postingWatch';
import type { JobPageMessage } from './protocol';
import { sanitizeExternalUrl, sanitizeJobPage } from './sanitize';
import type { SiteConfig } from './siteConfig';

const clean = (text: string | null | undefined) => (text ?? '').replace(/\s+/g, ' ').trim();

/** 보이는 글자. happy-dom 등 `innerText`가 없는 환경은 `textContent` */
const elementText = (element: Element | null | undefined) =>
  clean((element as HTMLElement | null | undefined)?.innerText ?? element?.textContent);

/** 공고 원문: 사용자가 선택한 글 → JSON-LD 설명 → main · article → 본문 전체 */
function externalPostingText(doc: Document, selection: string): string {
  return (
    clean(selection) ||
    jsonLdDescription(doc) ||
    elementText(doc.querySelector('main, article')) ||
    elementText(doc.body)
  );
}

/**
 * 외부 사이트 페이지를 읽는다. 회사명은 JSON-LD만 믿는다. `og:site_name`은 플랫폼 이름일 때가 많아
 * 틀린 이름으로 조회하면 지원 이력이 없는 것처럼 보인다 (MAT-006). 없으면 비워 사용자가 입력한다
 */
export function readExternalPage(doc: Document, url: string, selection: string): JobPageMessage {
  const page = sanitizeJobPage({
    type: 'jobPage',
    site: new URL(url).hostname,
    url,
    companies: jsonLdCompanies(doc).filter(Boolean),
    title: clean(
      doc.querySelector('meta[property="og:title"]')?.getAttribute('content') ?? doc.title,
    ),
    postingText: externalPostingText(doc, selection),
  });
  return { ...page, url: sanitizeExternalUrl(url) };
}

/** 지원 완료 문구 후보: 설정의 모든 사이트 문구 */
export function allCompleteTexts(config: SiteConfig): string[] {
  return [...new Set(config.sites.flatMap((site) => site.completeTexts))];
}

/** 외부 사이트에서 지원 완료를 본 기록 */
export function externalCompletionSignal(
  frameUrl: string,
  top: { doc: Document; url: string } | null,
): CompletionSignal {
  return {
    kind: 'complete',
    site: new URL(frameUrl).hostname,
    frameUrl: sanitizeExternalUrl(frameUrl),
    page: top ? readExternalPage(top.doc, top.url, '') : null,
  };
}
