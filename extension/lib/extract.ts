import type { MetaRule, Site } from './siteConfig';

/** 회사명 후보 하나와 읽은 곳 */
export type CompanyCandidate = { name: string; source: 'jsonLd' | 'meta' | 'dom' };

/** 공고 페이지에서 읽은 것 (보내기 전 거르기는 sanitize) */
export type Extraction = {
  candidates: CompanyCandidate[];
  title: string | null;
  /** 공고 원문 (담당업무 · 자격요건 등). 못 찾으면 null — 없음을 명시 (WEB-011) */
  postingText: string | null;
};

const clean = (text: string | null | undefined) => (text ?? '').replace(/\s+/g, ' ').trim();

function jobPostings(value: unknown): Record<string, unknown>[] {
  if (Array.isArray(value)) return value.flatMap(jobPostings);
  if (typeof value !== 'object' || value === null) return [];
  const record = value as Record<string, unknown>;
  const own = record['@type'] === 'JobPosting' ? [record] : [];
  return [...own, ...jobPostings(record['@graph'])];
}

/** JobPosting JSON-LD의 hiringOrganization 이름 (법인명 우선, WEB-006) */
export function jsonLdCompanies(doc: Document): string[] {
  return [...doc.querySelectorAll('script[type="application/ld+json"]')].flatMap((script) => {
    let parsed: unknown;
    try {
      parsed = JSON.parse(script.textContent ?? '');
    } catch {
      return [];
    }
    return jobPostings(parsed).map((posting) => {
      const organization = posting.hiringOrganization;
      if (typeof organization === 'string') return clean(organization);
      const name = (organization as { name?: unknown } | undefined)?.name;
      return typeof name === 'string' ? clean(name) : '';
    });
  });
}

/** JobPosting JSON-LD의 설명 글 (HTML 태그를 뺀 글자). 없으면 null */
export function jsonLdDescription(doc: Document): string | null {
  for (const script of doc.querySelectorAll('script[type="application/ld+json"]')) {
    let parsed: unknown;
    try {
      parsed = JSON.parse(script.textContent ?? '');
    } catch {
      continue;
    }
    for (const posting of jobPostings(parsed)) {
      if (typeof posting.description !== 'string') continue;
      // 파싱만 하고 문서에 붙이지 않아 스크립트 · 이미지가 실행되지 않는다
      const parsedHtml = new DOMParser().parseFromString(posting.description, 'text/html');
      const text = clean(parsedHtml.body?.textContent);
      if (text) return text;
    }
  }
  return null;
}

/** 메타 태그 값에서 정규식 첫 묶음 */
export function metaCompanies(doc: Document, rules: MetaRule[]): string[] {
  return rules.map((rule) => {
    const content = doc.querySelector(
      `meta[property="${rule.property}"], meta[name="${rule.property}"]`,
    );
    const match = new RegExp(rule.pattern).exec(content?.getAttribute('content') ?? '');
    return clean(match?.[1]);
  });
}

/** `root`: 문서 전체, 또는 한 페이지에 공고가 여럿일 때 그 공고의 구역 */
export function domCompanies(root: ParentNode, selectors: string[]): string[] {
  return selectors.map((selector) => clean(root.querySelector(selector)?.textContent));
}

/** 구조화 데이터 → 메타 → DOM 순으로 후보를 모은다. 빈 값 · 같은 글자는 한 번만 */
export function companyCandidates(doc: Document, site: Site): CompanyCandidate[] {
  const ordered: CompanyCandidate[] = [
    ...(site.company.jsonLd ? jsonLdCompanies(doc) : []).map((name) => ({
      name,
      source: 'jsonLd' as const,
    })),
    ...metaCompanies(doc, site.company.meta).map((name) => ({ name, source: 'meta' as const })),
    ...domCompanies(doc, site.company.selectors).map((name) => ({ name, source: 'dom' as const })),
  ];
  const seen = new Set<string>();
  return ordered.filter(
    (candidate) => candidate.name && !seen.has(candidate.name) && seen.add(candidate.name),
  );
}

function frameText(root: ParentNode, selector: string): string {
  return iframeText(root.querySelector<HTMLIFrameElement>(selector));
}

function iframeText(frame: HTMLIFrameElement | null | undefined): string {
  try {
    // 같은 사이트 iframe만 읽힌다. 다른 사이트면 contentDocument가 null이거나 예외
    return clean(frame?.contentDocument?.body?.textContent);
  } catch {
    return '';
  }
}

export function postingText(
  root: ParentNode,
  site: Site,
  frames: string[] = site.postingText.frames,
): string | null {
  const parts = [
    ...site.postingText.selectors.map((selector) =>
      clean(root.querySelector(selector)?.textContent),
    ),
    ...frames.map((selector) => frameText(root, selector)),
  ].filter(Boolean);
  return parts.length > 0 ? parts.join('\n\n') : null;
}

/** 원문 iframe 선택자의 끝 번호를 떼어 같은 이름으로 시작하는 iframe을 고른다 (`#iframe_content_0` → 구역마다 번호가 다를 수 있다) */
function framePrefixSelector(selector: string): string {
  const match = /^(\w*)#([\w-]*?)\d+$/.exec(selector);
  return match ? `${match[1]}[id^="${match[2]}"]` : selector;
}

const unique = (names: string[]) => [...new Set(names.filter(Boolean))];

/**
 * 한 페이지에 공고가 여럿 붙는 사이트(사람인 스크롤)의 한 공고 구역을 읽는다.
 * 페이지 전체 값(JSON-LD · `og:title`)은 첫 주소의 공고라 쓰지 않고, 그 구역 안의 회사 · 원문만 쓴다
 */
export function extractSection(section: Element, site: Site, title: string | null): Extraction {
  return {
    candidates: unique(domCompanies(section, site.company.selectors)).map((name) => ({
      name,
      source: 'dom' as const,
    })),
    title: clean(title) || null,
    postingText: postingText(section, site, site.postingText.frames.map(framePrefixSelector)),
  };
}

export function extractPosting(doc: Document, site: Site): Extraction {
  const ogTitle = doc.querySelector('meta[property="og:title"]')?.getAttribute('content');
  return {
    candidates: companyCandidates(doc, site),
    title: clean(ogTitle ?? doc.title) || null,
    postingText: postingText(doc, site),
  };
}
